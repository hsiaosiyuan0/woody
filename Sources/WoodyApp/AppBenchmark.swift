import AppKit

extension WorkspaceModel {
    /// Measures the real editor. requestAnimationFrame is a software scheduling proxy, not display latency.
    func startBenchmarkIfRequested() {
        guard let reportPath=Self.argument("--benchmark-report"),let workspacePath=Self.argument("--benchmark-workspace"),
              !benchmarkStarted,startupDone,editor.isReady else { return }
        benchmarkStarted=true
        Task {
            let reportURL=URL(fileURLWithPath:reportPath)
            let started=Date()
            let runID=Self.argument("--benchmark-run-id") ?? UUID().uuidString
            let scenario=Self.argument("--benchmark-scenario") ?? "tabs"
            #if DEBUG
            let configuration="Debug"
            #else
            let configuration="Release"
            #endif
            var report:[String:Any]=[
                "status":"running","runId":runID,"nativePID":Int(ProcessInfo.processInfo.processIdentifier),
                "scenario":scenario,
                "startedAt":ISO8601DateFormatter().string(from:started),"buildConfiguration":configuration,
                "bundlePath":Bundle.main.bundleURL.path,"resourceBundle":Bundle.woodyResources.bundleURL.path,
                "operatingSystem":ProcessInfo.processInfo.operatingSystemVersionString,
                "physicalMemoryBytes":ProcessInfo.processInfo.physicalMemory,
                "activeProcessorCount":ProcessInfo.processInfo.activeProcessorCount,
                "displayRefreshHz":NSScreen.main?.maximumFramesPerSecond as Any? ?? NSNull(),
                "displayScale":NSScreen.main?.backingScaleFactor as Any? ?? NSNull(),
                "measurement":"CodeMirror transaction to requestAnimationFrame software proxy",
                "physicalInputToDisplayMeasured":false,
                "performanceThresholdsApplied":false,
                "dataDirectory":ProcessInfo.processInfo.environment["WOODY_DATA_DIR"] as Any? ?? NSNull()
            ]
            do {
                try FileManager.default.createDirectory(at:reportURL.deletingLastPathComponent(),withIntermediateDirectories:true)
                try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:reportPath+".started.json"),options:.atomic)
                let directory=URL(fileURLWithPath:workspacePath,isDirectory:true)
                if workspace?.standardizedFileURL != directory.standardizedFileURL { await openWorkspace(directory,restoring:true) }
                guard ["empty","tabs"].contains(scenario) else { throw benchmarkError("Unknown benchmark scenario \(scenario)") }
                let files=scenario == "empty" ? [] : (1...10).map{directory.appendingPathComponent(String(format:"buffer-%02d.txt",$0))}
                var fixtures:[[String:Any]]=[]
                for url in files {
                    let values=try url.resourceValues(forKeys:[.fileSizeKey])
                    guard values.fileSize==100*1024 else { throw benchmarkError("Expected ten 100 KiB files; \(url.lastPathComponent) has \(values.fileSize ?? 0) bytes") }
                    openFile(url)
                    try await editor.flush()
                    fixtures.append(["path":url.path,"bytes":values.fileSize ?? 0])
                }
                report["fixtures"]=fixtures
                report["documentCount"]=documents.count
                report["beforeRenderStats"]=try await editor.call("stats") ?? NSNull()
                report["appActiveBeforeSampling"]=NSApp.isActive
                if scenario == "empty" {
                    guard documents.isEmpty else { throw benchmarkError("The empty-workspace baseline has open documents") }
                    try await Task.sleep(nanoseconds:2_000_000_000)
                    report["render"]=NSNull()
                    report["textRestored"]=NSNull()
                } else {
                    guard let document=activeDocument else { throw benchmarkError("No benchmark document opened") }
                    let original=document.text
                    let result=try await editor.call("benchmark",payload:["iterations":120])
                    report["render"]=result ?? NSNull()
                    try await editor.flush()
                    guard let measurements=result as? [String:Any],measurements["iterations"] as? Int == 120,measurements["restored"] as? Bool == true else {throw benchmarkError("The editor did not complete and restore the benchmark edits")}
                    if measurements["measured"] as? Bool == true {
                        guard measurements["sampleCount"] as? Int == 120,let p95=(measurements["inputToRafProxyP95Ms"] as? NSNumber)?.doubleValue,p95.isFinite,p95>=0 else {throw benchmarkError("Invalid rendering-proxy samples")}
                        report["animationFramesMeasured"]=true
                    }else{
                        report["animationFramesMeasured"]=false
                        report["renderTimingLimitation"]=measurements["reason"] ?? "No visible animation frames"
                    }
                    guard document.text==original else { throw benchmarkError("Benchmark edits were not restored") }
                    report["render"]=measurements
                    report["textRestored"]=true
                }
                let after=try await editor.call("stats") as? [String:Any] ?? [:]
                report["afterRenderStats"]=after
                report["pluginProcesses"]=plugins.activeProcessIDs.map(Int.init)
                report["activePluginInstances"]=plugins.activeInstanceCount
                report["appActiveAfterSampling"]=NSApp.isActive
                report["dirtyDocumentCount"]=documents.filter(\.isDirty).count
                report["status"]=(report["animationFramesMeasured"] as? Bool == false) ? "measured-partial":"measured"
                // This is an execution/correctness result. Numeric budgets are assessed separately.
                report["passed"]=true
                report["passedMeaning"]=scenario == "empty" ? "The empty workspace stabilized and editor metadata was measured; no numeric budget is claimed." : "Measurement executed on real CodeMirror and restored the native text; no memory/latency budget is claimed."
                print("WOODY_APP_BENCHMARK_MEASURED \(reportPath)")
            } catch {
                report["status"]="failed";report["passed"]=false;report["error"]=error.localizedDescription
                print("WOODY_APP_BENCHMARK_FAILED \(error.localizedDescription)")
            }
            report["elapsedSeconds"]=Date().timeIntervalSince(started)
            report["finishedAt"]=ISO8601DateFormatter().string(from:Date())
            try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:reportURL,options:.atomic)
            if !ProcessInfo.processInfo.arguments.contains("--keep-open") { NSApp.terminate(nil) }
        }
    }
    private func benchmarkError(_ message:String)->NSError { NSError(domain:"WoodyBenchmark",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
}
