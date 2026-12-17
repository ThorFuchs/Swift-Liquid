# SPDX-License-Identifier: Apache-2.0
# Ruby side of the Swift-Liquid/Ruby Liquid comparison. Started by
# Scripts/compare_with_ruby.py through Bundler with the pinned Gemfile.lock.
#
#   ruby bench.rb <Workloads.json> <Fixtures dir> <output dir> <samples> <warmup>
#
# Prints one JSON document; writes each workload's rendered output to the
# output directory so the driver can compare bytes with the Swift runner.
require 'json'
require 'liquid'

workloads_path, fixtures, output, samples, warmup = ARGV
samples = Integer(samples)
warmup = Integer(warmup)
spec = JSON.parse(File.read(workloads_path, encoding: 'UTF-8'))

class FixtureFileSystem
  def initialize(sources) = @sources = sources
  def read_template_file(name) = @sources.fetch(name)
end

# Same contract as the Swift runner's host_label filter.
module HostLabel
  def host_label(input, prefix, options = {}) = prefix + input + options['suffix']
end

def source_of(entry, fixtures)
  entry['source'] || File.read(File.join(fixtures, entry.fetch('file')), encoding: 'UTF-8')
end

def data_of(entry, fixtures)
  return entry.fetch('data') unless entry['dataFile']
  data = JSON.parse(File.read(File.join(fixtures, entry['dataFile']), encoding: 'UTF-8'))
  entry['dataKey'] ? { entry['dataKey'] => data } : data
end

def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

# Microseconds per iteration for each timed sample.
def measure(iterations, samples, warmup)
  warmup.times { yield }
  Array.new(samples) do
    start = clock
    iterations.times { yield }
    (clock - start) / iterations * 1e6
  end
end

partials = spec.fetch('partials').transform_values { |entry| source_of(entry, fixtures) }
environment = Liquid::Environment.build do |env|
  env.file_system = FixtureFileSystem.new(partials)
  env.register_filter(HostLabel)
end

results = {}
spec.fetch('workloads').each do |workload|
  name = workload.fetch('name')
  source = source_of(workload, fixtures)
  data = data_of(workload, fixtures)
  iterations = workload.fetch('iterations')
  template = Liquid::Template.parse(source, environment: environment)
  rendered = template.render!(data.dup)
  File.binwrite(File.join(output, "#{name}.out"), rendered)
  results[name] = {
    'iterations' => iterations,
    'parse_us' => measure(iterations, samples, warmup) { Liquid::Template.parse(source, environment: environment) },
    'render_us' => measure(iterations, samples, warmup) { template.render!(data.dup) },
    'parse_render_us' => measure(iterations, samples, warmup) { Liquid::Template.parse(source, environment: environment).render!(data.dup) }
  }
end

yjit = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?
puts JSON.generate({
  'engine' => yjit ? 'ruby-yjit' : 'ruby',
  'runtime' => RUBY_DESCRIPTION,
  'liquid' => Liquid::VERSION,
  'yjit' => yjit ? true : false,
  'results' => results
})
