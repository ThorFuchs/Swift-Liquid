import json,subprocess,tempfile,hashlib
from pathlib import Path
binary=Path('/private/tmp/api01-current-build/out/Products/Debug/liquid')
observations=[]
with tempfile.TemporaryDirectory(prefix='api02-cli-') as name:
 root=Path(name);part=root/'parts';part.mkdir();(part/'p.liquid').write_text('P:{{ name }}')
 tpl=root/'page.liquid';tpl.write_text("Hello {{ name }} {% render 'p', name: name %}")
 ctx=root/'context.json';ctx.write_text('{"name":"Ada"}')
 bad=root/'bad.liquid';bad.write_text('{% if %}')
 invalid=root/'invalid.bin';invalid.write_bytes(b'\xff')
 out=root/'out.txt';out.write_text('old-output')
 metrics=root/'metrics.json'
 def run(id,args,stdin=b'',files=()):
  p=subprocess.run([str(binary),*map(str,args)],input=stdin,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=15)
  def redact(b):return b.decode('utf-8','backslashreplace').replace(str(root),'<ROOT>')
  row={'id':id,'arguments':[str(v).replace(str(root),'<ROOT>') for v in args],'stdinUTF8':redact(stdin),'exitCode':p.returncode,'stdout':redact(p.stdout),'stderr':redact(p.stderr),'filesAfter':{str(x.relative_to(root)):x.read_text(errors='replace') if x.is_file() else None for x in files}}
  observations.append(row)
 run('first_render',['render',tpl,'--data',ctx,'--partials',part])
 run('stdin',['render','-','--data',ctx],b'Hello {{ name }}')
 run('double_stdin',['render','-','--data','-'],b'{}')
 run('validate',['validate',tpl])
 run('bad_syntax',['validate',bad,'--syntax-mode','strict'])
 run('output',['render',tpl,'--data',ctx,'--partials',part,'--output',out],files=[out])
 run('output_preserved_on_syntax',['render',bad,'--output',out],files=[out])
 run('inspection',['analyze',tpl,'--format','json'])
 run('dependencies',['analyze',tpl,'--dependencies','--partials',part,'--format','json'])
 run('duplicate_option',['render',tpl,'--data',ctx,'--data',ctx])
 run('duplicate_flag',['render',tpl,'--strict-filters','--strict-filters'])
 run('missing_option',['render',tpl,'--data'])
 run('invalid_mode',['validate',tpl,'--syntax-mode','bogus'])
 run('analyze_partial_without_dependencies',['analyze',tpl,'--partials',part])
 run('missing_reference_finding',['analyze','-','--dependencies','--format','json'],b"{% render 'missing' %}")
 run('invalid_utf8',['validate',invalid])
 run('source_capacity',['validate','-'],b'x'*1048577)
 run('strict_unknown_filter',['render','-','--strict-filters'],b'{{ name | unknown }}')
 run('unknown_filter_default',['render','-'],b'{{ name | unknown }}')
 run('command_help_preempts_invalid',['render','--not-real','--help'])
 run('root_version',['--version'])
 run('help_short_subcommand',['render','-h'])
 run('metrics',['render','-','--metrics',metrics],b'ok',files=[metrics])
 alias=root/'alias.liquid';alias.write_text('input')
 run('output_aliases_input',['render',alias,'--output',alias],files=[alias])
 (root/'array.json').write_text('[]');run('non_object_data',['render','-','--data',root/'array.json'],b'hi')
 (root/'dup.json').write_text('{"x":1,"x":2}');run('duplicate_json_keys',['render','-','--data',root/'dup.json'],b'hi')
 # Avoid retaining the 1 MiB input while retaining its size and digest.
 for row in observations:
  if len(row['stdinUTF8'])>4096:
   data=row['stdinUTF8'].encode(); row['stdinBytes']=len(data);row['stdinSHA256']=hashlib.sha256(data).hexdigest();row['stdinUTF8']=None
 Path('/private/tmp/api02-evidence/observations.json').write_text(json.dumps({'binarySHA256':hashlib.sha256(binary.read_bytes()).hexdigest(),'candidateCommit':'f649c43f9897a360fa484a7bbc3fc1c979f21649','method':'isolated temporary fixtures; macOS ARM64; no semantic comparator','rows':observations},indent=2,ensure_ascii=False)+'\n')
 for x in observations:print(x['id'],'exit',x['exitCode'],'stdout',repr(x['stdout'][:70]),'stderr',repr(x['stderr'][:100]))
