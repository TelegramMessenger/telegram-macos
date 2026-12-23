import PlatformServices
import WidgetEngineContract
@testable import WidgetEngineCore
@testable import WidgetEngineServer
import WidgetSandbox
import XCTest

final class WidgetIsolatedHelperTests: XCTestCase {
    private final class Host {
        private let lock = NSLock()
        private var all: [WidgetEngineCallback] = []
        private var answers: [WidgetValidatorReply?] = []
        private let client: WidgetIsolatedClient
        private var widget = 0
        private var validator = 0

        init(_ html: String, _ configuration: WidgetEngineConfiguration) {
            let core = WidgetHelperSandbox.core(sandboxed: true)
            let service = HeadlessIsolatedHelpers.service(.widgetEngine) { request, _ in core.answer(request) }
            client = WidgetIsolatedClient { service }
            validator = client.open(.validator(theme: "light", shared: true, icons: false)) { XCTFail("\($0) \($1)") }
            client.validate(WidgetValidatorRequest(call: .policy, text: "strict"), in: validator) { _ in }
            client.validate(WidgetValidatorRequest(call: .nativeModel, flag: true), in: validator) { _ in }
            widget = client.open(.engine(features: configuration.features.sorted().joined(separator: ","), backend: "nova")) { [weak self] in
                self?.receive($1, in: $0)
            }
            send(.message(.start(html: html, config: configuration)))
        }

        func send(_ input: WidgetEngineInput) { client.send(input, to: widget) }

        func tap(_ element: Int) {
            send(.message(.press(began: true)))
            let event = #"{"type":"click","targetId":\#(element),"clientX":1,"clientY":1,"button":0,"buttons":0,"detail":1}"#
            send(.message(.activationEvent(event, gesture: 1)))
        }

