import AppKit
import QuartzCore
import SceneKit
import IOSurface
import CoreVideo
import WidgetSandbox
import WidgetSandboxNova
import WidgetEngineXPC
import WidgetEngineServer
import WidgetRenderXPC
import TwidgetRenderer
import ModelPreviewCore
import ModelPreviewImport

extension LiteHTMLWidgetRenderer: @retroactive Renderer {
    public func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
    public func snapshot(completion: @escaping (NSImage?) -> Void) { completion(snapshot()) }
}

if CommandLine.arguments.contains("--watchdog-stall") {
    let thread = JSThread(name: "widget.lab.delayed-native-stall")
    thread.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
    let timer = thread.after(0.05) { DispatchSemaphore(value: 0).wait() }
    withExtendedLifetime(timer) { DispatchSemaphore(value: 0).wait() }
    exit(EXIT_SUCCESS)
}

if CommandLine.arguments.contains("--watchdog-layout-stall") || CommandLine.arguments.contains("--watchdog-raster-stall") {
    _ = NSApplication.shared
    let raster = CommandLine.arguments.contains("--watchdog-raster-stall")
    let renderer = LiteHTMLWidgetRenderer(theme: "light", width: 320)
    renderer.load()
    renderer.operationWatchdog = {
        let finish = WidgetNativeWatchdog.shared.begin()
        if !raster || !Thread.isMainThread { DispatchSemaphore(value: 0).wait() }
        return finish
    }
    if raster {
        renderer.preparesOffscreen = true
        renderer.send("{\"type\":\"ops\",\"ops\":[{\"op\":\"el\",\"id\":1,\"tag\":\"body\",\"adopt\":\"body\",\"attrs\":[]},{\"op\":\"el\",\"id\":2,\"tag\":\"p\",\"attrs\":[[\"style\",\"height:100px;background:red\"]]},{\"op\":\"ins\",\"id\":2,\"parent\":1}]}")
    } else {
        renderer.setTheme("dark")
    }
    withExtendedLifetime(renderer) { CFRunLoopRun() }
    exit(EXIT_SUCCESS)
}

final class Box<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ value: Value) { lock.lock(); self.value = value; lock.unlock() }
}

final class Probe: SandboxEngineDelegate {
    let loaded = Box(false)
    let death = Box<String?>(nil)
    var logs = 0
    func engine(_ engine: SandboxEngine, ops json: String) {}
    func engine(_ engine: SandboxEngine, query json: String) -> (json: String, binary: Data?) { ("{}", nil) }
    func engine(_ engine: SandboxEngine, listen json: String) {}
    func engine(_ engine: SandboxEngine, preventDefault json: String) {}
    func engineRequestsFrame(_ engine: SandboxEngine) {}
    func engine(_ engine: SandboxEngine, log level: String, text: String) { logs += 1 }
    func engine(_ engine: SandboxEngine, diag kind: String, detail: String) {}
    func engine(_ engine: SandboxEngine, bridge method: String, argsJson: String) {}
    func engineLoaded(_ engine: SandboxEngine) { loaded.set(true) }
    func engine(_ engine: SandboxEngine, stats: SandboxStats) {}
    func engine(_ engine: SandboxEngine, died reason: String) { death.set(reason) }
}

var failures: [String] = []
var measurements: [String: Any] = [:]
func check(_ condition: Bool, _ detail: String) { if !condition { failures.append(detail) } }
func pump(_ timeout: TimeInterval = 10, until ready: () -> Bool) {
    let deadline = CACurrentMediaTime() + timeout
    while !ready(), CACurrentMediaTime() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.0005))
    }
}
func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
func residentBytes() -> UInt64 {
    var info = mach_task_basic_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
}

