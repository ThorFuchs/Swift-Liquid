#!/usr/bin/env python3
"""Process-isolated calibrated SOEP primitive measurements."""
import datetime,json,statistics,subprocess,sys,time
from pathlib import Path
primitive,ast,calibration,output=sys.argv[1:]
out=Path(output);out.mkdir(parents=True,exist_ok=False)
rows=[];cal=[]
def run(cmd,meta):
 started=datetime.datetime.now(datetime.timezone.utc).isoformat();begin=time.monotonic_ns()
 p=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True);stdout,stderr=p.communicate(timeout=90);elapsed=time.monotonic_ns()-begin
 row={'command':cmd,'startedUTC':started,'pid':p.pid,'exit':p.returncode,'externalNanoseconds':elapsed,'stderr':stderr,**meta}
 if p.returncode!=0:
  row['stdout']=stdout;(out/'failure.json').write_text(json.dumps(row,indent=2)+'\n');raise RuntimeError('probe failed: '+str(cmd))
 row['observation']=json.loads(stdout);return row
for r in range(7):
 for flag in (('clocked','unclocked') if r%2==0 else ('unclocked','clocked')):
  cal.append(run([calibration,'benchmark','oracle','combining','500000',flag],{'round':r,'flag':flag}))
(out/'calibration.json').write_text(json.dumps(cal,indent=2)+'\n')
groups=[]
for n,it in [(16,1000),(8192,32)]:
 groups.append(('events-'+str(n),[[primitive,k,str(n),str(it),'7'] for k in ('array-growth','contiguous-growth','unique-growth','array-reserved','contiguous-reserved','unique-reserved')]))
 groups.append(('blocks-'+str(n),[[primitive,k,str(n),str(it),'7'] for k in ('blocks-array','blocks-unique')]))
 groups.append(('markers-'+str(n),[[primitive,k,str(n),str(it),'7'] for k in ('markers-scalar','markers-inline')]))
for shape,n,it in [(0,16,5000),(1,2048,64),(2,2048,64),(3,2048,64),(4,2048,64),(1,8192,32),(2,8192,32)]:
 groups.append((f'source-{shape}-{n}',[[primitive,k,str(n),str(it),str(shape)] for k in ('source-direct','source-utf8span','source-materialized','source-span')]))
 groups.append((f'source-acquisition-{shape}-{n}',[[primitive,k,str(n),str(it),str(shape)] for k in ('source-count','source-view-count')]))
for n,it in [(16,1000),(4096,32)]:groups.append((f'ast-{n}',[[ast,k,str(n),str(it)] for k in ('direct','unique-convert')]))
for n in (32,128):groups.append((f'ast-deep-{n}',[[ast,'deep',str(n),'100']]))
def stats(values):
 m=statistics.median(values);return {'medianNanoseconds':m,'madPercent':statistics.median(abs(x-m) for x in values)/m*100 if m else None,'samples':len(values)}
for group,commands in groups:
 groupRows=[]
 def rounds(start,stop):
  for r in range(start,stop):
   for slot in range(len(commands)):
    cmd=commands[(r+slot)%len(commands)];row=run(cmd,{'group':group,'round':r,'slot':slot});groupRows.append(row)
 rounds(0,7)
 summaries={cmd[1]:stats([x['observation']['elapsedNanoseconds'] for x in groupRows if x['command']==cmd]) for cmd in commands}
 noisy=any(v['madPercent'] is not None and v['madPercent']>15 for v in summaries.values())
 if noisy:
  rounds(7,14);summaries={cmd[1]:stats([x['observation']['elapsedNanoseconds'] for x in groupRows if x['command']==cmd]) for cmd in commands}
 # Each group computes an identical scalar result for equivalent operations.
 checks={x['observation']['checksum'] for x in groupRows}
 if len(checks)!=1:
  (out/'checksum-failure.json').write_text(json.dumps(groupRows,indent=2)+'\n');raise RuntimeError('cross-variant checksum mismatch: '+group)
 rows.append({'group':group,'initialNoiseAbove15Percent':noisy,'summary':summaries,'samples':groupRows})
 (out/'measurements.json').write_text(json.dumps({'groups':rows},indent=2)+'\n')
 print(group, 'complete',flush=True)
