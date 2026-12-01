# SPDX-License-Identifier: Apache-2.0
# Qualification-only projection of pinned Liquid's parsed comparison nodes.
require 'liquid'
require 'json'
abort 'wrong reference' unless Liquid::VERSION == '5.14.0'
def operand(value)
  case value
  when Liquid::VariableLookup
    { 'kind' => 'lookup', 'name' => value.name, 'lookups' => value.lookups }
  when NilClass, Integer, Float, String, TrueClass, FalseClass
    { 'kind' => value.class.name, 'value' => value }
  else
    raise "unexpected reference operand class #{value.class}"
  end
end
rows = JSON.parse(File.read(ARGV.fetch(0))).map do |row|
  source = row.fetch('sourceBytes').pack('C*').force_encoding(Encoding::UTF_8)
  template = Liquid::Template.parse(source, error_mode: row.fetch('mode').to_sym, line_numbers: true)
  tag = template.root.nodelist.find { |node| node.is_a?(Liquid::If) }
  raise 'missing if tag' unless tag
  condition = tag.blocks.first
  { 'id' => row.fetch('id'), 'left' => operand(condition.left), 'operator' => condition.operator,
    'right' => operand(condition.right), 'outputBytes' => template.render.bytes }
end
puts JSON.generate({ 'ruby' => RUBY_DESCRIPTION, 'version' => Liquid::VERSION, 'rows' => rows })