let engineOnly = CommandLine.arguments.contains("--engine-only")
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory(), isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
QuickJSBackend.useNovaEverywhere()
let widgetName = "org.telegram.WidgetCapsLab.WidgetService"
let modelName = "org.telegram.WidgetCapsLab.ModelPreviewService"
let anonymousService = WidgetEngineService(resources: .shared)
anonymousService.requiresSandbox = false
let listener = NSXPCListener.anonymous()
listener.delegate = anonymousService
listener.resume()
let endpoint = listener.endpoint
func remoteEngine() -> SandboxEngine {
    let channel = engineOnly ? WidgetEngineXPCChannel(endpoint: endpoint, features: []) : WidgetEngineXPCChannel(serviceName: widgetName, features: [])
    return SandboxEngine(remote: channel, features: [])
}
let html = "<p id='p'>before</p><script>document.getElementById('p').textContent = 'normal:' + (6 * 7);</script>"
var directTimes: [Double] = []
var remoteTimes: [Double] = []
for iteration in 0 ..< 24 {
    for remote in iteration.isMultiple(of: 2) ? [false, true] : [true, false] {
        let probe = Probe()
        let engine = remote ? remoteEngine() : SandboxEngine(backend: .nova)
        engine.delegate = probe
        let start = CACurrentMediaTime()
        engine.start(html: html, config: SandboxConfig(innerWidth: 300, innerHeight: 100, devicePixelRatio: 2, theme: "light"))
        pump { probe.loaded.get() || probe.death.get() != nil }
        let elapsed = CACurrentMediaTime() - start
        check(probe.loaded.get(), "normal engine failed: \(probe.death.get() ?? "deadline")")
        if iteration >= 4 { if remote { remoteTimes.append(elapsed) } else { directTimes.append(elapsed) } }
        engine.terminate()
        _ = engine.queue.sync { true }
    }
}
let directMedian = median(directTimes)
let remoteMedian = median(remoteTimes)
measurements["engine"] = ["samplesPerPath": directTimes.count, "inProcessMedianMs": directMedian * 1000, "xpcMedianMs": remoteMedian * 1000]
check(remoteMedian <= directMedian * 1.25 + 0.005, "engine median exceeds in-process * 1.25 + 5 ms")

