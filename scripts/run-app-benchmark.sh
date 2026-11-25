#!/bin/sh
set -eu
REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUTPUT_DIR=${1:-"$REPO_DIR/planning/results/local/app-benchmark-$(date +%Y%m%d-%H%M%S)"}
APP_BUNDLE=${WOODY_APP_BUNDLE:-"$REPO_DIR/dist/Woody.app"}
PROBE="$REPO_DIR/.build/tools/process-footprint"
mkdir -p "$REPO_DIR/.build/tools" "$OUTPUT_DIR"
clang -O2 -Wall -Wextra -mmacosx-version-min=14.0 "$REPO_DIR/scripts/process-footprint.c" -lproc -o "$PROBE"
python3 - "$REPO_DIR" "$OUTPUT_DIR" "$APP_BUNDLE" "$PROBE" <<'PY'
import datetime,json,os,pathlib,signal,subprocess,sys,time,uuid

root,output,app,probe=map(lambda value:pathlib.Path(value).resolve(),sys.argv[1:])
if not (app/'Contents/MacOS/Woody').is_file():
    raise SystemExit(f'Build the Release application first: {app}')

def save(path,value):
    temporary=path.with_suffix(path.suffix+'.tmp')
    temporary.write_text(json.dumps(value,indent=2,ensure_ascii=False)+'\n')
    temporary.replace(path)

def footprint(pid,known=()):
    command=[str(probe),str(pid),'--probe-unpublished-coalition']
    for value in known: command+=['--known-pid',str(value)]
    begin=time.monotonic()
    result=subprocess.run(command,check=True,text=True,capture_output=True,timeout=10)
    body=json.loads(result.stdout)
    body['probeElapsedMs']=(time.monotonic()-begin)*1000
    return body

def process_start(snapshot,pid):
    return next((item.get('startAbsoluteTime') for item in snapshot.get('processes',[]) if item['pid']==pid),None)