        private func receive(_ callback: WidgetEngineCallback, in widget: Int) {
            lock.withLock { all.append(callback) }
            switch callback {
            case let .query(id, _):
                client.send(.answer(query: id, #"{"x":0,"y":0,"width":100,"height":20,"offsetHeight":20}"#), to: widget)
            case let .binaryOps(words, strings, canvas):
                let batch = WidgetValidatorRequest(call: .binary, flag: true, words: words, strings: strings, canvas: canvas)
                client.validate(batch, in: validator) { [weak self] answer in self?.lock.withLock { self?.answers.append(answer) } }
            case let .request(id, _, _):
                client.send(.message(.answer(request: id, answered: true, result: "wallet", failure: nil)), to: widget)
            case let .wallet(id, _, _, _, _, _):
                client.send(.message(.answer(request: id, answered: false, result: nil, failure: "REJECTED")), to: widget)
            default: break
            }
        }

        var callbacks: [WidgetEngineCallback] { lock.withLock { all } }
        var validated: String { lock.withLock { answers.map { $0?.stopped ?? $0?.text ?? "" }.joined() } }
        var canvases: Int { lock.withLock { answers.filter { $0?.canvasKeys != nil }.count } }
        var processorTime: Double { lock.withLock { answers.reduce(0) { $0 + ($1?.cpuMs ?? 0) } } }

        func wait(file: StaticString = #filePath, line: UInt = #line, until condition: (Host) -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 8)
            while !condition(self), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
            XCTAssertTrue(condition(self), "\(callbacks)", file: file, line: line)
        }
    }

    private func configuration() -> WidgetEngineConfiguration {
        var configuration = WidgetEngineConfiguration(width: 320, height: 200, scale: 2, theme: "light")
        configuration.features = ["binaryOps", "canvasWords", "morphUpdates", "webAnimations"]
        configuration.canQuery = true
        return configuration
    }

    func testARealWidgetRunsWithItsValidatorInOneHelper() {
        let host = Host("""
        <p id='value'></p><div id='d'>a</div><canvas id='c' width='10' height='10'></canvas><a id='a'>x</a><script>
        document.getElementById('value').textContent=[3,1,10,2].sort().join()+':'+6*7;
        var d=document.getElementById('d');d.textContent='h:'+d.offsetHeight;
        setTimeout(function(){document.getElementById('c').getContext('2d').fillRect(0,0,5,5);},1);
        console.log('я'.repeat(3000));localStorage.setItem('k','v');
        TelegramWidget.setResizeAnchor('bottom');requestAnimationFrame(function(){});
        document.getElementById('a').addEventListener('click',function(){TelegramWidget.openLink('https://example.com/tap');});
        setTimeout(function(){TelegramWidget.openLink('https://example.com/timer');},20);
        </script>
        """, configuration())
        host.wait { $0.callbacks.contains(.signal(.loaded)) && $0.validated.contains("1,10,2,3:42") && $0.validated.contains("h:20") && $0.canvases == 1 }
        host.wait { $0.callbacks.contains { if case .diagnostic("activation-blocked", _) = $0 { return true } else { return false } } }
        XCTAssertTrue(host.callbacks.contains(.log(level: "log", String(repeating: "я", count: 2000))))
        XCTAssertTrue(host.callbacks.contains(.storage(local: ["k": "v"], session: nil)))
        XCTAssertTrue(host.callbacks.contains { if case let .message(.listen, json) = $0 { return json.contains("click") } else { return false } })
        for signal in [WidgetEngineCallback.Signal.taskStarted, .taskCompleted, .requestsFrame, .staysAtBottom] {
            XCTAssertTrue(host.callbacks.contains(.signal(signal)), "\(signal)")
        }
        XCTAssertFalse(host.callbacks.contains { if case .bridge = $0 { return true } else { return false } })
        host.tap(9)
        host.wait { $0.callbacks.contains(.bridge(.openLink, ["https://example.com/tap"])) }
        host.send(.call(id: 1, .evaluate("return 1 + 2")))
        host.send(.call(id: 2, .morph("<p id='value'>changed</p>")))
        host.wait { $0.callbacks.contains(.evaluated(call: 1, #"{"ok":true,"value":3}"#)) && $0.callbacks.contains(.morphed(call: 2, true)) }
        host.wait { $0.validated.contains("changed") }
        XCTAssertGreaterThan(host.processorTime, 0)
        host.send(.message(.stop("the app stops it")))
        host.wait { $0.callbacks.last == .died("the app stops it") }
        let count = host.callbacks.count
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(host.callbacks.count, count)
    }

    func testRequestsAndWalletCallsArePlainFields() {
        var configuration = configuration()
        configuration.hasWallet = true
        let address = "EQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM9c"
        let host = Host("""
        <p id='p'>idle</p><script>
        document.addEventListener('click',function(){
          TelegramWidget.request('get-wallet',{wallet:true}).then(function(){
            return TelegramWidget.wallet.sendTransaction({valid_until:1900000000,network:'-239',messages:[{address:'\(address)',amount:'1',payload:'dGU='}]},'pay');
          }).catch(function(e){console.log('result:'+e.code);});
        });</script>
        """, configuration)
        host.wait { $0.callbacks.contains(.signal(.loaded)) }
        host.tap(5)
        host.wait { $0.callbacks.contains(.log(level: "log", "result:REJECTED")) }
        XCTAssertTrue(host.callbacks.contains(.request(id: 1, data: "get-wallet", wallet: true)))
        XCTAssertTrue(host.callbacks.contains(.wallet(id: 2, .sendTransaction, validUntil: 1_900_000_000, fields: ["network": "-239"],
                                                      messages: [["address": address, "amount": "1", "payload": "dGU="]], data: "pay")))
    }

    func testEveryCallOfTheEngineBecomesItsCallback() {
        let outbox = WidgetCallbackOutbox(WidgetHelperCondition()), sink = WidgetHelperSink(outbox)
        let drawn = SandboxRemoteCoding.encode(canvas: [0: .init(words: [1], strings: ["a"])]), stats = (1 ... 10).map(Double.init)
        sink.remoteTaskStarted()
        sink.remoteTaskCompleted()
        sink.remoteOps("[]", canvas: [0: .init(words: [1], strings: ["a"])])
        sink.remoteBinaryOps(BinaryOpsPayload(words: [0x5457_4f31, 0], strings: [7]), canvas: [0: .init(words: [1], strings: ["a"])])
        sink.remoteBinaryOps(BinaryOpsPayload(words: [0x5457_4f31, 0], strings: []), canvas: [:])
        sink.remoteListen("[1]")
        sink.remotePreventDefault("[2]")
        sink.remoteAnim("[3]")
        sink.remoteRequestsFrame()
        sink.remoteLog(level: "warn", text: "log")
        sink.remoteDiag(kind: "kind", detail: "detail")
        for (method, arguments) in [("ready", "[]"), ("openLink", #"["https://a"]"#), ("openTelegramLink", #"["https://t.me/a"]"#), ("haptic", #"["impact","light"]"#), ("exec", "[]")] {
            sink.remoteBridge(method: method, argsJson: arguments)
        }
        sink.remoteCopyText("copy")
        sink.remoteRequest(id: 1, data: "data", wallet: true)
        sink.remoteStorage(#"{"session":{"k":"v"}}"#)
        for edge in ["top", "bottom"] { sink.remoteResizeAnchor(edge) }
        for isOn in [true, false] { sink.remoteWatchesPublicData(isOn) }
        sink.remoteLoaded()
        SandboxRemoteCoding.decodeStats(stats).map(sink.remoteStats)
        sink.remoteDied("end")
        var room = Int.max
        let magic = Data([0x31, 0x4f, 0x57, 0x54, 0, 0, 0, 0])
        XCTAssertEqual(outbox.take(&room)?.records.map(WidgetEngineCallback.init), [
            .signal(.taskStarted), .signal(.taskCompleted), .ops("[]", canvas: drawn), .binaryOps(words: magic, strings: Data([7]), canvas: drawn),
            .binaryOps(words: magic, strings: Data(), canvas: nil), .message(.listen, "[1]"), .message(.preventDefault, "[2]"), .message(.anim, "[3]"),
            .signal(.requestsFrame), .log(level: "warn", "log"), .diagnostic(kind: "kind", "detail"), .bridge(.ready, []), .bridge(.openLink, ["https://a"]),
            .bridge(.openTelegramLink, ["https://t.me/a"]), .bridge(.haptic, ["impact", "light"]), .copyText("copy"), .request(id: 1, data: "data", wallet: true),
            .storage(local: nil, session: ["k": "v"]), .signal(.staysAtTop), .signal(.staysAtBottom), .signal(.watchesPublicData), .signal(.ignoresPublicData),
            .signal(.loaded), .stats(stats), .died("end"),
        ])
    }

    func testAnEngineRunsUnderTheWatchdogAndAValidatorOnlyOnNova() {
        let engine = WidgetHelperSandbox(features: [], backend: .nova, resources: .shared, outbox: WidgetCallbackOutbox(WidgetHelperCondition()))
        XCTAssertNotNil(engine.server.engine.queue.operationWatchdog)
        engine.close()
        let core = WidgetHelperSandbox.core(sandboxed: true), usual = QuickJSBackend.validatorDefault
        QuickJSBackend.validatorDefault = .native
        defer { QuickJSBackend.validatorDefault = usual }
        let service = HeadlessIsolatedHelpers.service(.widgetEngine) { request, _ in core.answer(request) }
        let client = WidgetIsolatedClient { service }
        let refused = expectation(description: "refused")
        _ = client.open(.validator(theme: "light", shared: true, icons: false)) {
            XCTAssertEqual($1, .died("the widget validator service runs only nova"))
            refused.fulfill()
        }
        wait(for: [refused], timeout: 5)
    }

    func testAValidatorHasTheThemeAndTheIconsItWasOpenedWith() {
        let core = WidgetHelperSandbox.core(sandboxed: true)
        let service = HeadlessIsolatedHelpers.service(.widgetEngine) { request, _ in core.answer(request) }, client = WidgetIsolatedClient { service }
        let page = #"[{"op":"el","id":2,"tag":"html"},{"op":"ins","parent":1,"id":2,"before":null},{"op":"el","id":3,"tag":"body"},{"op":"ins","parent":2,"id":3,"before":null}]"#
        let image = #"[{"op":"el","id":4,"tag":"img","attrs":{"src":"icon:airplane"}},{"op":"ins","parent":3,"id":4,"before":null}]"#
        let requests: [WidgetValidatorRequest] = [
            .init(call: .rewriteMediaQuery, text: "(prefers-color-scheme: dark)"), .init(call: .ops, text: page), .init(call: .ops, text: image),
            .init(call: .binary, words: Data([0x31, 0x4f, 0x57, 0x54, 0, 0, 0, 0]), strings: Data()),
        ]
        func replies(theme: String, icons: Bool) -> [WidgetValidatorReply] {
            let done = expectation(description: theme)
            done.expectedFulfillmentCount = requests.count
            var replies: [WidgetValidatorReply] = []
            let session = client.open(.validator(theme: theme, shared: !icons, icons: icons)) { XCTFail("\($0) \($1)") }
            for request in requests {
                client.validate(request, in: session) {
                    replies += $0.map { [$0] } ?? []
                    done.fulfill()
                }
            }
            wait(for: [done], timeout: 20)
            return replies
        }
        let dark = replies(theme: "dark", icons: true), light = replies(theme: "light", icons: false)
        XCTAssertEqual([dark.count, light.count], [4, 4])
        XCTAssertNotEqual(dark.first?.text, light.first?.text)
        XCTAssertTrue(dark.contains { $0.text?.contains("data:image/png") == true })
        XCTAssertEqual([dark, light].map { $0.contains { $0.text?.contains("data-tg-placeholder") == true } }, [false, true])
        for reply in [dark.last, light.last] { XCTAssertEqual(reply?.diagnostics, [["protocol-violation", "binary ops without the native model"]]) }
    }

    func testAWalletCallWithAFieldThatDoesNotFitIsNotSent() throws {
        let outbox = WidgetCallbackOutbox(WidgetHelperCondition()), sink = WidgetHelperSink(outbox)
        let intact: [String: Any] = ["valid_until": 7, "network": "-239", "from": "a", "messages": [["address": "b", "amount": "1"]]]
        let misfits: [(String, Any)] = [
            ("valid_until", 1.5), ("valid_until", "7"), ("network", -239), ("from", NSNull()), ("messages", [["amount": 1]]), ("messages", "b"), ("added", 1),
        ]
        for fields in misfits.map({ intact.merging([$0]) { $1 } }) + [intact] {
            sink.remoteWallet(id: 1, payload: try JSONSerialization.data(withJSONObject: [1, "sendTransaction", fields, "d"]))
        }
        var room = Int.max
        XCTAssertEqual(outbox.take(&room)?.records.map(WidgetEngineCallback.init), [
            .wallet(id: 1, .sendTransaction, validUntil: 7, fields: ["network": "-239", "from": "a"], messages: [["address": "b", "amount": "1"]], data: "d"),
        ])
    }

    func testEveryConfigurationFieldReachesTheSandbox() {
        var value = WidgetEngineConfiguration(width: 320, height: 200, scale: 3, theme: "dark")
        value.locale = "ru"
        value.features = ["binaryOps"]
        (value.memoryLimitBytes, value.maximumTimers) = (1 << 20, 7)
        (value.cpuLimit, value.cpuQuota, value.cpuQuotaWindow, value.cpuKillAfter, value.mainThreadQuota) = (1, 2, 3, 4, 5)
        (value.isVisible, value.isStrict, value.isProfile, value.isCopy, value.isPreview) = (false, false, true, true, true)
        (value.canQuery, value.canQueryInBackground, value.hasWallet, value.isViewerPremium) = (true, true, true, true)
        value.contentSafeArea = [1, 2, 3, 4, 5, 6]
        (value.themeParameters, value.localStorage, value.sessionStorage) = (["a": "1"], ["l": "2"], ["s": "3"])
        (value.chatData, value.publicData, value.chatType) = ("chat", "public", "group")
        (value.viewerID, value.viewerFirstName, value.viewerLastName, value.viewerUsername) = (7, "First", "Last", "user")
        let config = SandboxConfig(value), plain = SandboxConfig(innerWidth: 1, innerHeight: 1, devicePixelRatio: 1, theme: "light")
        XCTAssertEqual([config.innerWidth, config.innerHeight, config.devicePixelRatio], [320, 200, 3])
        XCTAssertEqual([config.memoryLimitBytes, config.maxTimers], [1 << 20, 7])
        XCTAssertEqual([config.theme, config.locale], ["dark", "ru"])
        XCTAssertEqual(config.features, ["binaryOps"])
        XCTAssertTrue(config.policy == .compat && !config.visible)
        XCTAssertEqual([config.cpuLimitMs, config.cpuQuotaMs, config.cpuQuotaWindowMs, config.cpuKillAfterMs, config.mainThreadQuotaMs], [1, 2, 3, 4, 5])
        XCTAssertEqual(SandboxRemoteCoding.values(safeArea: config.contentSafeArea), value.contentSafeArea)
        XCTAssertEqual([config.themeParams, config.storage.local, config.storage.session], [["a": "1"], ["l": "2"], ["s": "3"]])
        XCTAssertEqual([config.data.chatData, config.data.publicData], ["chat", "public"])
        let viewer = WidgetViewer(id: 7, firstName: "First", lastName: "Last", username: "user", isPremium: true)
        XCTAssertEqual(config.context, WidgetContext(isCopy: true, canQuery: true, backgroundQuery: true, chatType: .group, viewer: viewer,
                                                     preview: true, wallet: true, surface: .profile))
        let fields = zip(Mirror(reflecting: config).children, Mirror(reflecting: plain).children)
        XCTAssertEqual(fields.filter { "\($0.value)" == "\($1.value)" }.map { $0.0.label }, ["safeArea"])
    }
}