if !engineOnly {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0.01
    window.orderFrontRegardless()
    RemoteWidgetRenderer.serviceName = widgetName
    var rendering: [String: Double] = [:]
    var renderSamples: [String: Int] = [:]
    var renderDetails: [String: [[String: Any]]] = [:]
    for remote in [false, true] {
        if remote { _ = WidgetEngineXPC.install(serviceName: widgetName) }
        var times: [Double] = []
        for iteration in 0 ..< 8 {
            do {
                var renderer: RemoteWidgetRenderer?
                let start = CACurrentMediaTime()
                var options = WidgetHost.Options()
                options.asyncValidation = true
                let host = try WidgetHost(html: html, width: 320, options: options, rendererFactory: { _, theme, width in
                    if remote {
                        let made = RemoteWidgetRenderer(theme: theme, width: width)!
                        renderer = made
                        return made
                    }
                    return LiteHTMLWidgetRenderer(theme: theme, width: width)
                })
                host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
                window.contentView?.addSubview(host.view)
                pump { host.diagnostics.dead != nil || (host.diagnostics.loaded && host.diagnostics.rendered && (!remote || (renderer?.framesShown ?? 0) > 0)) }
                let valid = host.diagnostics.loaded && host.diagnostics.rendered && host.diagnostics.dead == nil && (!remote || (renderer?.framesShown ?? 0) > 0)
                let detail = "path=\(remote ? "xpc" : "in-process") iteration=\(iteration) loaded=\(host.diagnostics.loaded) rendered=\(host.diagnostics.rendered) engine=\(host.diagnostics.dead ?? "none") renderer=\(renderer?.deathReason ?? "none") frames=\(renderer?.framesShown ?? 0) diagnostics=\(host.diagnostics.diags)"
                check(valid, "normal rendered widget failed: " + detail)
                if remote { check((renderer?.framesShown ?? 0) > 0, "no IOSurface frame: " + detail) }
                let elapsed = CACurrentMediaTime() - start
                if valid, iteration >= 2 { times.append(elapsed) }
                renderDetails[remote ? "xpc" : "inProcess", default: []].append([
                    "iteration": iteration,
                    "valid": valid,
                    "elapsedMs": elapsed * 1000,
                    "rendererReadyMs": host.diagnostics.rendererReadyMs ?? -1,
                    "loadedMs": host.diagnostics.loadedMs ?? -1,
                    "renderedMs": host.diagnostics.renderedMs ?? -1,
                    "firstContentMs": host.diagnostics.firstContentMs ?? -1,
                    "framesShown": renderer?.framesShown ?? 0,
                ])
                host.view.removeFromSuperview()
                host.destroy()
            } catch { failures.append("render: \(error)") }
        }
        renderSamples[remote ? "xpc" : "inProcess"] = times.count
        check(times.count == 6, "render path has fewer than six successful timed samples")
        if !times.isEmpty { rendering[remote ? "xpcMedianMs" : "inProcessMedianMs"] = median(times) * 1000 }
    }
    if let baseline = rendering["inProcessMedianMs"], let remote = rendering["xpcMedianMs"] {
        check(remote <= baseline * 1.25 + 5, "render median exceeds in-process * 1.25 + 5 ms")
    }
    check(rendering.count == 2, "render timings require successful frames on both paths")
    measurements["render"] = rendering
    measurements["renderSamples"] = renderSamples
    measurements["renderDetails"] = renderDetails
    window.orderOut(nil)
    window.close()

    do {
        let surface = IOSurface(properties: [.width: 1024, .height: 256, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])
        check(surface != nil, "IOSurface creation failed")
        if let surface {
            check(WidgetSurfaceAllocation.acceptable(surface), "normal IOSurface rejected")
            var leases: [WidgetSurfaceAllocation] = []
            while let lease = WidgetSurfaceAllocation(surface) { leases.append(lease) }
            check(leases.count <= WidgetSurfaceLayout.maximumRetainedBytes / surface.allocationSize, "aggregate surface budget exceeded")
            measurements["surfaceLeasesAtLimit"] = leases.count
            leases.removeAll()
        }
        check(!WidgetSurfaceLayout.acceptable(width: 16, height: 16, stride: 65536, allocation: 1 << 20), "oversized stride accepted")
        check(!WidgetSurfaceLayout.acceptable(width: Int.max, height: Int.max, stride: Int.max, allocation: Int.max), "overflowing geometry accepted")
    }

    do {
        let usd = output.appendingPathComponent("normal.usda")
        try Data("#usda 1.0\ndef Mesh \"Triangle\" {\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0,1,2]\n point3f[] points = [(0,0,0),(1,0,0),(0,1,0)]\n}\n".utf8).write(to: usd)
        let obj = output.appendingPathComponent("normal.obj")
        try Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8).write(to: obj)
        let usdz = output.appendingPathComponent("normal.usdz")
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)))
        check(scene.write(to: usdz, options: nil, delegate: nil, progressHandler: nil), "USDZ fixture export failed")
        let remote = ModelPreviewRemote(serviceName: modelName)
        var formats: [String: Any] = [:]
        for url in [usd, obj, usdz] {
            var baseline: [Double] = []
            var isolated: [Double] = []
            for iteration in 0 ..< 8 {
                let start = CACurrentMediaTime()
                let payload = try ModelPreviewImporter.importPayload(url: url, limits: .standard)
                let duration = CACurrentMediaTime() - start
                let reply = Box<Result<Int, ModelPreviewRemoteError>?>(nil)
                let remoteStart = CACurrentMediaTime()
                remote.importModel(path: url.path, fileExtension: url.pathExtension, consume: { result, release in
                    defer { release() }
                    switch result {
                    case let .success(data):
                        do { reply.set(.success(try ModelPreviewPayload.decode(data, limits: .standard).meshes.count)) }
                        catch { reply.set(.failure(.invalidPayload)) }
                    case let .failure(error): reply.set(.failure(error))
                    }
                })
                pump(32) { reply.get() != nil }
                let remoteDuration = CACurrentMediaTime() - remoteStart
                if case let .success(meshes)? = reply.get() { check(meshes == payload.meshes.count, "preview geometry changed") }
                else { failures.append("\(url.pathExtension) preview failed: \(String(describing: reply.get()))") }
                if iteration >= 2 { baseline.append(duration); isolated.append(remoteDuration) }
            }
            let base = median(baseline)
            let isolatedMedian = median(isolated)
            check(isolatedMedian <= base * 1.25 + 0.010, "\(url.pathExtension) preview median exceeds in-process * 1.25 + 10 ms")
            formats[url.pathExtension] = ["samplesPerPath": baseline.count, "inProcessMedianMs": base * 1000, "xpcMedianMs": isolatedMedian * 1000]
        }
        var consumerFormats: [String: Any] = [:]
        for url in [usd, obj, usdz] {
            var baseline: [Double] = []
            var isolated: [Double] = []
            for iteration in 0 ..< 8 {
                let start = CACurrentMediaTime()
                let direct = try ModelPreviewModel(payload: ModelPreviewImporter.importPayload(url: url, limits: .standard))
                let duration = CACurrentMediaTime() - start
                let store = ModelPreviewStore(remote: remote)
                let source = ModelPreviewSource(path: url.path, fileName: url.lastPathComponent, mimeType: nil)
                var finished = false
                let remoteStart = CACurrentMediaTime()
                store.loadModel(source) { model in
                    check(model?.statistics.triangleCount == direct.statistics.triangleCount, "preview consumer geometry changed")
                    finished = true
                }
                pump(32) { finished }
                let remoteDuration = CACurrentMediaTime() - remoteStart
                check(finished, "preview consumer deadline expired")
                if iteration >= 2 { baseline.append(duration); isolated.append(remoteDuration) }
            }
            let base = median(baseline)
            let isolatedMedian = median(isolated)
            check(isolatedMedian <= base * 1.25 + 0.010, "\(url.pathExtension) preview consumer median exceeds in-process * 1.25 + 10 ms")
            consumerFormats[url.pathExtension] = ["samplesPerPath": baseline.count, "inProcessMedianMs": base * 1000, "xpcMedianMs": isolatedMedian * 1000]
        }
        measurements["previewConsumers"] = consumerFormats
        let pressureRemote = ModelPreviewRemote(serviceName: modelName)
        let retained = Box<[() -> Void]>([])
        let retainedFailed = Box(false)
        for _ in 0 ..< 8 {
            pressureRemote.importModel(path: usd.path, fileExtension: "usda", consume: { result, release in
                if case .failure = result { retainedFailed.set(true) }
                retained.set(retained.get() + [release])
            })
        }
        pump(32) { retained.get().count == 8 }
        check(retained.get().count == 8, "preview admission setup did not retain eight tickets")
        check(!retainedFailed.get(), "preview admission setup failed")
        let store = ModelPreviewStore(remote: pressureRemote)
        var previewSources: [ModelPreviewSource] = []
        for index in 0 ..< 9 {
            let url = output.appendingPathComponent("concurrent-\(index).usda")
            try Data(contentsOf: usd).write(to: url)
            previewSources.append(ModelPreviewSource(path: url.path, fileName: url.lastPathComponent, mimeType: nil))
        }
        var previewStates = Array(repeating: "loading", count: 9)
        var previewCalls = Array(repeating: 0, count: 9)
        var previewTasks: [ModelPreviewTask] = []
        let size = NSSize(width: 32, height: 32)
        for (index, source) in previewSources.enumerated() {
            store.storeSnapshot(NSImage(size: size), for: source, size: size, isDark: false)
            previewTasks.append(store.renderPreview(source, size: size, scale: 1, isDark: false) { model, _, _ in
                previewStates[index] = model == nil ? "failed" : "ready"
                previewCalls[index] += 1
            })
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        check(previewCalls.allSatisfy { $0 == 0 }, "busy preview consumers failed before capacity returned")
        let previewResume = CACurrentMediaTime()
        retained.get().forEach { $0() }
        retained.set([])
        pump(32) { previewCalls.allSatisfy { $0 == 1 } }
        measurements["concurrentPreviews"] = ["count": previewSources.count, "states": previewStates, "calls": previewCalls, "recoveryMs": (CACurrentMediaTime() - previewResume) * 1000]
        check(previewStates.allSatisfy { $0 == "ready" } && previewCalls.allSatisfy { $0 == 1 }, "concurrent preview consumers did not recover exactly once")
        previewTasks.forEach { $0.cancel() }
        measurements["previews"] = formats
    } catch { failures.append("preview baseline: \(error)") }
}

