#!/usr/bin/env python3
"""Reproduce bounded audit probes in a disposable shadow; raw RED remains RED."""
import argparse,hashlib,json,subprocess,sys,tarfile
from pathlib import Path
BASE='259687e877094f241b1c8dd13d16404f150c1426'
ROOT=Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser();p.add_argument('--output',type=Path,required=True);a=p.parse_args()
out=a.output.resolve()
if out.is_relative_to(ROOT): raise SystemExit('output must be outside audited checkout')
out.mkdir(parents=True,exist_ok=False)
shadow=out/'shadow';shadow.mkdir()
archive=subprocess.Popen(['git','archive',BASE],cwd=ROOT,stdout=subprocess.PIPE)
with tarfile.open(fileobj=archive.stdout,mode='r|') as tar: tar.extractall(shadow,filter='data')
if archive.wait()!=0: raise SystemExit('baseline archive failed')
def run(name,args):
 with (out/(name+'.stdout')).open('xb') as stdout,(out/(name+'.stderr')).open('xb') as stderr:
  result=subprocess.run(args,cwd=ROOT,stdout=stdout,stderr=stderr)
 (out/(name+'.exit')).write_text(str(result.returncode)+'\n')
 return result.returncode
if run('instrument',[sys.executable,'-B',str(ROOT/'Tools/ParserResourceAudit/instrument.py'),str(shadow)]): raise SystemExit('instrumentation failed')
if run('negative-reinstrument',[sys.executable,'-B',str(ROOT/'Tools/ParserResourceAudit/instrument.py'),str(shadow)])==0: raise SystemExit('changed-source guard did not reject')
files=sorted(str(x) for x in (shadow/'Sources/Liquid').rglob('*.swift'))
cache=out/'module-cache';cache.mkdir()
cmd=['xcrun','swiftc','-swift-version','6','-parse-as-library','-j','2','-module-cache-path',str(cache),'-module-name','LiquidAudit',*files,str(ROOT/'Tools/ParserResourceAudit/ProbeMain.swift'),'-o',str(out/'probe')]
(out/'build-command.json').write_text(json.dumps(cmd,indent=2)+'\n')
if run('build',cmd): raise SystemExit('shadow build failed')
work=run('work',[str(out/'probe'),'work']); red=run('cancellation-red',[str(out/'probe'),'cancellation'])
if work!=0 or red!=1: raise SystemExit(f'unexpected probe exit: work={work} red={red}')
w=json.loads((out/'work.stdout').read_text()); c=json.loads((out/'cancellation-red.stdout').read_text())
if len(w['rows'])!=360 or len(w['renderBudgetChecks'])!=6 or w['failures'] or len(c['rows'])!=43 or any(not r['gateReached'] or r['outcome']=='other' for r in c['rows']): raise SystemExit('incomplete or operationally failed evidence')
for r in c['rows']:
 phase,mode,result=r['phase'],r['mode'],r['outcome']
 if phase.startswith('public_'):
  want='syntax' if mode in ('lax','strict') else 'cancellation'
 elif phase=='quoted_scan' and r['sourceBytes']==4102:
  want='syntax' if mode in ('lax','strict') else 'cancellation'
 elif phase in ('validation_expression','before_template_return'):
  want='success'
 else: want='cancellation'
 if result!=want: raise SystemExit(f'observation drift: {phase}/{mode}/{r["sourceBytes"] if "sourceBytes" in r else "pre"}: {result} != {want}')
if c['failureCount']!=18: raise SystemExit('unexpected RED count')
meta={'baseline':BASE,'baselineTree':'bac45750235cdd44af9967900e2fcfe6905d5626','workRows':len(w['rows']),'workExit':work,'cancellationRows':len(c['rows']),'redExit':red,'redFailures':c['failureCount'],'note':'shadow instrumentation; RED outcomes are not passing cancellation assertions'}
(out/'observation-summary.json').write_text(json.dumps(meta,indent=2)+'\n')
print(json.dumps(meta,indent=2))
