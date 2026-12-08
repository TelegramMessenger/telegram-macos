import AppKit
import LoomCore
@testable import LoomUI
@testable import ProxyFixture

func proxy_listExamples() -> [ScreenExample] {
    let socks = ProxyServerSettings(host: FixtureDomain.strings[2], port: 1080, connection: .socks5(username: nil, password: nil))
    let mtp = ProxyServerSettings(host: FixtureDomain.strings[3], port: -1, connection: .mtp(secret: fixtureSecret))
    let web = ProxyServerSettings(host: "web.example", port: 443, connection: .web(secret: fixtureSecret, path: "My-App"))
    let other = ProxyServerSettings(host: "", port: 0, connection: .web(secret: Data(), path: ""))
    func example(_ name: String, _ saved: [ProxyServerSettings], active: ProxyServerSettings?, enabled: Bool, status: ConnectionStatus,
                 probes: [ProxyServerSettings: ProxyServerStatus] = [:], showCalls: Bool = true) -> ScreenExample {
        let settings = ProxySettings(enabled: enabled, servers: saved, activeServer: active, useForCalls: true)
        return ScreenExample(name: name, state: ["showUseCalls": .bool(showCalls)],
                             nestedTapImages: ["icon.proxyDeleteListItem", "icon.proxyInfoListItem"]) { log in
            let manager = AccountManager<TelegramAccountManagerTypes>(settings: settings, effect: log.effect)
            return proxyListLibrary(accountManager: manager, network: Network(status: status, probes: probes)) { controller in
                log.effect("editor", [.string(controller.settings?.host ?? "")])
            }.0
        }
    }
    return [
        example("empty", [], active: nil, enabled: false, status: .online),
        example("one-unselected", [socks], active: nil, enabled: true, status: .updating),
        example("one-waiting", [mtp], active: mtp, enabled: false, status: .connecting, probes: [mtp: .notAvailable]),
        example("active-only", [], active: web, enabled: true, status: .waitingForNetwork),
        example("disabled-unsaved", [], active: web, enabled: false, status: .online),
        example("active-middle", [mtp, socks, web, mtp, other], active: socks, enabled: true, status: .online,
                probes: [socks: .available(0.04299), mtp: .checking, web: .notAvailable]),
        example("unsaved-first", [web, socks, web], active: mtp, enabled: true, status: .updating,
                probes: [web: .available(0.0009), socks: .available(-0.0019)]),
        example("connecting", [socks, mtp, web], active: web, enabled: true, status: .connecting,
                probes: [socks: .checking, mtp: .available(1.2345)], showCalls: false),
    ]
}

private final class FixtureInput: LoomSecretInput {
    let view = NSView()
    var responder: NSResponder? { view }
    var onSubmit: ((String) -> Void)?
    var secretText = ""
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func shake() {}
    func setSecretText(_ text: String) { secretText = text }
    func submitSecretText() {}
}

func proxy_editExamples() -> [ScreenExample] {
    let socks = ProxyServerSettings(host: FixtureDomain.strings[3], port: 1080, connection: .socks5(username: "", password: ""))
    let mtp = ProxyServerSettings(host: FixtureDomain.strings[2], port: -1, connection: .mtp(secret: fixtureSecret))
    let web = ProxyServerSettings(host: "web.example", port: 443, connection: .web(secret: fixtureSecret, path: "My-App"))
    func example(_ name: String, _ type: ProxyType, _ saved: ProxyServerSettings? = nil, state: [String: Value] = [:], secret: String? = nil) -> ScreenExample {
        let initial = ProxyEditorDraft(settings: saved, type: type).state.merging(state) { _, edited in edited }
        return ScreenExample(name: name, state: initial, functions: ["text.digits": "1080"],
                             events: ["done": [], "key": ["tab"], "fieldKey": ["tab", "host", false], "saved": [], "input": ["port", "10a80"]]) { log in
            let manager = AccountManager<TelegramAccountManagerTypes>(settings: .defaultSettings, effect: log.effect)
            let draft = ProxyEditorDraft(settings: saved, type: type)
            let input = FixtureInput()
            let libraries = proxyEditorLibrary(accountManager: manager, settings: saved, draft: draft).0
            libraries.implementSource("proxy.preview") { args, _, send in
                draft.secret.attach(input)
                if let secret { input.setSecretText(secret) }
                return draft.start(view: nil, args: args, update: send)
            }
            return libraries
        }
    }
    return [
        example("new", .socks5), example("saved-socks", .socks5, socks),
        example("overflow-port", .socks5, socks, state: ["port": "2147483648"]),
        example("unknown-kind", .socks5, state: ["host": "host", "port": "1", "kind": "unknown"]),
        example("saved-negative-port", .mtp, mtp),
        example("mtp-empty", .mtp), example("mtp-malformed", .mtp, state: ["host": "m.example", "port": "443"], secret: "zz"),
        example("mtp-valid", .mtp, mtp, state: ["port": "443"]),
        example("web-unchanged", .web, web), example("web-changed", .web, web, state: ["host": "new.example/Path"]),
        example("web-invalid-host-and-secret", .web, web, state: ["host": "bad host"], secret: ""),
        example("web-invalid-secret", .web, web, secret: "zz"),
    ]
}