measureRendererDiagnosticFlood()

final class CallbackRenderer: Renderer {
    let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
    var onMessage: ((String) -> Void)?
    var onDiag: ((String, String) -> Void)?
    func load() { onMessage?("{\"type\":\"ready\"}") }
    var acknowledgements = 0
    func send(_ json: String) {
        if json.contains("\"qid\":-1") { acknowledgements += 1 }
    }
    func setTheme(_ theme: String) {}
    func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
    func destroy() {}
}

let hostFloodChannel = FloodChannel()
SandboxEngine.remoteChannelFactory = { _, _ in hostFloodChannel }
let hostFlood = try WidgetHost(html: "<p>callback flood</p>", rendererFactory: { _, _, _ in CallbackRenderer() })
let hostFloodEngine = Mirror(reflecting: hostFlood).children.first { $0.label == "engine" }!.value as! SandboxEngine
_ = hostFloodEngine.queue.sync { true }
let hostBefore = residentBytes()
let hostFloodStart = CACurrentMediaTime()
let hostPayload = String(repeating: "x", count: 3900)
let hostWhitespace = String(repeating: " ", count: 3900)
for index in 0 ..< 12000 {
    let json = hostWhitespace + "[]" + String(repeating: " ", count: index % 100)
    switch index % 4 {
    case 0: hostFloodChannel.sink?.remoteLog(level: "log", text: hostPayload + String(index))
    case 1: hostFloodChannel.sink?.remoteListen(json)
    case 2: hostFloodChannel.sink?.remoteAnim(json)
    default: hostFloodChannel.sink?.remotePreventDefault(json)
    }
    if index % 100 == 99 {
        _ = hostFloodEngine.queue.sync { true }
        Thread.sleep(forTimeInterval: 0.025)
    }
}
_ = hostFloodEngine.queue.sync { true }
let hostAfter = residentBytes()
let hostGrowth = hostAfter > hostBefore ? hostAfter - hostBefore : 0
measurements["hostCallbackFlood"] = ["callbacks": 12000, "maximumOfferedRate": 4000, "seconds": CACurrentMediaTime() - hostFloodStart, "residentGrowthBytes": hostGrowth, "closed": hostFloodChannel.closed]
check(hostBefore > 0 && hostAfter > 0 && hostGrowth <= 32 << 20, "stalled host callback flood grew RSS by more than 32 MiB")
check(hostFloodChannel.closed, "stalled host callback flood was not terminated")
pump { hostFlood.diagnostics.dead != nil }
hostFlood.destroy()
SandboxEngine.remoteChannelFactory = nil

