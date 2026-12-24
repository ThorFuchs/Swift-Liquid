# Renders the cmark-gfm spec and extension examples through GitHub Pages'
# CommonMarkGhPages converter and writes the markdownify fixture file.
#
#   BUNDLE_GEMFILE=Tools/JekyllReference/github-pages-233.gemfile \
#     bundle exec ruby Tools/JekyllReference/generate_markdown.rb <output.json>
#
# Run with LANG=C.UTF-8 and TZ=UTC; Scripts/check_jekyll_reference.py sets both.
# The fixture also lists the language names Rouge resolves, because CommonMarkGhPages
# highlights a fenced block only when Rouge::Lexer.find_fancy knows its language.

require "json"
require "digest"
require "jekyll"
require "jekyll-commonmark-ghpages"

# pages-gem 233 maps `markdown: GFM` to these settings (see generate.rb).
CONFIGURATION = {
  "commonmark" => {
    "extensions" => %w[table strikethrough autolink tagfilter],
    "options" => %w[unsafe footnotes],
  },
}.freeze

FENCE = "`" * 32
SOURCES = %w[spec.txt extensions.txt].freeze

output_path = ARGV.fetch(0) { abort "usage: generate_markdown.rb <output.json>" }
abort "set LANG=C.UTF-8 and TZ=UTC" unless Encoding.default_external == Encoding::UTF_8 && ENV["TZ"] == "UTC"

def examples(path)
  lines = File.read(path, encoding: "UTF-8").lines
  result = []
  index = 0
  while index < lines.size
    if lines[index].start_with?("#{FENCE} example")
      markdown = +""
      index += 1
      while lines[index] != ".\n"
        markdown << lines[index]
        index += 1
      end
      index += 1
      index += 1 until lines[index].start_with?(FENCE)
      result << markdown.tr("→", "\t")
    end
    index += 1
  end
  result
end

converter = Jekyll::Converters::Markdown::CommonMarkGhPages.new(CONFIGURATION)
directory = File.join(__dir__, "markdown")
cases = SOURCES.flat_map do |source|
  examples(File.join(directory, source)).each_with_index.map do |markdown, index|
    { "name" => "#{File.basename(source, '.txt')}/#{index + 1}", "markdown" => markdown,
      "output" => converter.convert(markdown) }
  end
end

lexers = Rouge::Lexer.all.flat_map { |lexer| [lexer.tag, *lexer.aliases] }.map(&:downcase).uniq.sort

document = {
  "generator" => "Tools/JekyllReference/generate_markdown.rb",
  "environment" => {
    "name" => "github-pages-233",
    "ruby" => RUBY_VERSION,
    "gems" => %w[jekyll commonmarker jekyll-commonmark jekyll-commonmark-ghpages rouge]
      .to_h { |name| [name, Gem.loaded_specs.fetch(name).version.to_s] },
    "configuration" => CONFIGURATION,
  },
  "sources" => SOURCES.to_h { |source| ["Tools/JekyllReference/markdown/#{source}", Digest::SHA256.file(File.join(directory, source)).hexdigest] },
  "license" => "Markdown inputs from the cmark-gfm test suite (CommonMark Spec), CC BY-SA 4.0; " \
               "see Tools/JekyllReference/markdown/LICENSE. Outputs of commonmarker, " \
               "jekyll-commonmark-ghpages and Rouge (MIT).",
  "rougeLexerNames" => lexers,
  "cases" => cases,
}
File.write(output_path, JSON.pretty_generate(document) + "\n")
puts "markdownify: #{cases.size} cases, #{lexers.size} Rouge language names -> #{output_path}"
