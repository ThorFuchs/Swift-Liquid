import concurrent.futures, json, os, subprocess
from pathlib import Path
R=Path('/private/tmp/api01-continuation'); root=R/'probes'; out=R/'results'; root.mkdir(exist_ok=True);out.mkdir(exist_ok=True)
methods={'throwing':'render','located':'renderLocatingFailures','recovering':'renderWithDiagnostics','metrics':'renderWithMetrics','recovering_metrics':'renderWithDiagnosticsAndMetrics'}
header='''import Liquid
func probe(engine: LiquidEngine, raw: String, parsed: LiquidTemplate, context: LiquidObject, registry: LiquidTemplateRegistry, hosts: [LiquidHostObject], resolver: LiquidTemplateNameResolver, environment: LiquidSystemEnvironment) async throws {
'''
rows=[]
for base in ('raw','parsed'):
 for comp in ('dictionary','lazy_resolver','exact_registry','closed_system'):
  for host in (False,True):
   for policy,method in methods.items():
    ident=f'{base}__{comp}__{"hosts" if host else "values"}__{policy}'
    args=['template: raw' if base=='raw' else 'parsed']
    if comp=='closed_system': args+=['environment: environment']
    else: args+=['context: context']
    if host: args+=['hostObjects: hosts']
    if comp=='dictionary': args+=['templates: [:]']
    if comp=='lazy_resolver': args+=['partialSources: [:]','resolver: resolver']
    if comp in ('exact_registry','closed_system'): args+=['registry: registry']
    text=header+'  _ = try await engine.'+method+'('+', '.join(args)+')\n}\n'
    p=root/(ident+'.swift');p.write_text(text)
    rows.append({'id':ident,'root':base,'composition':comp,'hostObjects':host,'policy':policy,'source':str(p),'call':method+'('+', '.join(args)+')'})
env=os.environ.copy();env['CLANG_MODULE_CACHE_PATH']='/private/tmp/api01-evidence/clang-cache'
def run(row):
 command=['xcrun','swiftc','-swift-version','6','-typecheck','-I','/private/tmp/api01-current-build/out/Products/Debug',row['source']]
 p=subprocess.run(command,capture_output=True,text=True,env=env)
 (out/(row['id']+'.stdout')).write_text(p.stdout);(out/(row['id']+'.stderr')).write_text(p.stderr)
 return dict(row,exitCode=p.returncode,result='TYPECHECKS' if p.returncode==0 else 'REJECTED',command=command)
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor: result=list(executor.map(run,rows))
(R/'matrix.json').write_text(json.dumps({'schema':'swift-liquid-render-compile-matrix/v1','sourceCommit':'f649c43f9897a360fa484a7bbc3fc1c979f21649','method':'individual Swift 6 type-check only; no runtime behavior implied','rows':result},indent=2)+'\n')
print('rows',len(result),'typechecks',sum(r['exitCode']==0 for r in result),'rejected',sum(r['exitCode']!=0 for r in result))
