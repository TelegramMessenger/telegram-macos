import Foundation
import Localization
import PlatformServices
import LoomApp; import LoomCore
import Colors; import FoundationUtils
import LoomTelegram
import LoomUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public struct LoomAskRegion {
    public var source: LoomScreenSource, state: [String: Value], height: ((CGFloat) -> CGFloat)?
    public var account: AnyObject?, images: LoomImageSource?, layers: LoomHostedLayerFactory?, onEvent: ((String, [Value]) -> Void)?
    public static func measuredHeight(source: LoomScreenSource, content: Value) -> (CGFloat) -> CGFloat {
        let evaluator = LoomDocumentEvaluator(id: source.id ?? "region", document: try? source.bundledDocument(), libraries: .standard, trust: .app)
        return { CGFloat(max(0, evaluator.value("measure", [content, .double(Double($0))], slot: "measuredHeight")?.asFiniteDouble ?? 0)) }
    }
    public init(source: LoomScreenSource, state: [String: Value] = [:], height: ((CGFloat) -> CGFloat)? = nil, account: AnyObject? = nil, images: LoomImageSource? = nil, layers: LoomHostedLayerFactory? = nil, onEvent: ((String, [Value]) -> Void)? = nil) {
        self.source = source; self.state = state; self.height = height; self.account = account; self.images = images; self.layers = layers; self.onEvent = onEvent
    }
}

public enum AlertsLoomScreens {
    public static var environment: (TelegramPresentationTheme) -> LoomUIEnvironment? = { InputDataUIHooks.loomEnvironment($0) }
    public static func startup(title: String, info: String, buttons: [String], theme: TelegramPresentationTheme, environment: LoomUIEnvironment, frame: CGRect, automaticallyUpdatesAppearance: Bool = true) -> LoomEmbeddedScreen? {
        let message: Value = ["title": .string(title), "info": .string(info), "infoColor": .string(theme.colors.darkGrayText.loomSRGBHex(uppercase: false)), "buttons": .list(buttons.map(Value.string))]
        return LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: .module), environment: environment, account: nil, frame: frame, state: ["m": message], automaticallyUpdatesAppearance: automaticallyUpdatesAppearance)
    }
}

public struct ToastRequest {
    public var text: String, title: String?, button: String?, seconds: Double?, theme: PresentationTheme, forceDark: Bool, callback: ((String) -> Void)?, closed: (() -> Void)?
    public init(text: String, title: String? = nil, button: String? = nil, seconds: Double? = nil, theme: PresentationTheme = presentation, forceDark: Bool = false, callback: ((String) -> Void)? = nil, closed: (() -> Void)? = nil) {
        self.text = text; self.title = title; self.button = button; self.seconds = seconds; self.theme = theme; self.forceDark = forceDark; self.callback = callback; self.closed = closed
    }
}

public enum LoomToast {
    public static var presentProvider: ((ToastRequest, PlatformWindow) -> (() -> Void)?)? = LoomAlertsBackend.presentToast
    public static var waitingScope: (PlatformWindow) -> AnyObject? = { _ in nil }
    public static var isLocked = false { didSet { if oldValue && !isLocked { waiting?.resolve(true) } } }
    private static var waiting: (scope: ObjectIdentifier?, resolve: (Bool) -> Void)?
    public static func discardWaiting(in scope: AnyObject) {
        if waiting?.scope == ObjectIdentifier(scope) { waiting?.resolve(false) }
    }
    public static func present(_ request: ToastRequest, for window: PlatformWindow) -> (() -> Void)? {
        guard isLocked else { return presentProvider?(request, window) }
        waiting?.resolve(false)
        var close: (() -> Void)? = { waiting?.resolve(false) }
        let scope = waitingScope(window).map(ObjectIdentifier.init)
        waiting = (scope, { [weak window] isShown in
            (waiting, close) = (nil, nil)
            if isShown, let window, scope == waitingScope(window).map(ObjectIdentifier.init) { close = present(request, for: window) } else { request.closed?() }
        })
        return { close?() }
    }
    public static func presentSuccess(for window: PlatformWindow, icon: LoomPixelImage, seconds: Double) -> (() -> Void)? { LoomAlertsBackend.presentSuccessToast(for: window, icon: icon, seconds: seconds) }
}

