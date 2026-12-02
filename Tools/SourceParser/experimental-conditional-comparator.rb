# SPDX-License-Identifier: Apache-2.0
# Qualification-only source-bound replay through the pinned upstream runner.
# Fixture data is inert. This adapter does not evaluate fixture expressions.
require 'json'
require 'digest'
require 'liquid'
require 'liquid/spec/cli/runner'
require 'liquid/spec/lazy_spec'

abort 'expected fixtures and observations' unless ARGV.length == 2
fixtures_path, observed_path = ARGV
fixtures_digest = 'e4e5ecbec5aac788e7c583b1c9aea863998486d842bc260db1667bf3e4bcfbb8'
observed_digest = '6a990e5bce1dc42f0ee7ceb8deee4115c2b726a8135fe01789f1697ddea94ed1'
abort 'fixture input digest drift' unless Digest::SHA256.file(fixtures_path).hexdigest == fixtures_digest
abort 'observation digest drift' unless Digest::SHA256.file(observed_path).hexdigest == observed_digest
fixtures = JSON.parse(File.binread(fixtures_path))
observed = JSON.parse(File.binread(observed_path)).fetch('rows')
abort 'fixture population drift' unless fixtures.length == 365 && fixtures.map { |r| r.fetch('id') }.uniq.length == 365
by_id = observed.to_h { |r| [r.fetch('id'), r] }
abort 'observation identity drift' unless by_id.length == 365 && by_id.keys.sort == fixtures.map { |f| f.fetch('id') }.sort
allowed_digests = %w[6320d4e352e314b53bae95a9242e0f401304aedbb6236a43efb976025aa1181f d340e5358499cfb8df267442111c19bbb999420cad2bdc854b0a790aa9a55e99 cd6cbfd15b9bd64562a87d77efb65cde53338d2255642673dcc80ef56a5f0e82].freeze

def inert?(x, depth = 0)
  return false if depth > 16
  case x
  when NilClass, TrueClass, FalseClass, Integer then true
  when Float then x.finite?
  when String then !x.start_with?('instantiate:')
  when Array then x.size <= 256 && x.all? { |v| inert?(v, depth + 1) }
  when Hash then x.size <= 256 && x.all? { |k, v| k.is_a?(String) && inert?(k, depth + 1) && inert?(v, depth + 1) }
  else false
  end
end

def utf8(bytes)
  raise 'invalid byte shape' unless bytes.is_a?(Array) && bytes.all? { |b| b.is_a?(Integer) && b.between?(0, 255) }
  s = bytes.pack('C*').force_encoding(Encoding::UTF_8)
  raise 'invalid UTF-8' unless s.valid_encoding?
  s
end

class SourceProjectionSyntaxError < StandardError; end
class SourceProjectionOperationalError < StandardError; end
LiquidSpec.reset!
current = nil
LiquidSpec.compile do |_ctx, source, options|
  raise SourceProjectionOperationalError, 'source or mode drift' unless source == current.fetch(:source) && options[:error_mode] == :strict2
  case current.fetch(:outcome)
  when 'syntax' then raise SourceProjectionSyntaxError, current.fetch(:reason)
  when 'output' then nil
  else raise SourceProjectionOperationalError, 'non-language or unsupported projection'
  end
end
LiquidSpec.render do |_ctx, assigns, options|
  raise SourceProjectionOperationalError, 'context or render policy drift' unless assigns == current.fetch(:context) && options[:strict_errors] == true
  current.fetch(:output)
end
runner = Liquid::Spec::CLI::Runner
run = ->(spec) { runner.__send__(:run_single_spec, spec, {}) }
def mk_spec(name, source, context, expected, patterns)
  Liquid::Spec::LazySpec.new(name: name, template: source, expected: expected,
    errors: patterns.empty? ? {} : { 'parse_error' => patterns }, error_mode: :strict2,
    render_errors: false, raw_environment: context, raw_filesystem: {}, raw_template_factory: nil)
end

