#!/usr/bin/env python3
"""Generate isolated GREEN shadows and retain raw, fail-closed observations."""
import argparse,hashlib,json,subprocess,sys,tarfile,shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser();p.add_argument('--output',type=Path,required=True);p.add_argument('--historical-work',type=Path,required=True);p.add_argument('--baseline-semantics',type=Path,required=True);a=p.parse_args()
out=a.output.resolve()
if out.is_relative_to(ROOT):raise SystemExit('output must be outside source checkout')
if subprocess.check_output(['git','status','--porcelain'],cwd=ROOT,text=True).strip():raise SystemExit('source checkout is not clean')
commit=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip();tree=subprocess.check_output(['git','rev-parse','HEAD^{tree}'],cwd=ROOT,text=True).strip()
for path,expected in [(a.historical_work,'fb3a0f363f1fd1e7d48cfaa6692499b6d6bcbff0fc328d7742c9bbd4a4ba29b1'),(a.baseline_semantics,'7d893e57314835af9f92201b22d3811764912a0894b3423b034e84f2962153f2')]:
 if hashlib.sha256(path.read_bytes()).hexdigest()!=expected:raise SystemExit(f'evidence hash mismatch: {path}')
out.mkdir(parents=True,exist_ok=False);plain=out/'plain';plain.mkdir();shadow=out/'shadow'
archive=subprocess.Popen(['git','archive',commit],cwd=ROOT,stdout=subprocess.PIPE)
with tarfile.open(fileobj=archive.stdout,mode='r|') as tar:tar.extractall(plain,filter='data')
if archive.wait():raise SystemExit('git archive failed')
shutil.copytree(plain,shadow)
def run(name,args):
 with (out/(name+'.stdout')).open('xb') as stdout,(out/(name+'.stderr')).open('xb') as stderr:
  proc=subprocess.run(args,cwd=ROOT,stdout=stdout,stderr=stderr)
 (out/(name+'.exit')).write_text(str(proc.returncode)+'\n')
 return proc.returncode
if run('instrument',[sys.executable,'-B',str(ROOT/'Tools/ParserCancellation/instrument-green.py'),str(shadow)]):raise SystemExit('instrumentation failed')
if run('negative-reinstrument',[sys.executable,'-B',str(ROOT/'Tools/ParserCancellation/instrument-green.py'),str(shadow)])==0:raise SystemExit('changed-source instrumentation guard failed')
count=0
for f in (plain/'Sources/Liquid').rglob('*.swift'):
 q=shadow/f.relative_to(plain);stripped=''.join(x for x in q.read_text().splitlines(keepends=True) if 'ParserAuditProbe.shared.' not in x)
 if stripped!=f.read_text():raise SystemExit('shadow differs beyond hook lines: '+str(f))
 count+=1
cache=out/'module-cache';cache.mkdir();harness=str(ROOT/'Tools/ParserCancellation/ProbeMain.swift')
for label,source in [('plain',plain),('instrumented',shadow)]:
 files=sorted(str(x) for x in (source/'Sources/Liquid').rglob('*.swift'))
 cmd=['xcrun','swiftc','-swift-version','6','-parse-as-library','-j','2','-module-cache-path',str(cache),'-module-name','LiquidAudit',*files,harness,'-o',str(out/('probe-'+label))]
 (out/(label+'-build-command.json')).write_text(json.dumps(cmd,indent=2)+'\n')
 if run('build-'+label,cmd):raise SystemExit('compiler failed: '+label)
for task in ['work','cancellation','extended','race','boundaries','semantics','lookaheads']:
 if run(task,[str(out/'probe-instrumented'),task]):raise SystemExit('GREEN control failed: '+task)
if run('plain-semantics',[str(out/'probe-plain'),'semantics']):raise SystemExit('uninstrumented semantics failed')
if (out/'plain-semantics.stdout').read_bytes()!=(out/'semantics.stdout').read_bytes():raise SystemExit('instrumented and uninstrumented semantics differ')
args=['--original',out/'cancellation.stdout','--extended',out/'extended.stdout','--race',out/'race.stdout','--boundaries',out/'boundaries.stdout','--work',out/'work.stdout','--historical-work',a.historical_work,'--baseline-semantics',a.baseline_semantics,'--green-semantics',out/'semantics.stdout','--lookaheads',out/'lookaheads.stdout']
if run('verify',[sys.executable,'-B',str(ROOT/'Tools/ParserCancellation/verify-green.py'),*map(str,args)]):raise SystemExit('GREEN accounting failed')
(out/'summary.json').write_text(json.dumps({'candidateCommit':commit,'candidateTree':tree,'hookStrippedSourceFiles':count,'status':'GREEN-accounted','historicalRED':'retained separately','postCheckpointRaces':'permitted and separately tested'},indent=2)+'\n')
print((out/'summary.json').read_text())