public struct LoomAskHost {
    public weak var owner: AnyObject?; public let images: LoomImageSource?; public let layers: LoomHostedLayerFactory?; public weak var account: AnyObject?; public let trust: LoomTrust; public let send: (String, [Value]) -> Void
    public init(owner: AnyObject?, images: LoomImageSource?, layers: LoomHostedLayerFactory?, account: AnyObject?, trust: LoomTrust, send: @escaping (String, [Value]) -> Void) {
        self.owner = owner; self.images = images; self.layers = layers; self.account = account; self.trust = trust; self.send = send
    }
}

public enum ConfirmResult { case thrid, basic }

func recordFields(_ value: Value?) -> [String: Value] { if case let .record(r)? = value { return r.dictionary }; return [:] }
func nonEmpty(_ v: Value?) -> String? { guard let v, v != .null else { return nil }; let t = v.text; return t.isEmpty ? nil : t }

public struct LoomAskAnswer {
    public let button: String, checked: Bool, dismissed: Bool, text: String, entities: Value
    public var ok: Bool { button == "ok" || button == "third" }
    public var third: Bool { button == "third" }
    public init(_ value: Value) {
        let r = recordFields(value)
        button = r["button"]?.text ?? "cancel"; checked = r["checked"]?.isTruthy ?? false; dismissed = r["dismissed"]?.isTruthy ?? false
        text = r["text"]?.text ?? ""; entities = r["entities"] ?? .list([])
    }
}

public enum LoomAsk {
    public static var palettes: [String: () -> TelegramPresentationTheme] = ["call": { darkAppearance }]
    public static var headerSources: [String: LoomScreenSource] = [:]
    public static let fieldLimit = 4_096, plainTextLimit = 16_384, plainTitleLimit = 256, plainDisclaimerLimit = 1_024, tableRowLimit = 32, headerHeightLimit: Double = 600
    public static var presentProvider: ((PlatformWindow, Value, String, LoomImageSource?, LoomQuestion?, LoomAskHost?, (() -> Void)?, @escaping (Value) -> Void) -> Void)? = { window, spec, appName, images, question, host, closed, reply in
        (question ?? LoomQuestion()).present(spec, appName: appName, images: images, host: host, for: window, closed: closed, reply: reply)
    }
    public static func registerHeader(_ source: LoomScreenSource) { if let id = source.id { headerSources[id] = source } }
    public static func answer(button: String, checked: Bool, dismissed: Bool = false, text: String? = nil, entities: Value? = nil) -> Value {
        var m: [String: Value] = ["button": .string(button), "ok": .bool(button == "ok" || button == "third"), "checked": .bool(checked), "dismissed": .bool(dismissed)]
        m["text"] = text.map(Value.string)
        m["entities"] = entities
        return .record(LoomRecord(m))
    }
    public static func plain(_ text: String, limit: Int) -> (text: String, cut: Bool) {
        let bounded = text.unicodeScalars.prefix(limit * 8)
        let visible = String(String.UnicodeScalarView(bounded.filter { switch $0.value { case 0x09, 0x0A: return true; case 0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069, 0xFFF9...0xFFFB: return false; default: return true } }))
        guard visible.count > limit || bounded.count < text.unicodeScalars.count else { return (visible, false) }
        return (String(visible.prefix(limit)), true)
    }
    public static func plainBounded(_ text: String, limit: Int) -> String { let p = plain(text, limit: limit); return p.cut ? p.text + "…" : p.text }
    public static func bounded(_ spec: Value, appName: String = appName, isHosted: Bool = false) -> [String: Value] {
        var s = recordFields(spec)
        if isHosted { for name in ["rich", "mandatory", "description", "alignment", "width", "needsPress", "exactWidePrimary", "transfer"] { s[name] = nil } }
        if s["title"] == .null { s["title"] = .string(appName) }
        s["appTitle"] = .bool(s["title"]?.asString == appName)
        if case let .list(rows)? = s["table"] {
            s["table"] = .list(rows.prefix(tableRowLimit).map { row in
                var r = recordFields(row)
                r["title"] = .string(plainBounded(r["title"]?.text ?? "", limit: plainTitleLimit))
                r["value"] = .string(plainBounded(r["value"]?.text ?? "", limit: plainDisclaimerLimit))
                r["badge"] = nonEmpty(r["badge"]).map { .string(plainBounded($0, limit: plainTitleLimit)) }
                return .record(LoomRecord(r))
            })
        }
        if case let .record(field)? = s["field"] {
            var f = field.dictionary
            let limit = min(max(f["limit"]?.asInt ?? fieldLimit, 1), fieldLimit)
            f["limit"] = .int(limit)
            f["placeholder"] = .string(plainBounded(f["placeholder"]?.text ?? "", limit: plainTitleLimit))
            f["text"] = .string(String((f["text"]?.text ?? "").prefix(limit)))
            s["field"] = .record(LoomRecord(f))
        }
        if s["plain"]?.isTruthy == true {
            let runs: [(String, Bool)] = if case let .list(items)? = s["text"] { items.map { if case let .record(r) = $0 { (r["text"]?.text ?? "", r["bold"]?.isTruthy == true) } else { ($0.text, false) } } } else { [(s["text"]?.text ?? "", false)] }
            var text = ""; var marks: [Value] = []; var rem = plainTextLimit
            for (t, bold) in runs where rem > 0 {
                let p = plain(t, limit: rem); rem -= p.text.count; let shown = p.cut ? p.text + "…" : p.text; let off = text.utf16.count; text += shown
                if bold, !shown.isEmpty { marks.append(.record(LoomRecord(["type": .string("medium"), "offset": .int(off), "length": .int(shown.utf16.count)]))) }
                if p.cut { rem = 0 }
            }
            s["text"] = .string(text)
            s["rich"] = .record(["marks": .list(marks)])
            s["title"] = nonEmpty(s["title"]).map { .string(plain($0, limit: plainTitleLimit).text) }
            s["disclaimer"] = nonEmpty(s["disclaimer"]).map { .string(plainBounded($0, limit: plainDisclaimerLimit)) }
        }
        return s
    }
    public static func present(for window: PlatformWindow, spec: Value, appName: String = appName, images: LoomImageSource? = nil, question: LoomQuestion? = nil, host: LoomAskHost? = nil, closed: (() -> Void)? = nil, reply: @escaping (Value) -> Void) {
        presentProvider?(window, spec, appName, images, question, host, closed, reply)
    }
}

