# frozen_string_literal: true
# SPDX-License-Identifier: Apache-2.0
# W1.2 qualification-only reference observation; never a production fallback.
require 'json'
require 'open3'
require 'digest'
gem 'date', '3.5.1'
gem 'time', '0.4.2'
require 'liquid'
require 'date'
require 'time'

abort 'Ruby 4.0.1 required' unless RUBY_VERSION == '4.0.1'
abort 'Liquid 5.14.0 required' unless Liquid::VERSION == '5.14.0'
abort 'Pinned Date/Time required' unless Date::VERSION == '3.5.1' && Time::VERSION == '0.4.2'
pin = '4e39ae4cc3da73921923c0669e0fc84a66b2f696'
reference = File.realpath(ARGV.fetch(1))
loaded = $LOADED_FEATURES.find { |path| path.end_with?('/lib/liquid.rb') }
abort 'Wrong loaded reference' unless loaded && File.realpath(loaded) == File.join(reference, 'lib/liquid.rb')
head, _, status = Open3.capture3('git', '-C', reference, 'rev-parse', 'HEAD')
abort 'Wrong reference commit' unless status.success? && head.strip == pin
changes, _, status = Open3.capture3('git', '-C', reference, 'status', '--porcelain')
abort 'Reference checkout is not clean' unless status.success? && changes.empty?
ENV['TZ'] = 'UTC'

module W12DocFilters
  def doc(_input)
    'D'
  end
  def enddoc(_input)
    'E'
  end
end
Liquid::Template.register_filter(W12DocFilters)

raw = File.binread(ARGV.fetch(0))
input = JSON.parse(raw)
abort 'Wrong control scope' unless input.fetch('scope') == 'SP03.5 W1.2A filter-neighbor closure and doc-owner witnesses'
rows = input.fetch('docOwnership').select { |row| row.fetch('profile') == 'standard' }
abort 'Wrong reference population' unless rows.length == 30 && rows.map { |r| r.values_at('id', 'mode') }.uniq.length == 30
result = rows.map do |row|
  source = row.fetch('sourceBytes').pack('C*').force_encoding(Encoding::UTF_8)
  abort 'Source custody mismatch' unless source.valid_encoding? && source == row.fetch('source')
  mode = row.fetch('mode')
  abort 'Wrong mode' unless %w[lax strict strict2].include?(mode)
  item = { id: row.fetch('id'), mode: mode, source: source, phase: 'parse' }
  begin
    template = Liquid::Template.parse(source, error_mode: mode.to_sym, line_numbers: true)
    item[:phase] = 'render'
    output = template.render!({}, strict_filters: true)
    item[:outcome] = 'output'
    item[:output] = output
    item[:matchesNativeContract] = output == row.fetch('expectedOutput')
  rescue Liquid::SyntaxError => error
    item[:outcome] = 'syntax'
    item[:reason] = error.message
    item[:matchesNativeContract] = item[:phase] == 'parse' && row.fetch('expectedOutput').nil?
  end
  item
end
puts JSON.pretty_generate({
  scope: 'W1.2 doc-owner reference characterization, standard profile only',
  ruby: RUBY_DESCRIPTION, liquid: Liquid::VERSION, referenceCommit: pin,
  date: Date::VERSION, time: Time::VERSION, swiftControlSHA256: Digest::SHA256.hexdigest(raw),
  observations: result.length, differences: result.count { |row| !row[:matchesNativeContract] },
  rows: result
})
