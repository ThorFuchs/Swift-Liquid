# SPDX-License-Identifier: Apache-2.0
# Narrow, inert-data qualification of three exact pinned fixture files.
require 'json'
require 'yaml'
require 'digest'
root, matrix_path = ARGV
files = {
  'specs/parser_errors/if.yml' => '6320d4e352e314b53bae95a9242e0f401304aedbb6236a43efb976025aa1181f',
  'specs/parser_errors/unless.yml' => 'd340e5358499cfb8df267442111c19bbb999420cad2bdc854b0a790aa9a55e99',
  'specs/liquid_ruby/multiline_if.yml' => 'cd6cbfd15b9bd64562a87d77efb65cde53338d2255642673dcc80ef56a5f0e82'
}.freeze
expected_count = {'specs/parser_errors/if.yml' => 177, 'specs/parser_errors/unless.yml' => 181,
                  'specs/liquid_ruby/multiline_if.yml' => 7}.freeze
def primitive?(value, depth = 0)
  return false if depth > 16
  case value
  when NilClass, TrueClass, FalseClass, String, Integer then true
  when Float then value.finite?
  when Array then value.size <= 256 && value.all? { |x| primitive?(x, depth + 1) }
  when Hash then value.size <= 256 && value.all? { |k, v| k.is_a?(String) && primitive?(v, depth + 1) }
  else false
  end
end
matrix = JSON.parse(File.read(matrix_path));out=[]
files.each do |file,digest|
  bytes = File.binread(File.join(root,file));abort 'source digest drift' unless Digest::SHA256.hexdigest(bytes)==digest
  fixtures=YAML.safe_load(bytes,aliases:false);abort 'fixture list drift' unless fixtures.is_a?(Array) && fixtures.length==expected_count.fetch(file)
  abort 'duplicate fixture name' unless fixtures.map { |f| f.fetch('name') }.uniq.length==fixtures.length
  by_name=fixtures.to_h { |f| [f.fetch('name'),f] }
  variants=matrix.select { |x| x.dig('sourceLocation','file')==file }
  abort 'variant count drift' unless variants.length==fixtures.length && variants.map { |x| x.fetch('case') }.sort==by_name.keys.sort
  variants.each do |v|
    f=by_name.fetch(v.fetch('case')); allowed=file.include?('parser_errors/') ? %w[name template errors complexity] : %w[name template expected complexity environment filesystem caller_location]
    abort 'unknown fixture shape' unless (f.keys-allowed).empty? && f.fetch('template').is_a?(String) && f.fetch('template').bytesize<=4096
    abort 'policy drift' unless v.fetch('sourceDigest')==digest && v.fetch('selected') && !v.fetch('disabled') && v.fetch('parserMode')=='strict2' && v.fetch('renderMode')=='raise'
    source=f.fetch('template');abort 'partial capability not admitted' if source.match?(/\{%\s*-?\s*(include|render)\b/)
    env=f.fetch('environment',{});abort 'unsupported environment' unless env.is_a?(Hash) && primitive?(env)
    fs=f.fetch('filesystem',{});abort 'unsupported filesystem' unless fs.is_a?(Hash) && (fs.keys-['_error-message']).empty? && primitive?(fs)
    if f.key?('errors')
      errors=f.fetch('errors');abort 'unexpected errors shape' unless errors.is_a?(Hash) && errors.keys==['parse_error'] && errors['parse_error'].is_a?(Array) && errors['parse_error'].all? { |s| s.is_a?(String) }
      outcome='syntax';expected=nil;diagnostics=errors['parse_error']
    else
      output=f.fetch('expected');abort 'non-string expectation' unless output.is_a?(String)
      outcome='output';expected=output.bytes;diagnostics=[]
    end
    out << {id:v.fetch('caseID'),mode:'strict2',sourceBytes:source.bytes,expected:outcome,expectedBytes:expected,
            expectedCalls:{},expectedDiagnostics:diagnostics,contextJSON:JSON.generate(env),observationOnly:true,
            sourceDigest:digest,sourceLocation:v.fetch('sourceLocation'),renderMode:'raise',fixtureErrorPatterns:diagnostics}
  end
end
abort 'identity drift' unless out.length==365 && out.map { |x| x[:id] }.uniq.length==365
puts JSON.pretty_generate(out)
