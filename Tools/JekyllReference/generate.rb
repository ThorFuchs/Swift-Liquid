# Renders the Jekyll case catalog with a pinned Jekyll and writes a fixture file.
#
#   BUNDLE_GEMFILE=Tools/JekyllReference/<environment>.gemfile \
#     bundle exec ruby Tools/JekyllReference/generate.rb <environment> <Cases.json> <output.json>
#
# <environment> is "jekyll-4.4.1" or "github-pages-233". Run with LANG=C.UTF-8 and TZ=UTC;
# Scripts/check_jekyll_reference.py sets both. The output is deterministic: the same pins,
# catalog and site produce the same bytes.

require "json"
require "digest"
require "tmpdir"
require "jekyll"

ENVIRONMENTS = {
  # Jekyll 4.4.1 with its default configuration (kramdown for markdownify).
  "jekyll-4.4.1" => {},
  # GitHub Pages with `markdown: GFM`, which pages-gem 233 maps to CommonMarkGhPages with
  # these settings (lib/github-pages/configuration.rb, restrict_and_config_markdown_processor).
  "github-pages-233" => {
    "markdown" => "CommonMarkGhPages",
    "commonmark" => {
      "extensions" => %w[table strikethrough autolink tagfilter],
      "options" => %w[unsafe footnotes],
    },
  },
}.freeze

GEMS = %w[jekyll liquid rouge kramdown kramdown-parser-gfm commonmarker jekyll-commonmark
          jekyll-commonmark-ghpages github-pages].freeze

name, catalog_path, output_path = ARGV
abort "usage: generate.rb <environment> <Cases.json> <output.json>" unless ENVIRONMENTS.key?(name) && output_path
abort "set LANG=C.UTF-8 and TZ=UTC" unless Encoding.default_external == Encoding::UTF_8 && ENV["TZ"] == "UTC"

require "jekyll-commonmark-ghpages" if name == "github-pages-233"

catalog_bytes = File.binread(catalog_path)
catalog = JSON.parse(catalog_bytes)
site_dir = File.expand_path("site", __dir__)
overrides = ENVIRONMENTS.fetch(name).merge(
  "source" => site_dir,
  "destination" => File.join(Dir.tmpdir, "liquid-jekyll-reference-site"),
  "quiet" => true,
  "safe" => true,
  "timezone" => "UTC",
  "url" => "https://example.com",
  "baseurl" => "/blog",
  "title" => "Reference site"
)
config = Jekyll.configuration(overrides)
site = Jekyll::Site.new(config)
site.reset
site.read
site.generate

site_files = Dir.glob("**/*", File::FNM_DOTMATCH, base: site_dir).sort
  .select { |path| File.file?(File.join(site_dir, path)) }
  .to_h { |path| [path, Digest::SHA256.file(File.join(site_dir, path)).hexdigest] }

results = catalog.fetch("cases").each_with_index.map do |entry, index|
  payload = site.site_payload
  page = { "path" => "index.html", "url" => "/index.html" }.merge(entry.fetch("page", {}))
  assigns = payload.to_h.merge("page" => page).merge(entry.fetch("data", {}))
  registers = { site: site, page: page }
  result = { "name" => entry.fetch("name"), "template" => entry.fetch("template") }
  result["page"] = entry["page"] if entry.key?("page")
  result["data"] = entry["data"] if entry.key?("data")
  begin
    template = site.liquid_renderer.file("case-#{index}.html").parse(entry.fetch("template"))
    result["output"] = template.render!(assigns, registers: registers, strict_filters: false)
  rescue StandardError => e
    message = e.message.lines.first.to_s.strip.gsub(site_dir, "<site>")
    result["error"] = { "class" => e.class.name, "message" => message }
  end
  result
end

versions = GEMS.filter_map do |gem_name|
  spec = Gem.loaded_specs[gem_name]
  [gem_name, spec.version.to_s] if spec
end.to_h

document = {
  "generator" => "Tools/JekyllReference/generate.rb",
  "environment" => {
    "name" => name,
    "ruby" => RUBY_VERSION,
    "gems" => versions,
    "configuration" => ENVIRONMENTS.fetch(name),
  },
  "catalogSHA256" => Digest::SHA256.hexdigest(catalog_bytes),
  "siteFiles" => site_files,
  "license" => "Outputs of Jekyll (MIT), Liquid (MIT), Rouge (MIT/BSD), kramdown (MIT) and " \
               "commonmarker (MIT) for the cases in Tools/JekyllReference/Cases.json.",
  "cases" => results,
}
File.write(output_path, JSON.pretty_generate(document) + "\n")
errors = results.count { |r| r.key?("error") }
puts "#{name}: #{results.size} cases, #{errors} with errors -> #{output_path}"
