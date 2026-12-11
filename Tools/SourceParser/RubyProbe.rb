# SPDX-License-Identifier: Apache-2.0
# Authored deterministic capabilities. The inputs are Liquid source bytes.
require 'liquid'
require 'json'

abort 'Expected pinned Liquid 5.14.0' unless Liquid::VERSION == '5.14.0'

class SPHost < Liquid::Drop
  def initialize(name = 'host', value = 'H')
    @name = name
    @value = value
  end

  def v
    $sp_calls[@name] += 1
    $sp_trace << @name
    @value
  end
end

module SPFilter
  def review_probe(_)
    $sp_calls['filter'] += 1
    'F'
  end

  def grammar_probe(input, *args)
    $sp_calls['grammar-probe'] += 1
    $sp_trace << 'grammar-probe'
    named = args.last.is_a?(Hash) ? args.pop : {}
    value = sp_argument(input)
    pos = args.map { |entry| sp_argument(entry) }.join(',')
    keys = named.map { |key, entry| "#{key}=#{sp_argument(entry)}" }.join(',')
    "#{value};pos[#{pos}];named[#{keys}]"
  end

  private

  def sp_argument(value)
    if value.is_a?(Range)
      raise 'reference argument range exceeds authored control bound' unless value.size && value.size <= 32
      value = value.to_a
    end
    return '[' + value.map { |entry| sp_argument(entry) }.join(',') + ']' if value.is_a?(Array)
    value.nil? ? 'nil' : value.to_s
  end
end

class SPPartials
  def read_template_file(name)
    $sp_calls['resolve'] += 1
    raise 'unexpected partial' unless name == 'p'
    'P'
  end
end

Liquid::Template.register_filter(SPFilter)
primary = ARGV.first == '--primary'
numeric = ARGV.first == '--numeric'
grammar = ARGV.first == '--grammar'
lookup = ARGV.first == '--lookup' || numeric
ARGV.shift if primary || lookup || grammar
rows = ARGV.flat_map { |path| JSON.parse(File.read(path)) }
observations = rows.map do |row|
  id, bytes, mode = row.values_at('id', 'sourceBytes', 'mode')
  abort 'Unexpected mode' unless %w[lax strict strict2].include?(mode)
  source = bytes.pack('C*').force_encoding(Encoding::UTF_8)
  abort 'Invalid input bytes' unless source.valid_encoding?
  $sp_calls = Hash.new(0)
  $sp_trace = []
  observed = { id: id, mode: mode, phase: 'parse' }
  begin
    template = Liquid::Template.parse(source, error_mode: mode.to_sym, line_numbers: true)
    observed[:phase] = 'render'
    bindings = { 'h' => SPHost.new, 'name' => 'Swift',
      'unterminated' => 'FOUND', 'a' => { 'n' => 'NESTED' }, 'value' => 'ok' }
    if primary
      bindings = {
        'h' => SPHost.new,
        'obj' => { 'color' => 'red', 'child' => { 'seq' => [{ 'leaf' => 'nested' }] },
          'é' => 'composed', 'é' => 'decomposed', 'a.b' => 'literal dot', '' => 'empty key',
          'size' => 'stored size', '}} {{ h.v }}' => 'protected key' },
        'seq' => ['first', 'last'], 'key' => 'color', 'selectors' => { 'index' => 'color' },
        'slot' => 'index', 'true' => { 'color' => 'red' }, 'some-thing' => 'dash',
        'predicate?' => 'predicate', 'λ' => { 'κ' => 'Unicode' }, 'literal.name' => 'self slot',
        '123abc' => 'digit-root', '1e3' => 'exponent-root', 'a-1' => 'dash-digit', 'a--b' => 'double-dash',
      }
    end
    if lookup
      bindings = {
        '' => 'scope', 'key' => '', 'obj' => { '' => 'stored', 'other' => 'wrong' },
        'tree' => { '' => { '' => { 'leaf' => 'nested' }, 'leaf' => 'green' }, 'leaf' => 'wrong' },
        'holder' => { 'child' => { '' => 'terminal', 'other' => 'wrong' } },
        'missing' => { 'other' => 'wrong' }, 'nullValue' => { '' => nil }, 'falseValue' => { '' => false },
        'array' => %w[x y], 'text' => 'str', 'number' => 5, 'boolean' => false,
        'exact' => { 'a.b' => 'dot', 'é' => 'composed', 'é' => 'decomposed', '01' => 'leading' },
        'numeric' => '01',
      }
    end
    if numeric
      bindings.merge!('01' => 'root-lead',
        'numbers' => { '0' => 'z', '1' => 'o', '01' => 'lead', '001' => 'double', '+1' => 'plus', '-1' => 'minus',
          '-0' => 'neg-zero', '9223372036854775807' => 'max', '-9223372036854775808' => 'min',
          '9223372036854775808' => 'above', '-9223372036854775809' => 'below' },
        'numericTree' => { '01' => { '-0' => 'nested' } })
    end
    if grammar
      bindings.merge!('lower' => -2, 'upper' => 4, 'textLo' => '2', 'textHi' => '4', 'fraction' => 2.5,
        'bounds' => { 'lo' => 2, 'hi' => 4 }, 'left' => 'lo', 'right' => 'hi',
        'selectors' => { 'left' => 'lo', 'right' => 'hi' })
      { 'gh1' => 'A', 'gh2' => 'B', 'gh3' => 'C', 'gh4' => 'D' }.each do |name, value|
        bindings[name] = SPHost.new(name, value)
      end
    end
    if row.key?('contextJSON')
      json = row.fetch('contextJSON')
      abort 'primitive context exceeds bound' if json.bytesize > 4096
      bindings = JSON.parse(json)
      abort 'primitive context must be an object' unless bindings.is_a?(Hash)
    end
    rendered = template.render(bindings,
      registers: { file_system: SPPartials.new }, strict_filters: true)
    observed[:outcome] = 'output'
    observed[:outputBytes] = rendered.bytes
    observed[:diagnostics] = template.errors.map do |error|
      # A wrapped host or filesystem failure cannot qualify a language observation.
      raise error unless error.is_a?(Liquid::Error) && !error.is_a?(Liquid::InternalError)
      { errorClass: error.class.name, message: error.message }
    end
  rescue Liquid::SyntaxError => error
    observed[:outcome] = 'parse-error'
    observed[:errorClass] = error.class.name
    observed[:message] = error.message
  end
  observed[:trace] = $sp_trace if numeric || grammar
  observed.merge(calls: $sp_calls)
end

puts JSON.generate({ ruby: RUBY_DESCRIPTION, version: Liquid::VERSION, rows: observations })