def run_scenario(name):
    directory=output/name
    workspace=directory/'workspace'
    data=directory/'app-data'
    workspace.mkdir(parents=True,exist_ok=True)
    data.mkdir(parents=True,exist_ok=True)
    if any(workspace.iterdir()): raise RuntimeError(f'Use a fresh benchmark directory: {workspace}')
    if name=='tabs':
        for index in range(1,11):
            line=(f'buffer {index:02d} · native text and viewport benchmark'.replace('·','-')+' '*100+'\n').encode('ascii')
            text=(line*((102400//len(line))+1))[:102400]
            (workspace/f'buffer-{index:02d}.txt').write_bytes(text)
    report=directory/'app-report.json'
    started=pathlib.Path(str(report)+'.started.json')
    token=str(uuid.uuid4())
    app_log=directory/'app.log';app_log.touch()
    opener_log=(directory/'launch.log').open('w')
    command=['/usr/bin/open','-n','-W','-a',str(app),'--env',f'WOODY_DATA_DIR={data}',
        '--env',f'WOODY_BENCHMARK_RUN_ID={token}','-o',str(app_log),'--stderr',str(app_log),
        '--args','--benchmark-report',str(report),'--benchmark-workspace',str(workspace),
        '--benchmark-scenario',name,'--benchmark-run-id',token,'--keep-open','-NSAppSleepDisabled','YES']
    launch=subprocess.Popen(command,stdout=opener_log,stderr=subprocess.STDOUT)
    pid=None;start_identity=None;samples=[];native=None
    try:
        deadline=time.monotonic()+90
        while time.monotonic()<deadline and not started.exists():
            if launch.poll() is not None: raise RuntimeError(f'LaunchServices exited before the benchmark started; inspect {app_log}')
            time.sleep(.1)
        if not started.exists():raise RuntimeError(f'No benchmark startup report appeared; inspect {app_log}')
        first=json.loads(started.read_text())
        if first.get('runId')!=token:raise RuntimeError('Benchmark startup identity differs from this launch')
        pid=int(first['nativePID'])
        first_sample=footprint(pid)
        start_identity=process_start(first_sample,pid)
        if not start_identity:raise RuntimeError('The launched App PID has no readable process start identity')
        samples.append(first_sample)
        while time.monotonic()<deadline and not report.exists():
            time.sleep(.7)
            samples.append(footprint(pid))
        if not report.exists():raise RuntimeError(f'Benchmark did not finish; inspect {app_log}')
        native=json.loads(report.read_text())
        if native.get('runId')!=token or int(native.get('nativePID',-1))!=pid:raise RuntimeError('Benchmark result does not belong to the launched App')
        # Post-render samples are distinguished from startup/render observations.
        phase_boundary=len(samples)
        for _ in range(5):
            time.sleep(.5)
            samples.append(footprint(pid,native.get('pluginProcesses',[])))
        save(directory/'footprint-samples.json',{'status':'measured','scenario':name,'postRenderSampleStartIndex':phase_boundary,
            'attribution':'Developer opt-in unpublished coalition flavor 20 + SDK-declared proc_pid_rusage(RUSAGE_INFO_V4)',
            'notLinkedIntoApp':True,'samples':samples})
        complete=[sample for sample in samples if sample['coverage']['completeAttribution']]
        final=samples[-1]
        result={'status':native.get('status'),'scenario':name,'passed':native.get('passed') is True,
            'passedMeaning':'The real scenario ran and restored text. No performance budget is automatically asserted.',
            'nativePID':pid,'buildConfiguration':native.get('buildConfiguration'),'machine':final.get('machine'),
            'coreFootprintBytes':final.get('coreFootprintBytes'),'inclusiveFootprintBytes':final.get('inclusiveFootprintBytes'),
            'attributedCoreFootprintBytes':final['attributedCoreFootprintBytes'],'attributedInclusiveFootprintBytes':final['attributedInclusiveFootprintBytes'],
            'maximumObservedAttributedCoreFootprintBytes':max(sample['attributedCoreFootprintBytes'] for sample in samples),
            'maximumObservedAttributedInclusiveFootprintBytes':max(sample['attributedInclusiveFootprintBytes'] for sample in samples),
            'maximumObservedCompleteInclusiveFootprintBytes':max((sample['inclusiveFootprintBytes'] for sample in complete),default=None),
            'attributionCompleteForAllSamples':len(complete)==len(samples),
            'coverage':final['coverage'],'processes':final['processes'],'render':native.get('render'),
            'physicalInputToDisplayMeasured':False,'appReport':str(report),'rawMemorySamples':str(directory/'footprint-samples.json'),
            'measurementNote':'rAF is a software scheduling proxy. Sampled footprint maxima are not a continuous peak or RSS.'}
        save(directory/'summary.json',result)
        if native.get('passed') is not True:raise RuntimeError(native.get('error','The application scenario failed'))
        print(f"{name}: measured {len(samples)} memory snapshots, attribution complete={result['attributionCompleteForAllSamples']}",flush=True)
        return result
    finally:
        # Only terminate the specific launch that produced this run's startup token and PID.
        if pid is None:
            try:
                listing=subprocess.check_output(['/bin/ps','-axo','pid=,args='],text=True,timeout=5)
                for line in listing.splitlines():
                    if token not in line or '--benchmark-run-id' not in line:continue
                    candidate=int(line.lstrip().split(None,1)[0])
                    snapshot=footprint(candidate)
                    row=next((item for item in snapshot['processes'] if item['pid']==candidate),None)
                    if row and pathlib.Path(row['path']).resolve()==(app/'Contents/MacOS/Woody').resolve():
                        pid=candidate;start_identity=row.get('startAbsoluteTime');break
            except (ValueError,subprocess.SubprocessError):pass
        if pid and start_identity:
            try:
                current=footprint(pid)
                if process_start(current,pid)==start_identity:
                    os.kill(pid,signal.SIGTERM)
                    for _ in range(30):
                        if launch.poll() is not None:break
                        time.sleep(.1)
                    if launch.poll() is None:
                        current=footprint(pid)
                        if process_start(current,pid)==start_identity:os.kill(pid,signal.SIGKILL)
            except (ProcessLookupError,subprocess.SubprocessError):pass
        try:launch.wait(timeout=5)
        except subprocess.TimeoutExpired:launch.terminate();launch.wait(timeout=5)
        opener_log.close()

results=[]
try:
    for scenario in ['empty','tabs']:results.append(run_scenario(scenario))
    summary={'status':'measured','passed':all(result['passed'] for result in results),'performanceBudgetsApplied':False,
        'generatedAt':datetime.datetime.now(datetime.timezone.utc).isoformat(),'application':str(app),'scenarios':results}
    save(output/'summary.json',summary)
    print(f'Benchmark report: {output / "summary.json"}')
except Exception as error:
    save(output/'summary.json',{'status':'failed','passed':False,'error':str(error),'completedScenarios':results})
    raise
PY
