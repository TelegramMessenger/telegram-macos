import XCTest
import QuartzCore
import WidgetSandbox
import WidgetSandboxProtocol

final class StartConfigCodingBench: XCTestCase {
    private static func config() -> SandboxConfig {
        var config = SandboxConfig(innerWidth: 320, innerHeight: 240, devicePixelRatio: 2, theme: "dark")
        config.features = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]
        config.themeParams = ["bg_color": "#000000", "text_color": "#ffffff", "hint_color": "#888888", "link_color": "#3390ec"]
        config.locale = "en-US"
        config.storage = WidgetStorage(local: ["count": "3", "name": String(repeating: "a", count: 200)], session: ["s": "x"])
        config.data = WidgetData(chatData: String(repeating: "c", count: 512), publicData: nil)
        config.context = WidgetContext(isCopy: false, canQuery: true, backgroundQuery: false, chatType: .group, viewer: WidgetViewer(id: 42, firstName: "Ann", username: "ann", isPremium: true), preview: false, wallet: true)
        return config
    }

    private static func jsonRoundTrip(_ config: SandboxConfig) -> Bool {
        let object: [String: Any] = [
            "memoryLimitBytes": config.memoryLimitBytes, "cpuLimitMs": config.cpuLimitMs, "cpuQuotaMs": config.cpuQuotaMs,
            "cpuQuotaWindowMs": config.cpuQuotaWindowMs, "cpuKillAfterMs": config.cpuKillAfterMs, "mainThreadQuotaMs": config.mainThreadQuotaMs,
            "maxTimers": config.maxTimers, "visible": config.visible, "innerWidth": config.innerWidth, "innerHeight": config.innerHeight,
            "devicePixelRatio": config.devicePixelRatio, "theme": config.theme, "features": Array(config.features).sorted(),
            "policy": config.policy.rawValue, "themeParams": config.themeParams, "locale": config.locale,
            "contentSafeArea": ["top": 0, "right": 0, "bottom": 0, "left": 0, "cornerLeft": 0, "cornerRight": 0],
            "storage": ["local": config.storage.local, "session": config.storage.session], "data": ["chatData": config.data.chatData ?? ""],
            "context": ["isCopy": false, "canQuery": true, "backgroundQuery": false, "preview": false, "wallet": true, "surface": "message", "chatType": "group",
                        "viewer": ["id": 42, "first_name": "Ann", "username": "ann", "is_premium": true]],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let back = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return back["theme"] as? String == config.theme
    }

    private static func wireRoundTrip(_ config: SandboxConfig) -> Bool {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: SandboxConfigWire(config), requiringSecureCoding: true),
              let back = try? NSKeyedUnarchiver.unarchivedObject(ofClass: SandboxConfigWire.self, from: data) else { return false }
        return back.config.theme == config.theme
    }

    private static func measure(_ body: (SandboxConfig) -> Bool) -> Double {
        let config = config()
        let rounds = 2000
        let start = CACurrentMediaTime()
        for _ in 0 ..< rounds { precondition(body(config)) }
        return (CACurrentMediaTime() - start) / Double(rounds) * 1e6
    }

    func testStartConfigCodingPairs() {
        _ = Self.measure(Self.jsonRoundTrip)
        _ = Self.measure(Self.wireRoundTrip)
        var aa: [Double] = []
        var ab: [Double] = []
        for pair in 0 ..< 6 {
            let json1 = Self.measure(Self.jsonRoundTrip)
            let json2 = Self.measure(Self.jsonRoundTrip)
            aa.append((json2 - json1) / json1)
            let first = pair % 2 == 0
            let a = first ? Self.measure(Self.jsonRoundTrip) : 0
            let b = Self.measure(Self.wireRoundTrip)
            let a2 = first ? a : Self.measure(Self.jsonRoundTrip)
            ab.append((b - a2) / a2)
            print("CONFIG-BENCH pair=\(pair) json=\(String(format: "%.2f", a2))us wire=\(String(format: "%.2f", b))us")
        }
        let median = { (values: [Double]) -> Double in values.sorted()[values.count / 2] }
        print("CONFIG-BENCH median A/B change=\(String(format: "%+.1f", median(ab) * 100))% A/A spread p95=\(String(format: "%.1f", (aa.map(abs).max() ?? 0) * 100))%")
    }
}