let drainingChannel = FloodChannel()
SandboxEngine.remoteChannelFactory = { _, _ in drainingChannel }
let drainingHost = try WidgetHost(html: "<p>draining log flood</p>", rendererFactory: { _, _, _ in CallbackRenderer() })
let drainingEngine = Mirror(reflecting: drainingHost).children.first { $0.label == "engine" }!.value as! SandboxEngine
_ = drainingEngine.queue.sync { true }
RunLoop.main.run(until: Date().addingTimeInterval(1.05))
let drainingBefore = residentBytes()
var drainingPeak = drainingBefore
let drainingStart = CACurrentMediaTime()
for index in 0 ..< 48 {
    autoreleasepool {
        let cluster = "\(index)" + String(repeating: "\u{301}", count: 1 << 20)
        drainingChannel.sink?.remoteLog(level: "log", text: cluster)
        drainingChannel.sink?.remoteDiag(kind: cluster, detail: cluster)
        _ = drainingEngine.queue.sync { true }
        pump(1) { drainingHost.diagnostics.logs.count == index + 1 || drainingChannel.closed }
        drainingPeak = max(drainingPeak, residentBytes())
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
}
let drainingState = drainingHost.diagnostics
let drainingLogBytes = drainingState.logs.reduce(0) { $0 + $1.level.utf8.count + $1.text.utf8.count }
let drainingDiagnosticBytes = drainingState.diags.reduce(0) { $0 + $1.key.utf8.count + $1.value.details.reduce(0) { $0 + $1.utf8.count } }
let drainingGrowth = drainingPeak > drainingBefore ? drainingPeak - drainingBefore : 0
measurements["drainingHostFlood"] = ["callbacks": 96, "seconds": CACurrentMediaTime() - drainingStart, "peakResidentGrowthBytes": drainingGrowth, "retainedLogBytes": drainingLogBytes, "retainedDiagnosticBytes": drainingDiagnosticBytes, "closed": drainingChannel.closed]
check(!drainingChannel.closed && drainingState.logs.count == 48 && drainingState.diags.count == 48, "draining host flood did not exercise delivered logs and diagnostics")
check(drainingBefore > 0 && drainingPeak > 0 && drainingGrowth <= 32 << 20, "draining host flood grew peak RSS by more than 32 MiB")
check(drainingLogBytes <= WidgetDiagnostics.maxLogBytes && drainingDiagnosticBytes <= WidgetDiagnostics.maxDiagnosticBytes, "draining host exceeded retained diagnostic byte budgets")
check(drainingState.logs.allSatisfy { $0.text.utf8.count <= 4000 } && drainingState.diags.allSatisfy { $0.key.utf8.count <= 64 && $0.value.details.allSatisfy { $0.utf8.count <= 4000 } }, "draining host retained oversized grapheme clusters")
drainingHost.destroy()
SandboxEngine.remoteChannelFactory = nil

let loadedChannel = FloodChannel()
SandboxEngine.remoteChannelFactory = { _, _ in loadedChannel }
let loadedRenderer = CallbackRenderer()
let loadedHost = try WidgetHost(html: "<p>draining loaded flood</p>", rendererFactory: { _, _, _ in loadedRenderer })
let loadedEngine = Mirror(reflecting: loadedHost).children.first { $0.label == "engine" }!.value as! SandboxEngine
_ = loadedEngine.queue.sync { true }
RunLoop.main.run(until: Date().addingTimeInterval(0.02))
let loadedBefore = residentBytes()
var loadedPeak = loadedBefore
let loadedStart = CACurrentMediaTime()
for _ in 0 ..< 256 {
    for _ in 0 ..< 64 { loadedChannel.sink?.remoteLoaded() }
    _ = loadedEngine.queue.sync { true }
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    loadedPeak = max(loadedPeak, residentBytes())
}
let loadedOutstanding = Mirror(reflecting: loadedHost).children.first { $0.label == "renderAcksInFlight" }!.value as! [Int]
let loadedGrowth = loadedPeak > loadedBefore ? loadedPeak - loadedBefore : 0
measurements["drainingLoadedFlood"] = ["callbacks": 16384, "seconds": CACurrentMediaTime() - loadedStart, "peakResidentGrowthBytes": loadedGrowth, "acknowledgements": loadedRenderer.acknowledgements, "outstanding": loadedOutstanding.count, "closed": loadedChannel.closed]
check(!loadedChannel.closed && loadedHost.diagnostics.loaded, "loaded callback flood did not drain through the host")
check(loadedRenderer.acknowledgements == 1 && loadedOutstanding.count == 1, "loaded callbacks retained multiple unanswered acknowledgements")
check(loadedBefore > 0 && loadedGrowth <= 32 << 20, "loaded callback flood grew peak RSS by more than 32 MiB")
loadedHost.destroy()
SandboxEngine.remoteChannelFactory = nil

do {
    _ = NSApplication.shared
    let service = OutboundFloodService()
    let rendererListener = NSXPCListener.anonymous()
    rendererListener.delegate = service
    rendererListener.resume()
    defer { rendererListener.invalidate() }
    let savedEndpoint = RemoteWidgetRenderer.endpoint
    RemoteWidgetRenderer.endpoint = rendererListener.endpoint
    defer { RemoteWidgetRenderer.endpoint = savedEndpoint }
    let channel = FloodChannel()
    SandboxEngine.remoteChannelFactory = { _, _ in channel }
    defer { SandboxEngine.remoteChannelFactory = nil }
    let renderer = RemoteWidgetRenderer(theme: "light", width: 320)!
    var options = WidgetHost.Options()
    options.asyncValidation = true
    let host = try WidgetHost(html: "<p>stalled outbound flood</p>", options: options, rendererFactory: { _, _, _ in renderer })
    defer { host.destroy() }
    let engine = Mirror(reflecting: host).children.first { $0.label == "engine" }!.value as! SandboxEngine
    let outbound = Mirror(reflecting: renderer).children.first { $0.label == "outbound" }!.value as! DispatchQueue
    renderer.onMessage?("{\"type\":\"ready\"}")
    channel.sink?.remoteOps(#"[{"op":"el","id":2,"tag":"html","attrs":{},"adopt":"html"},{"op":"el","id":3,"tag":"body","attrs":{},"adopt":"body"},{"op":"text","id":4,"data":"ready"},{"op":"ins","parent":3,"id":4,"before":null}]"#, canvas: [:])
    channel.sink?.remoteLog(level: "log", text: "ready")
    _ = engine.queue.sync { true }
    pump { host.diagnostics.logs.count == 1 }
    renderer.send("outbound-marker")
    pump { service.hasMarker }
    check(service.hasMarker && host.diagnostics.dead == nil, "outbound flood setup failed")
    outbound.suspend()
    let before = residentBytes()
    var peak = before
    let sentBefore = service.messages
    let start = CACurrentMediaTime()
    let payload = String(repeating: "x", count: 8192)
    for batch in 0 ..< 750 {
        autoreleasepool {
            for index in 0 ..< 16 {
                channel.sink?.remoteOps("[{\"op\":\"data\",\"id\":4,\"data\":\"\(payload)\(batch * 16 + index)\"}]", canvas: [:])
            }
            channel.sink?.remoteLog(level: "log", text: "batch \(batch)")
            _ = engine.queue.sync { true }
            if !channel.closed { pump { host.diagnostics.logs.count == batch + 2 } }
            peak = max(peak, residentBytes())
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    let queuedOps = (Mirror(reflecting: host).children.first { $0.label == "opsSent" }!.value as! Int) - 1
    let growth = peak > before ? peak - before : 0
    measurements["stalledOutboundFlood"] = ["callbacks": 12750, "operationBatches": 12000, "maximumOfferedRate": 3400, "seconds": CACurrentMediaTime() - start, "peakResidentGrowthBytes": growth, "queuedOps": queuedOps, "closed": channel.closed]
    check(service.messages == sentBefore, "outbound flood did not stall the actual send queue")
    check(channel.closed && host.diagnostics.dead?.contains("callback budget") == true, "stalled outbound flood was not stopped by callback admission")
    check(queuedOps > 0 && queuedOps <= 1024, "stalled outbound queue exceeded callback count admission")
    check(before > 0 && growth <= 32 << 20, "stalled outbound flood grew peak RSS by more than 32 MiB")
    outbound.resume()
    outbound.sync {}
    pump { service.messages >= sentBefore + queuedOps }
    check(service.messages >= sentBefore + queuedOps, "admitted outbound messages failed to drain")
}

let floodChannel = FloodChannel()
let floodEngine = SandboxEngine(remote: floodChannel, features: [])
let floodProbe = Probe()
floodEngine.delegate = floodProbe
_ = floodEngine.queue.sync { true }
let entered = DispatchSemaphore(value: 0)
let unblock = DispatchSemaphore(value: 0)
floodEngine.queue.async { entered.signal(); unblock.wait() }
entered.wait()
let before = residentBytes()
let text = String(repeating: "x", count: 4096)
for index in 0 ..< 100000 { floodChannel.sink?.remoteLog(level: "log", text: text + String(index)) }
let after = residentBytes()
unblock.signal()
_ = floodEngine.queue.sync { true }
let growth = after > before ? after - before : 0
measurements["callbackFlood"] = ["callbacks": 100000, "residentGrowthBytes": growth, "delivered": floodProbe.logs]
check(before > 0 && after > 0 && growth <= 32 << 20, "callback flood grew RSS by more than 32 MiB")
check(floodProbe.logs <= 1024 && floodProbe.death.get() != nil, "callback flood was not terminated")

if !engineOnly {
    var nativeWatchdogs: [String: Double] = [:]
    for path in ["timer", "layout", "raster"] {
        let child = Process()
        child.launchPath = CommandLine.arguments[0]
        child.arguments = [path == "timer" ? "--watchdog-stall" : "--watchdog-\(path)-stall"]
        child.environment = ProcessInfo.processInfo.environment.merging(["TW_CANVAS_GPU": "0"]) { _, new in new }
        let start = CACurrentMediaTime()
        child.launch()
        child.waitUntilExit()
        let duration = CACurrentMediaTime() - start
        nativeWatchdogs[path] = duration
        check(child.terminationReason == .exit && child.terminationStatus == EXIT_FAILURE && duration >= 7.5 && duration < 10, "native \(path) watchdog did not terminate the stalled process at its eight-second deadline")
    }
    measurements["nativeWatchdogSeconds"] = nativeWatchdogs["timer"]
    measurements["nativeWatchdogs"] = nativeWatchdogs
}
listener.invalidate()
measurements["mode"] = engineOnly ? "unsigned-engine-only" : "signed-full"
measurements["failures"] = failures
measurements["passed"] = failures.isEmpty
let data = try JSONSerialization.data(withJSONObject: measurements, options: [.prettyPrinted, .sortedKeys])
try data.write(to: output.appendingPathComponent("results.json"))
print(String(decoding: data, as: UTF8.self))
exit(failures.isEmpty ? EXIT_SUCCESS : EXIT_FAILURE)