# Safe negative probes exercise the adapter and the actual upstream runner.
probe = mk_spec('probe', 'x', {}, nil, ['expected syntax'])
current = { source: 'x', context: {}, outcome: 'operational' }
raise 'operational error became pass' unless run.call(probe).fetch(:status) == :error
current = { source: 'DIFFERENT', context: {}, outcome: 'syntax', reason: 'expected syntax' }
raise 'source drift became pass' unless run.call(probe).fetch(:status) == :error
current = { source: 'x', context: {}, outcome: 'syntax', reason: 'different syntax' }
raise 'wrong diagnostic became pass' unless run.call(probe).fetch(:status) == :fail
current = { source: 'x', context: {}, outcome: 'syntax', reason: 'expected syntax' }
raise 'positive syntax control failed' unless run.call(probe).fetch(:status) == :pass
output_probe = mk_spec('output-probe', 'x', {}, 'expected', [])
current = { source: 'x', context: {}, outcome: 'output', output: 'different' }
raise 'wrong output became pass' unless run.call(output_probe).fetch(:status) == :fail
current = { source: 'x', context: {}, outcome: 'output', output: 'expected' }
raise 'positive output control failed' unless run.call(output_probe).fetch(:status) == :pass
current = { source: 'x', context: { 'changed' => true }, outcome: 'output', output: 'expected' }
raise 'context drift became pass' unless run.call(output_probe).fetch(:status) == :error

rows = fixtures.map do |fixture|
  id = fixture.fetch('id'); result = by_id.fetch(id)
  abort 'policy drift' unless allowed_digests.include?(fixture.fetch('sourceDigest')) && fixture.fetch('mode') == 'strict2' && fixture.fetch('renderMode') == 'raise' && result.fetch('mode') == 'strict2' && result.fetch('calls') == {}
  source = utf8(fixture.fetch('sourceBytes')); abort 'oversized source' if source.bytesize > 4096
  context = JSON.parse(fixture.fetch('contextJSON')); abort 'non-inert context' unless context.is_a?(Hash) && inert?(context)
  patterns = fixture.fetch('fixtureErrorPatterns'); abort 'invalid error patterns' unless patterns.is_a?(Array) && patterns.all? { |p| p.is_a?(String) && inert?(p) }
  outcome = result.fetch('outcome')
  if outcome == 'unsupported'
    { id: id, status: 'unexecuted-unsupported', observation: outcome }
  else
    raise 'unexpected observation type' unless %w[syntax output].include?(outcome)
    raise 'syntax was not a parse error' if outcome == 'syntax' && result.fetch('phase') != 'parse'
    raise 'render has diagnostics' if outcome == 'output' && (result.fetch('phase') != 'render' || result.fetch('diagnostics') != [])
    expected = fixture['expectedBytes'] && utf8(fixture.fetch('expectedBytes'))
    raise 'expectation mismatch' unless (fixture.fetch('expected') == 'syntax' && !patterns.empty? && expected.nil?) || (fixture.fetch('expected') == 'output' && patterns.empty? && expected.is_a?(String))
    current = { source: source, context: context, outcome: outcome, reason: result['reason'], output: outcome == 'output' ? utf8(result.fetch('bytes')) : nil }
    spec = mk_spec(id, source, context, expected, patterns)
    verdict = run.call(spec)
    { id: id, status: verdict.fetch(:status).to_s, observation: outcome,
      actual: verdict[:actual], error: verdict[:error]&.class&.name,
      sourceDigest: fixture.fetch('sourceDigest'), sourceLocation: fixture.fetch('sourceLocation') }
  end
end
counts = rows.group_by { |r| r.fetch(:status) }.transform_values(&:length)
puts JSON.pretty_generate({ candidate: '6eacf91fefaa876585d1dd329a3a128e23f226e3',
  adapter: 'validated-source-bound-observation-replay', comparator: 'pinned Liquid::Spec::CLI::Runner.run_single_spec',
  rubyVersion: RUBY_VERSION, liquidVersion: Liquid::VERSION,
  fixturesSHA256: fixtures_digest, observationsSHA256: observed_digest,
  negativeControls: %w[operational-error source-drift wrong-diagnostic wrong-output context-drift],
  positiveControls: %w[syntax output], counts: counts, rows: rows })
