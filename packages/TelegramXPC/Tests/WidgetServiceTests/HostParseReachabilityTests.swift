import XCTest
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
@testable import WidgetEngineXPC
@testable import WidgetRenderXPC
@testable import WidgetServiceServer

final class HostParseReachabilityTests: XCTestCase {
    private final class Hits {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        func record(_ site: String, _ role: WidgetParseProbe.Role) { lock.lock(); counts["\(role.rawValue) \(site)", default: 0] += 1; lock.unlock() }
        var snapshot: [String: Int] { lock.lock(); defer { lock.unlock() }; return counts }
        var host: [String: Int] { snapshot.filter { $0.key.hasPrefix("host ") } }
    }

    private final class ParsedProbe: Renderer, ParsedMessageRenderer {
        let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var onMessage: ((String) -> Void)?, onDiag: ((String, String) -> Void)?, log = ""
        var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
        func load() { onParsedMessage?(["type": "ready"], [:]) }
        func send(_ json: String) {
            log += json
            guard let r = json.range(of: "\"qid\":"), json.contains("\"type\":\"query\""), let id = Int(json[r.upperBound...].prefix { $0.isNumber }) else { return }
            let res: [String: Any] = ["x": 0, "y": 0, "width": 100, "height": 20, "offsetHeight": 20]
            onParsedMessage?(["type": "result", "qid": id, "result": res], ["result": "{\"x\":0,\"y\":0,\"width\":100,\"height\":20,\"offsetHeight\":20}"])
        }
        func setTheme(_ theme: String) {}; func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }; func destroy() {}
    }

    private var rig: WidgetServiceTestRig!
    private let hits = Hits()

    override func setUp() { rig = WidgetServiceTestRig(); let h = hits; WidgetParseProbe.observe { h.record($0, $1) } }
    override func tearDown() { WidgetParseProbe.observe(nil); rig.tearDown() }

    private static let scenario = """
    <div id='d' style='height:40px'>a</div><button id='b'>b</button><canvas id='c' width='20' height='20'></canvas><p id='out'></p>
    <script>
    var d=document.getElementById('d');d.textContent='h:'+d.offsetHeight;
    var c=document.getElementById('c').getContext('2d');c.fillStyle='#f00';c.fillRect(0,0,5,5);c.fillText('t',1,1);
    var dark=window.matchMedia('(prefers-color-scheme: dark)').matches;
    var n=new Intl.NumberFormat('de-DE',{style:'currency',currency:'EUR'}).format(1234.5);
    var t=new Intl.DateTimeFormat('en-US',{year:'numeric',month:'long'}).format(new Date(0));
    document.getElementById('b').addEventListener('click',function(e){e.preventDefault();});
    document.getElementById('b').addEventListener('pointerdown',function(){});
    if(d.animate){d.animate([{opacity:0},{opacity:1}],{duration:200});}
    try{new ResizeObserver(function(){}).observe(d);}catch(e){}
    localStorage.setItem('k','v');sessionStorage.setItem('s','w');
    TelegramWidget.HapticFeedback.impactOccurred('light');TelegramWidget.setResizeAnchor('bottom');
    try{TelegramWidget.request('ping').then(function(){},function(){});}catch(e){}
    try{TelegramWidget.wallet.signData({type:'text',text:'x'},'d').then(function(){},function(){});}catch(e){}
    setTimeout(function(){document.getElementById('out').textContent='done:'+dark+':'+n+':'+t;console.log('done');},50);
    </script>
    """

    private func options() -> WidgetHost.Options {
        var o = WidgetHost.Options()
        o.features = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]; o.asyncValidation = true
        o.context.canQuery = true; o.context.wallet = true; o.context.backgroundQuery = true
        return o
    }

    private func drive(_ host: WidgetHost) {
        host.onRequest = { _, done in done(.success(WidgetRequestAnswer(result: "{\"ok\":true}"))) }
        host.setData(WidgetData(chatData: "chat", publicData: "public"))
        host.setContentSafeArea(WidgetContentSafeArea(top: 1, right: 2, bottom: 3, left: 4, cornerLeft: 5, cornerRight: 6))
    }

    func testProductionAndParsedRendererPathsParseNoJSONInTheHost() throws {
        let window = WidgetServiceTestRig.offscreenWindow(); defer { window.close() }
        var renderer: RemoteWidgetRenderer?
        let prod = try WidgetHost(html: Self.scenario, theme: WidgetTheme(), width: 320, options: options(), rendererFactory: { _, theme, width in
            let made = RemoteWidgetRenderer(theme: theme, width: width)!; renderer = made; return made
        })
        defer { prod.destroy() }
        drive(prod); prod.view.frame = CGRect(x: 0, y: 0, width: 320, height: 300); window.contentView?.addSubview(prod.view)
        pumpWidgetMain(15) { prod.diagnostics.dead != nil || prod.diagnostics.logs.contains { $0.1 == "done" } }
        pumpWidgetMain(1) { false }
        XCTAssertNil(prod.diagnostics.dead, "\(prod.diagnostics.diags)")
        XCTAssertTrue(prod.diagnostics.logs.contains { $0.1 == "done" })
        XCTAssertNotNil(renderer); XCTAssertFalse(hits.snapshot.isEmpty); XCTAssertEqual(hits.host, [:])

        let probe = ParsedProbe()
        let parsed = try WidgetHost(html: Self.scenario, options: options(), rendererFactory: { _, _, _ in probe })
        defer { parsed.destroy() }
        drive(parsed)
        pumpWidgetMain(15) { parsed.diagnostics.dead != nil || parsed.diagnostics.logs.contains { $0.1 == "done" } }
        pumpWidgetMain(1) { false }
        XCTAssertNil(parsed.diagnostics.dead, "\(parsed.diagnostics.diags)")
        XCTAssertTrue(probe.log.contains("done:"), probe.log); XCTAssertEqual(hits.host, [:])
    }

    func testStringMessageRendererIsTheOnlyHostParse() throws {
        final class StringProbe: Renderer {
            let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
            var onMessage: ((String) -> Void)?, onDiag: ((String, String) -> Void)?
            func load() { onMessage?("{\"type\":\"ready\"}"); onMessage?("{\"type\":\"size\",\"height\":60,\"painted\":true}") }
            func send(_ json: String) {}; func setTheme(_ theme: String) {}; func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }; func destroy() {}
        }
        let host = try WidgetHost(html: "<p>x</p>", options: options(), rendererFactory: { _, _, _ in StringProbe() })
        defer { host.destroy() }
        pumpWidgetMain(15) { host.diagnostics.dead != nil || host.diagnostics.loaded }; pumpWidgetMain(0.5) { false }
        XCTAssertEqual(Set(hits.host.keys), ["host WidgetHost.onRenderer", "host SandboxEngine.parse"])
    }

    func testManyConcurrentWidgetsKeepTheMainThreadResponsiveAndParseNothingInTheHost() throws {
        let count = 24
        var hosts: [WidgetHost] = [], probes: [ParsedProbe] = []
        var longestGap: TimeInterval = 0, last = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.002, repeats: true) { _ in let now = ProcessInfo.processInfo.systemUptime; longestGap = max(longestGap, now - last); last = now }
        RunLoop.main.add(timer, forMode: .common); defer { timer.invalidate() }
        for _ in 0 ..< count {
            let probe = ParsedProbe(); probes.append(probe)
            let host = try WidgetHost(html: Self.scenario, options: options(), rendererFactory: { _, _, _ in probe })
            drive(host); hosts.append(host)
        }
        defer { hosts.forEach { $0.destroy() } }
        last = ProcessInfo.processInfo.systemUptime; longestGap = 0
        pumpWidgetMain(60) { hosts.allSatisfy { $0.diagnostics.dead != nil || $0.diagnostics.logs.contains { $0.1 == "done" } } }
        XCTAssertEqual(hosts.filter { $0.diagnostics.logs.contains { $0.1 == "done" } }.count, count, "\(hosts.compactMap { $0.diagnostics.dead })")
        XCTAssertLessThan(longestGap, 0.25); XCTAssertEqual(hits.host, [:])
    }
}
