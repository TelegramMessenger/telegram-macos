import AppKit
import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetEngineServer
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import WidgetServiceServer

final class HostParseReachabilityTests: XCTestCase {
    private final class Hits {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]

        func record(_ site: String, _ role: WidgetParseProbe.Role) {
            lock.lock()
            counts["\(role.rawValue) \(site)", default: 0] += 1
            lock.unlock()
        }

        var snapshot: [String: Int] {
            lock.lock()
            defer { lock.unlock() }
            return counts
        }

        var host: [String: Int] {
            snapshot.filter { $0.key.hasPrefix("host ") }
        }
    }

    private final class ParsedProbe: Renderer, ParsedMessageRenderer {
        let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var onMessage: ((String) -> Void)?
        var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
        var onDiag: ((String, String) -> Void)?
        var log = ""
        func load() { onParsedMessage?(["type": "ready"], [:]) }
        func send(_ json: String) {
            log += json
            guard let range = json.range(of: "\"qid\":") else { return }
            let digits = json[range.upperBound...].prefix { $0.isNumber }
            guard json.contains("\"type\":\"query\""), let id = Int(digits) else { return }
            let result: [String: Any] = ["x": 0, "y": 0, "width": 100, "height": 20, "offsetHeight": 20]
            onParsedMessage?(["type": "result", "qid": id, "result": result], ["result": "{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}"])
        }
        func setTheme(_ theme: String) {}
        func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func destroy() {}
    }

    private var listener: NSXPCListener!
    private var service: WidgetService!
    private let hits = Hits()

    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
    }

    override func setUp() {
        let engines = WidgetEngineService(resources: .shared)
        engines.requiresSandbox = false
        engines.requiredBackend = .nova
        let renders = WidgetRenderService()
        renders.requiresSandbox = false
        service = WidgetService(engines: engines, renders: renders)
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        SandboxEngine.remoteChannelFactory = { WidgetEngineXPCChannel(endpoint: endpoint, features: $0, backend: $1) }
        WidgetValidators.factory = { theme, _, shared, onDiag in RemoteWidgetValidator(endpoint: endpoint, theme: theme, shared: shared, onDiag: onDiag) }
        RemoteWidgetRenderer.endpoint = endpoint
        let hits = self.hits
        WidgetParseProbe.observe { site, role in hits.record(site, role) }
    }

    override func tearDown() {
        WidgetParseProbe.observe(nil)
        SandboxEngine.remoteChannelFactory = nil
        WidgetValidators.factory = nil
        RemoteWidgetRenderer.endpoint = nil
        service.invalidateAll()
        listener.invalidate()
    }

    private func pump(_ seconds: TimeInterval = 15, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private static let scenario = """
    <div id='d' style='height:40px'>a</div><button id='b'>b</button><canvas id='c' width='20' height='20'></canvas><p id='out'></p>
    <script>
    var d=document.getElementById('d');
    d.textContent='h:'+d.offsetHeight;
    var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);c.fillText('t',1,1);
    var dark=window.matchMedia('(prefers-color-scheme: dark)').matches;
    var n=new Intl.NumberFormat('de-DE',{style:'currency',currency:'EUR'}).format(1234.5);
    var t=new Intl.DateTimeFormat('en-US',{year:'numeric',month:'long'}).format(new Date(0));
    document.getElementById('b').addEventListener('click',function(e){e.preventDefault();});
    document.getElementById('b').addEventListener('pointerdown',function(){});
    if(d.animate){d.animate([{opacity:0},{opacity:1}],{duration:200});}
    try{new ResizeObserver(function(){}).observe(d);}catch(e){}
    localStorage.setItem('k','v');sessionStorage.setItem('s','w');
    TelegramWidget.HapticFeedback.impactOccurred('light');
    TelegramWidget.setResizeAnchor('bottom');
    try{TelegramWidget.request('ping').then(function(){},function(){});}catch(e){}
    try{TelegramWidget.wallet.signData({type:'text',text:'x'},'d').then(function(){},function(){});}catch(e){}
    setTimeout(function(){document.getElementById('out').textContent='done:'+dark+':'+n+':'+t;console.log('done');},50);
    </script>
    """

    private func options() -> WidgetHost.Options {
        var options = WidgetHost.Options()
        options.features = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
        options.asyncValidation = true
        options.context.canQuery = true
        options.context.wallet = true
        options.context.backgroundQuery = true
        return options
    }

    private func drive(_ host: WidgetHost) {
        host.onRequest = { _, done in done(.success(WidgetRequestAnswer(result: "{\"ok\":true}"))) }
        host.setData(WidgetData(chatData: "chat", publicData: "public"))
        host.setContentSafeArea(WidgetContentSafeArea(top: 1, right: 2, bottom: 3, left: 4, cornerLeft: 5, cornerRight: 6))
    }

    private func report(_ name: String) -> [String: Int] {
        let all = hits.snapshot
        for key in all.keys.sorted() { print("PARSE-PROBE \(name) \(key) \(all[key] ?? 0)") }
        return hits.host
    }

    func testProductionRendererPathParsesNoJSONInTheHost() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        defer { window.close() }
        var renderer: RemoteWidgetRenderer?
        let host = try WidgetHost(html: Self.scenario, theme: WidgetTheme(), width: 320, options: options(), rendererFactory: { _, theme, width in
            let made = RemoteWidgetRenderer(theme: theme, width: width)!
            renderer = made
            return made
        })
        defer { host.destroy() }
        drive(host)
        host.view.frame = NSRect(x: 0, y: 0, width: 320, height: 300)
        window.contentView?.addSubview(host.view)
        pump { host.diagnostics.dead != nil || host.diagnostics.logs.contains { $0.1 == "done" } }
        pump(1) { false }
        XCTAssertNil(host.diagnostics.dead, "\(host.diagnostics.diags)")
        XCTAssertTrue(host.diagnostics.logs.contains { $0.1 == "done" }, "\(host.diagnostics.logs)")
        XCTAssertNotNil(renderer)
        let hostHits = report("remote-renderer")
        XCTAssertFalse(hits.snapshot.isEmpty, "the service side was observed")
        XCTAssertEqual(hostHits, [:])
    }

    func testParsedMessageRendererPathParsesNoJSONInTheHost() throws {
        let probe = ParsedProbe()
        let host = try WidgetHost(html: Self.scenario, options: options(), rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        drive(host)
        pump { host.diagnostics.dead != nil || host.diagnostics.logs.contains { $0.1 == "done" } }
        pump(1) { false }
        XCTAssertNil(host.diagnostics.dead, "\(host.diagnostics.diags)")
        XCTAssertTrue(probe.log.contains("done:"), probe.log)
        XCTAssertEqual(report("parsed-probe"), [:])
    }

    func testStringMessageRendererIsTheOnlyHostParse() throws {
        final class StringProbe: Renderer {
            let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
            var onMessage: ((String) -> Void)?
            var onDiag: ((String, String) -> Void)?
            func load() {
                onMessage?("{\"type\":\"ready\"}")
                onMessage?("{\"type\":\"size\",\"height\":60,\"painted\":true}")
            }
            func send(_ json: String) {}
            func setTheme(_ theme: String) {}
            func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
            func destroy() {}
        }
        let probe = StringProbe()
        let host = try WidgetHost(html: "<p>x</p>", options: options(), rendererFactory: { _, _, _ in probe })
        defer { host.destroy() }
        pump { host.diagnostics.dead != nil || host.diagnostics.loaded }
        pump(0.5) { false }
        let hostHits = report("string-probe")
        XCTAssertEqual(Set(hostHits.keys), ["host WidgetHost.onRenderer", "host SandboxEngine.parse"])
    }

    func testManyConcurrentWidgetsKeepTheMainThreadResponsiveAndParseNothingInTheHost() throws {
        let count = 24
        var hosts: [WidgetHost] = []
        var probes: [ParsedProbe] = []
        var longestGap: TimeInterval = 0
        var last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.002, repeats: true) { _ in
            let now = CACurrentMediaTime()
            longestGap = max(longestGap, now - last)
            last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        let started = CACurrentMediaTime()
        for _ in 0 ..< count {
            let probe = ParsedProbe()
            probes.append(probe)
            let host = try WidgetHost(html: Self.scenario, options: options(), rendererFactory: { _, _, _ in probe })
            drive(host)
            hosts.append(host)
        }
        defer { hosts.forEach { $0.destroy() } }
        last = CACurrentMediaTime()
        longestGap = 0
        pump(60) { hosts.allSatisfy { $0.diagnostics.dead != nil || $0.diagnostics.logs.contains { $0.1 == "done" } } }
        let elapsed = CACurrentMediaTime() - started
        let done = hosts.filter { $0.diagnostics.logs.contains { $0.1 == "done" } }.count
        print("CONCURRENCY widgets=\(count) done=\(done) elapsed=\(String(format: "%.3f", elapsed))s longestMainGap=\(String(format: "%.1f", longestGap * 1000))ms")
        XCTAssertEqual(done, count, "\(hosts.compactMap { $0.diagnostics.dead })")
        XCTAssertLessThan(longestGap, 0.25)
        XCTAssertEqual(report("concurrent"), [:])
    }
}
