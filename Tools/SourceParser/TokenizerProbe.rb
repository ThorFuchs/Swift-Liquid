# SPDX-License-Identifier: Apache-2.0
# Characterization only. Sources are tokenized as template data.
require 'json'
require 'liquid'

abort 'Expected the pinned Liquid reference' unless Liquid::VERSION == '5.14.0'
cases = JSON.parse(File.read(ARGV.fetch(0)))
rows = cases.select { |fixture| fixture.fetch('mode') == 'strict2' }.map do |fixture|
  source = fixture.fetch('sourceBytes').pack('C*').force_encoding(Encoding::UTF_8)
  abort 'Invalid UTF-8 fixture' unless source.valid_encoding?
  tokenizer = Liquid::Tokenizer.new(source: source, string_scanner: StringScanner.new(''), line_numbers: true)
  tokens = []
  while (token = tokenizer.shift)
    tokens << { bytes: token.bytes, lineAfter: tokenizer.line_number }
  end
  { id: fixture.fetch('id'), originalBytes: fixture.fetch('sourceBytes'), tokens: tokens }
end
puts JSON.generate({ ruby: RUBY_DESCRIPTION, version: Liquid::VERSION, rows: rows })
