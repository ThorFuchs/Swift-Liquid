#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Additional observable command and filesystem admission controls."""
import json, os, signal, subprocess, sys, tempfile
from pathlib import Path
binary=str(Path(sys.argv[1]).resolve()); failures=[]
def check(name, ok, detail):
 print(('PASS ' if ok else 'FAIL ')+name+': '+str(detail))
 if not ok: failures.append(name)
def run(args, cwd, stdin=None):
 return subprocess.run([binary,*map(str,args)], cwd=cwd, input=stdin, capture_output=True)
def diagnostic(r):
 try:return json.loads(r.stderr)['diagnostics'][0]['code']
 except Exception:return None
with tempfile.TemporaryDirectory() as d:
 root=Path(d); source=root/'root.liquid';source.write_text('{{ name }}');data=root/'context.json';data.write_text('{"name":"Ada"}');parts=root/'parts';parts.mkdir(); part=parts/'p.liquid';part.write_text('P')
 for name,target,opts in [('output-root',source,[]),('output-data',data,['--data',data]),('output-partial',part,['--partials',parts])]:
  old=target.read_bytes();r=run(['render',source,*opts,'--output',target,'--diagnostics','json'],root)
  check(name,r.returncode==2 and target.read_bytes()==old and diagnostic(r)=='cli.usage.destination_alias', (r.returncode,diagnostic(r)))
 link=root/'sym';link.symlink_to(source);hard=root/'hard';os.link(data,hard);parent=root/'parent';parent.symlink_to(root,target_is_directory=True)
 for name,target,opts in [('symlink',link,[]),('hardlink',hard,['--data',data]),('parent',parent/'root.liquid',[])]:
  r=run(['render',source,*opts,'--output',target,'--diagnostics','json'],root);check(name,r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias',(r.returncode,diagnostic(r)))
 missing=root/'not-a-directory'
 r=run(['render',source,'--output',source,'--partials',missing,'--diagnostics','json'],root)
 check('precedence-alias-first',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias',(r.returncode,diagnostic(r)))
 r=run(['render',source,'--partials',missing,'--output',source,'--diagnostics','json'],root)
 check('precedence-discovery-first',r.returncode==3 and diagnostic(r)=='cli.input.invalid',(r.returncode,diagnostic(r)))
 alternate=root/'ROOT.LIQUID'
 case_insensitive=alternate.exists()
 old=source.read_bytes();r=run(['render',source,'--output',alternate,'--diagnostics','json'],root)
 if case_insensitive: check('case-alias',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias' and source.read_bytes()==old,(r.returncode,diagnostic(r)))
 else: check('case-distinct',r.returncode==0 and source.read_bytes()==old and alternate.exists(),(r.returncode,alternate.exists(),diagnostic(r)))
 r=run(['render',source,'--output',alternate,'--diagnostics','json'],root)
 if case_insensitive: check('case-existing-alias',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias' and source.read_bytes()==old,(r.returncode,diagnostic(r)))
 else: check('case-existing-distinct',r.returncode==0 and source.read_bytes()==old and alternate.exists(),(r.returncode,diagnostic(r)))
 metrics_alternate=root/'CONTEXT.JSON'; original_data=data.read_bytes(); metrics_alias=metrics_alternate.exists()
 r=run(['render',source,'--data',data,'--metrics',metrics_alternate,'--diagnostics','json'],root)
 if metrics_alias: check('metrics-case-alias',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias' and data.read_bytes()==original_data,(r.returncode,diagnostic(r)))
 else: check('metrics-case-distinct',r.returncode==0 and data.read_bytes()==original_data and metrics_alternate.exists(),(r.returncode,diagnostic(r)))
 r=run(['render',root,'--metrics',root,'--diagnostics','json'],root)
 check('metrics-alias-before-file-type',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias',(r.returncode,diagnostic(r)))
 missing_input=root/'absent-input'
 r=run(['render',missing_input,'--metrics',missing_input,'--diagnostics','json'],root)
 check('metrics-alias-before-missing-input',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias',(r.returncode,diagnostic(r)))
 r=run(['render',source,'--metrics',root,'--diagnostics','json'],root)
 check('metrics-directory-output-error',r.returncode==7 and diagnostic(r)=='cli.output.failed',(r.returncode,diagnostic(r)))
 r=run(['render',source,'--metrics',source,'--diagnostics','json'],root)
 check('metrics-input-alias',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias' and source.exists(),(r.returncode,diagnostic(r)))
 r=run(['render',source,'--output',root/'out','--metrics',parent/'out','--diagnostics','json'],root);check('destination-pair',r.returncode==2 and diagnostic(r)=='cli.usage.destination_alias',(r.returncode,diagnostic(r)))
 fifo=root/'input-fifo';os.mkfifo(fifo);p=subprocess.Popen([binary,'render',str(fifo),'--output',str(fifo),'--diagnostics','json'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 try:
  status=p.wait(timeout=2);err=p.stderr.read();check('alias-before-input-read',status==2 and json.loads(err)['diagnostics'][0]['code']=='cli.usage.destination_alias',status)
 except subprocess.TimeoutExpired:
  p.kill();p.communicate();check('alias-before-input-read',False,'blocked reading FIFO')
 hidden=parts/'.hidden.liquid';hidden.write_text('H')
 outside=root/'outside.liquid';outside.write_text('O')
 (parts/'linked.liquid').symlink_to(outside)
 graphRoot=root/'graph.liquid';graphRoot.write_text("{% render 'p' %}{% render 'linked' %}{% render '.hidden' %}")
 r=run(['inspect','dependencies',graphRoot,'--partials',parts,'--format','json'],root)
 graph=json.loads(r.stdout);names=[n['id']['name'] for n in graph['nodes'] if n['id']['kind']=='partial']
 check('hidden-and-symlink-partials-skipped',r.returncode==0 and 'p' in names and 'linked' not in names and '.hidden' not in names,(r.returncode,names))
 bad=root/'bad.liquid';bad.write_text('{% if %}');r=run(['validate',bad,'--diagnostics','json'],root);check('syntax-category',r.returncode==4 and diagnostic(r)=='liquid.syntax',(r.returncode,diagnostic(r)))
 bad.write_text('{{ x | unknown }}');r=run(['render',bad,'--strict-filters','--diagnostics','json'],root);check('runtime-category',r.returncode==5 and diagnostic(r)=='liquid.runtime',(r.returncode,diagnostic(r)))
 data.write_text('[]');r=run(['render',source,'--data',data,'--diagnostics','json'],root);check('input-category',r.returncode==3 and diagnostic(r)=='cli.input.invalid',(r.returncode,diagnostic(r)))
 r=run(['render','-','--data','-','--syntax-mode','invalid','--diagnostics','json'],root)
 check('argument-order-stdin-first',r.returncode==2 and diagnostic(r)=='cli.usage.stdin_conflict',(r.returncode,diagnostic(r)))
 r=run(['render','-','--syntax-mode','invalid','--data','-','--diagnostics','json'],root)
 check('argument-order-syntax-first',r.returncode==2 and diagnostic(r)=='cli.usage.invalid',(r.returncode,diagnostic(r)))
 for command in [['inspect','--help'],['analyze','--help']]:
  r=run(command,root);check('group-help-'+command[0],r.returncode==0 and b'Usage:' in r.stdout,(r.returncode,r.stdout[:70]))
 p=subprocess.Popen([binary,'render',str(fifo)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
 p.terminate();p.communicate(timeout=5)
 check('signal-termination',p.returncode == -signal.SIGTERM,p.returncode)
 r=run(['render',source,'--diagnostics','json','--diagnostics','text'],root);check('ambiguous-selector-text',r.returncode==2 and r.stderr.startswith(b'liquid:'),(r.returncode,r.stderr[:90]))
 name=root/'-starts-dash';name.write_text('good');r=run(['render','--','-starts-dash'],root);check('end-options',r.returncode==0 and r.stdout==b'good',(r.returncode,r.stderr[:90]))
 # Direct parser inputs provide verified source identity but no invented byte extent.
 bad.write_text("{% if %}")
 r=run(['validate',bad,'--diagnostics','json'],root)
 loc=json.loads(r.stderr)['diagnostics'][0].get('source')
 check('root-source-identity',r.returncode==4 and loc=={'role':'root','extent':'unavailable'},loc)
 named=parts/'café.liquid';named.write_text("P")
 source.write_text("{% render 'café' %}")
 inventory=run(['inspect','dependencies',source,'--partials',parts,'--format','json'],root)
 names=[node['id']['name'] for node in json.loads(inventory.stdout)['nodes'] if node['id']['kind']=='partial']
 discovered=next(name for name in names if name != 'p')
 named.write_text("{% if %}")
 r=run(['render',source,'--partials',parts,'--diagnostics','json'],root)
 loc=json.loads(r.stderr)['diagnostics'][0].get('source')
 check('partial-source-identity',r.returncode==4 and loc=={'role':'partial','name':discovered,'extent':'unavailable'} and loc['name'].encode() == discovered.encode(),loc)
 named.unlink();source.write_text('{{ name }}')
 for command in [['render','--help'],['validate','--help'],['inspect','template','--help'],['inspect','dependencies','--help']]:
  r=run(command,root);check('command-help-'+ '-'.join(command[:-1]),r.returncode==0 and b'Usage:' in r.stdout and b'Example:' in r.stdout,(r.returncode,r.stdout[:70]))
 r=run(['render','--help','--diagnostics','json','--diagnostics','text'],root)
 check('ambiguous-help-selector',r.returncode==2 and r.stderr.startswith(b'liquid:'),(r.returncode,r.stderr[:90]))
 depRoot=root/'dep-root.liquid';depRoot.write_text('{% if %}')
 r=run(['inspect','dependencies',depRoot,'--diagnostics','json'],root)
 loc=json.loads(r.stderr)['diagnostics'][0].get('source')
 check('dependency-root-syntax-identity',r.returncode==4 and loc=={'role':'root','extent':'unavailable'},loc)
 depRoot.write_text('ok'); depParts=root/'dep-parts';depParts.mkdir();(depParts/'bad.liquid').write_text('{% if %}')
 r=run(['inspect','dependencies',depRoot,'--partials',depParts,'--diagnostics','json'],root)
 loc=json.loads(r.stderr)['diagnostics'][0].get('source')
 check('dependency-partial-syntax-identity',r.returncode==4 and loc=={'role':'partial','name':'bad','extent':'unavailable'},loc)
 r=run(['render',source,'--unknown','--diagnostics','json'],root);check('selected-json-one-document',r.returncode==2 and r.stderr.endswith(b'\n') and json.loads(r.stderr)['schemaVersion']==1,(r.returncode,len(r.stderr)))
 # Search the actual encoded boundary, including the final newline.
 for label,char,ceiling in [('ascii','q',70000),('unicode','é',35000),('escaped','"',35000)]:
  low,high=0,ceiling
  while low+1<high:
   middle=(low+high)//2
   probe=run(['render',source,'--'+char*middle,'--diagnostics','json'],root)
   if diagnostic(probe)=='cli.diagnostics_overflow': high=middle
   else: low=middle
  below=run(['render',source,'--'+char*low,'--diagnostics','json'],root)
  above=run(['render',source,'--'+char*(low+1),'--diagnostics','json'],root)
  check('encoded-boundary-'+label,below.returncode==above.returncode==2 and len(below.stderr)<=65536 and len(below.stderr)>=65534 and diagnostic(below)=='cli.usage.invalid' and diagnostic(above)=='cli.diagnostics_overflow',(low,len(below.stderr),len(above.stderr),diagnostic(above)))
 r=run(['render',source,'--'+'q'*70000,'--diagnostics','json'],root);check('diagnostic-overflow',r.returncode==2 and len(r.stderr)<=65536 and diagnostic(r)=='cli.diagnostics_overflow',(r.returncode,len(r.stderr),diagnostic(r)))
print('failures',failures)
sys.exit(bool(failures))
