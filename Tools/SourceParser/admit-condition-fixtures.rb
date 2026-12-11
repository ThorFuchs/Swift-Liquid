# SPDX-License-Identifier: Apache-2.0
# Admission is limited to the four primitive, source-bound comparison fixtures.
require 'json'
require 'yaml'
require 'digest'

root, matrix_path = ARGV
file = 'specs/liquid_ruby/comparison_semantics.yml'
expected_names = %w[comparison_of_number_and_string_is_an_error
  comparison_with_non_ordered_type_is_false strings_compare_lexicographically
  string_less_than_or_equal_ordering].freeze
bytes = File.binread(File.join(root, file))
digest = Digest::SHA256.hexdigest(bytes)
abort 'source digest drift' unless digest == '100927b3dbe6382e705d005ff36c6e04f3cb1dbb511f45719ddd87fb4e200b4b'
fixtures = YAML.safe_load(bytes, aliases: false).fetch('specs')
selected = fixtures.select { |fixture| expected_names.include?(fixture.fetch('name')) }
abort 'fixture identity drift' unless selected.map { |fixture| fixture.fetch('name') }.sort == expected_names.sort
by_name = selected.to_h { |fixture| [fixture.fetch('name'), fixture] }
matrix = JSON.parse(File.read(matrix_path)).select { |row| row.dig('sourceLocation', 'file') == file }
abort 'variant identity drift' unless matrix.size == expected_names.size &&
  matrix.map { |row| row.fetch('case') }.sort == expected_names.sort
rows = matrix.map do |record|
  fixture = by_name.fetch(record.fetch('case'))
  abort 'unsupported fixture keys' unless (fixture.keys - %w[name template expected complexity hint render_errors]).empty?
  source = fixture.fetch('template')
  expected = fixture.fetch('expected')
  mode = record.fetch('parserMode')
  render = record.fetch('renderMode')
  abort 'invalid admission' unless source.is_a?(String) && source.bytesize < 256 && expected.is_a?(String) &&
    record.fetch('sourceDigest') == digest && record.fetch('selected') && mode == 'strict2' &&
    render == (fixture['render_errors'] ? 'inline' : 'raise') && !record.fetch('disabled')
  diagnostics = fixture['render_errors'] ? ['comparison of Integer with String failed'] : []
  {id: record.fetch('caseID'), mode: mode, sourceBytes: source.bytes,
   contextJSON: '{}', expected: 'output', expectedBytes: expected.bytes,
   expectedCalls: {}, expectedDiagnostics: diagnostics, representative: true,
   sourceDigest: digest, sourceLocation: record.fetch('sourceLocation'),
   renderMode: render}
end
puts JSON.pretty_generate({pin: '84bf25e0edbca5f7e530574788b0f875ab331f50', sourceDigest: digest, rows: rows})