public enum LoomAppUI {
    public static func infoAbove(_ text: String, for window: PlatformWindow) {
        guard let top = LoomModals.controllers(in: window).last else { return info(text, plain: true, for: window) }
        _ = top.modalWhenReady { info(text, plain: true, for: window) }
    }
    @discardableResult
    public static func toast(_ text: String, title: String? = nil, button: String? = nil, seconds: Double? = nil, forceDark: Bool = false, for window: PlatformWindow, callback: ((String) -> Void)? = nil) -> (() -> Void)? {
        LoomToast.present(ToastRequest(text: text, title: title, button: button, seconds: seconds, forceDark: forceDark, callback: callback), for: window)
    }
    public static func success(for window: PlatformWindow, seconds: Double = 1.0) { _ = LoomToast.presentSuccess(for: window, icon: theme.icons[.successModalProgress], seconds: seconds) }
    public static func ask(_ text: String, title: String? = "Telegram", ok: String? = nil, cancel: String? = nil, third: String? = nil, option: String? = nil, checked: Bool = false, destructive: Bool = false, single: Bool = false, plain: Bool = false, palette: String? = nil, disclaimer: String? = nil, fullHeader: Bool = false, question: LoomQuestion? = nil, for window: PlatformWindow, closed: (() -> Void)? = nil, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        ask(spec: spec(.string(text), title: title, ok: ok, cancel: cancel, third: third, option: option, checked: checked, destructive: destructive, single: single, plain: plain, palette: palette, disclaimer: disclaimer, fullHeader: fullHeader), question: question, for: window, closed: closed, reply: reply)
    }
    public static func ask(spec: Value, images: LoomImageSource? = nil, question: LoomQuestion? = nil, for window: PlatformWindow, closed: (() -> Void)? = nil, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        LoomAsk.present(for: window, spec: spec, images: images, question: question, closed: closed) { reply(LoomAskAnswer($0)) }
    }
    static func askToDiscard(for window: PlatformWindow, owner: AnyObject, reply: @escaping (Bool) -> Void) {
        let request = spec(.string(translate(key: "ChatList.Filter.Discard.Text", [])), title: translate(key: "ChatList.Filter.Discard.Header", []), ok: translate(key: "ChatList.Filter.Discard.OK", []))
        let host = LoomAskHost(owner: owner, images: nil, layers: nil, account: nil, trust: .untrusted, send: { _, _ in })
        LoomAsk.present(for: window, spec: request, appName: "Telegram", images: nil, host: host) { reply(LoomAskAnswer($0).ok) }
    }
    public static func ask(plain runs: Value, title: String? = "Telegram", ok: String? = nil, cancel: String? = nil, third: String? = nil, single: Bool = false, for window: PlatformWindow, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        LoomAsk.present(for: window, spec: spec(runs, title: title, ok: ok, cancel: cancel, third: third, single: single, plain: true), appName: "Telegram", images: nil) { reply(LoomAskAnswer($0)) }
    }
    public static func spec(_ text: Value, title: String?, ok: String?, cancel: String? = nil, third: String? = nil, option: String? = nil, checked: Bool = false, destructive: Bool = false, single: Bool = false, plain: Bool = false, palette: String? = nil, disclaimer: String? = nil, fullHeader: Bool = false) -> Value {
        var s: [String: Value] = ["text": text, "checked": .bool(checked), "destructive": .bool(destructive), "single": .bool(single), "plain": .bool(plain), "fullHeader": .bool(fullHeader)]
        s["palette"] = palette.map(Value.string); s["disclaimer"] = disclaimer.map(Value.string); s["title"] = title.map(Value.string)
        s["ok"] = ok.map(Value.string); s["cancel"] = cancel.map(Value.string); s["third"] = third.map(Value.string); s["option"] = option.map(Value.string)
        return .record(LoomRecord(s))
    }
    public static func confirmed(_ text: String, title: String? = "Telegram", ok: String? = nil, header: LoomAskRegion? = nil, for window: PlatformWindow) -> Signal<Bool, NoError> {
        Signal { sub in ask(text, title: title, ok: ok, question: LoomQuestion(header: header), for: window) { sub.putNext($0.ok); sub.putCompletion() }; return EmptyDisposable }
    }
    public static func info(_ text: String, title: String? = "Telegram", ok: String? = nil, plain: Bool = false, palette: String? = nil, disclaimer: String? = nil, for window: PlatformWindow, closed: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        ask(text, title: title, ok: ok, single: true, plain: plain, palette: palette, disclaimer: disclaimer, for: window, reply: closed)
    }
    public static func notice(_ text: String, logOut: (() -> Void)?, for window: PlatformWindow, closed: @escaping () -> Void = {}) {
        guard let logOut else { return info(text, for: window) { _ in closed() } }
        ask(text, ok: translate(key: "EditAccount.Logout", []), cancel: translate(key: "Modal.Cancel", []), for: window) { answer in
            if answer.ok { logOut() }
            closed()
        }
    }
}

public func showProtectedCopyAlert(_ message: EngineRawMessage, for window: PlatformWindow) {
    if let peer = message.peers[message.id.peerId] {
        LoomAppUI.toast(message.paidContent != nil ? translate(key: "Context.CopyPaidMedia.Restricted", []) : protectedCopyText(peer), for: window)
    }
}
public func showProtectedCopyAlert(_ peer: EngineRawPeer, for window: PlatformWindow) { LoomAppUI.toast(protectedCopyText(peer), for: window) }
private func protectedCopyText(_ peer: EngineRawPeer) -> String {
    if peer.isGroup || peer.isSupergroup { return translate(key: "CopyRestricted.Group", []) }
    return translate(key: peer is TelegramUser ? "CopyRestricted.Chat" : "CopyRestricted.Channel", [])
}
