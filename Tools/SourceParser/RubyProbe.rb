# SPDX-License-Identifier: Apache-2.0
# Authored deterministic capabilities. The inputs are Liquid source bytes.
require 'liquid'
require 'json'

abort 'Expected pinned Liquid 5.14.0' unless Liquid::VERSION == '5.14.0'

class SPHost < Liquid::Drop
  def v
    $sp_calls['host'] += 1
    'H'
  end
end

module SPFilter
  def review_probe(_)
    $sp_calls['filter'] += 1
    'F'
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
rows = ARGV.flat_map { |path| JSON.parse(File.read(path)) }
observations = rows.map do |row|
  id, bytes, mode = row.values_at('id', 'sourceBytes', 'mode')
  abort 'Unexpected mode' unless %w[lax strict strict2].include?(mode)
  source = bytes.pack('C*').force_encoding(Encoding::UTF_8)
  abort 'Invalid input bytes' unless source.valid_encoding?
  $sp_calls = Hash.new(0)
  observed = { id: id, mode: mode, phase: 'parse' }
  begin
    template = Liquid::Template.parse(source, error_mode: mode.to_sym, line_numbers: true)
    observed[:phase] = 'render'
    rendered = template.render({ 'h' => SPHost.new, 'name' => 'Swift',
      'unterminated' => 'FOUND', 'a' => { 'n' => 'NESTED' }, 'value' => 'ok' },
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
  observed.merge(calls: $sp_calls)
end

puts JSON.generate({ ruby: RUBY_DESCRIPTION, version: Liquid::VERSION, rows: observations })
