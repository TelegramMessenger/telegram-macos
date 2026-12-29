import Foundation
import Localization
import PlatformServices
import LoomCore
import Colors; import FoundationUtils
import LoomTelegram
import LoomUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

public struct ModalAlertData: Equatable {
    public struct LoomRegion {
        public var source: LoomScreenSource, state: [String: Value], height: ((CGFloat) -> CGFloat)?
        public var account: AnyObject?, libraries: LoomLibraries?, images: LoomImageSource?, media: LoomNativeControlFactory?, mediaMeasure: LoomNativeControlMeasure?, layers: LoomHostedLayerFactory?, hostText: LoomHostText?, onEvent: ((String, [Value]) -> Void)?
        public static func measuredHeight(source: LoomScreenSource, content: Value) -> (CGFloat) -> CGFloat {
            let evaluator = LoomDocumentEvaluator(id: source.id ?? "region", document: try? source.bundledDocument(), libraries: .standard, trust: .app)
            return { CGFloat(max(0, evaluator.value("measure", [content, .double(Double($0))], slot: "measuredHeight")?.asFiniteDouble ?? 0)) }
        }
        public init(source: LoomScreenSource, state: [String: Value] = [:], height: ((CGFloat) -> CGFloat)? = nil, account: AnyObject? = nil, libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, hostText: LoomHostText? = nil, onEvent: ((String, [Value]) -> Void)? = nil) {
            self.source = source; self.state = state; self.height = height; self.account = account; self.libraries = libraries; self.images = images; self.media = media; self.mediaMeasure = mediaMeasure; self.layers = layers; self.hostText = hostText; self.onEvent = onEvent
        }
        public init(source: LoomScreenSource, state: [String: Value] = [:], height: CGFloat, account: AnyObject? = nil, libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, layers: LoomHostedLayerFactory? = nil, hostText: LoomHostText? = nil, onEvent: ((String, [Value]) -> Void)? = nil) {
            self.init(source: source, state: state, height: { _ in height }, account: account, libraries: libraries, images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, hostText: hostText, onEvent: onEvent)
        }
    }
    public enum TableColor {
        case text, secondary, accent, red, fixed(PlatformColor)
        public var loomValue: String {
            switch self {
            case .text: return "text"; case .secondary: return "secondary"; case .accent: return "accent"; case .red: return "red"
            case let .fixed(c): let a = c.sRGB.argb; return ColorRef.rgba((a << 8) | (a >> 24)).string
            }
        }
    }
    public struct TableRow {
        public struct Badge { public let text: String, color: PlatformColor?; public init(text: String, color: PlatformColor?) { self.text = text; self.color = color } }
        public struct Icon { public let key: String, image: LoomPixelImage, accessibilityLabel: String; public init(key: String, image: LoomPixelImage, accessibilityLabel: String) { self.key = key; self.image = image; self.accessibilityLabel = accessibilityLabel } }
        public let title: String, value: String, valueColor: TableColor?, link: String?, badge: Badge?, titleLineLimit: Int?, valueLineLimit: Int?, icon: Icon?
        public init(title: String, value: String, valueColor: TableColor? = nil, link: String? = nil, badge: Badge? = nil, titleLineLimit: Int? = nil, valueLineLimit: Int? = nil, icon: Icon? = nil) {
            self.title = title; self.value = value; self.valueColor = valueColor; self.link = link; self.badge = badge; self.titleLineLimit = titleLineLimit; self.valueLineLimit = valueLineLimit; self.icon = icon
        }
    }
    public struct Header: IdentifiedEquatable {
        public struct OwnershipTransferPeers { public let context: any AccountContextProtocol, from: EnginePeer, to: EnginePeer; public init(context: any AccountContextProtocol, from: EnginePeer, to: EnginePeer) { self.context = context; self.from = from; self.to = to } }
        public enum Content { case ownershipTransfer(OwnershipTransferPeers), loom(LoomRegion) }
        public var id: AnyHashable; public let content: Content; public var equalityId: AnyHashable { id }
        public init(id: AnyHashable, context: any AccountContextProtocol, fromPeer: EnginePeer, toPeer: EnginePeer) { self.id = id; self.content = .ownershipTransfer(.init(context: context, from: fromPeer, to: toPeer)) }
        public init(id: AnyHashable, loom region: LoomRegion) { self.id = id; self.content = .loom(region) }
    }
    public struct Footer: IdentifiedEquatable {
        public enum Content { case loom(LoomRegion) }
        public var id: AnyHashable; public let content: Content; public var equalityId: AnyHashable { id }
        public init(id: AnyHashable, loom region: LoomRegion) { self.id = id; self.content = .loom(region) }
        public static func table(id: AnyHashable, rows: [TableRow], titleColor: TableColor? = nil, onEvent: ((String, [Value]) -> Void)? = nil) -> Footer {
            Footer(id: id, loom: LoomAlertsBackend.makeTableFooterRegion(rows: rows, titleColor: titleColor, onEvent: onEvent))
        }
    }
    public struct RichText: Equatable {
        public var text: String, marks: Value, markdown: Bool, emphasis: String, size: Double, link: ((String) -> Any?)?
        public init(text: String, marks: Value = .list([]), size: Double = 13, link: ((String) -> Any?)? = nil) { self.text = text; self.marks = marks; self.markdown = false; self.emphasis = "medium"; self.size = size; self.link = link }
        public init(markdown: String, emphasis: String = "medium", link: ((String) -> Any?)? = nil) { self.text = markdown; self.marks = .list([]); self.markdown = true; self.emphasis = emphasis; self.size = 13; self.link = link }
        public static func == (lhs: RichText, rhs: RichText) -> Bool { lhs.text == rhs.text && lhs.marks == rhs.marks && lhs.markdown == rhs.markdown && lhs.emphasis == rhs.emphasis && lhs.size == rhs.size }
        public var record: Value { .record(["text": .string(text), "marks": marks, "markdown": .bool(markdown), "emphasis": .string(emphasis), "size": .double(size)]) }
    }
    public struct Field: IdentifiedEquatable {
        public var id: AnyHashable, context: any AccountContextProtocol, placeholder: String, placeholderKey: String?, limit: Int, emoji: Bool, transforms: Bool, text: String, entities: Value, update: (String, Value) -> Void
        public var equalityId: AnyHashable { id }
        public init(id: AnyHashable, context: any AccountContextProtocol, placeholder: String, placeholderKey: String? = nil, limit: Int, emoji: Bool = false, transforms: Bool = false, text: String = "", entities: Value = .list([]), update: @escaping (String, Value) -> Void) {
            self.id = id; self.context = context; self.placeholder = placeholder; self.placeholderKey = placeholderKey; self.limit = limit; self.emoji = emoji; self.transforms = transforms; self.text = text; self.entities = entities; self.update = update
        }
    }
    public enum Mode: Equatable { case alert, confirm(text: String, isThird: Bool) }
    public struct Description: Equatable { public var string: String, onlyWhenEnabled: Bool; public init(string: String, onlyWhenEnabled: Bool) { self.string = string; self.onlyWhenEnabled = onlyWhenEnabled } }
    public struct Option: Equatable {
        public var string: String, isSelected: Bool, mandatory: Bool = false, uncheckEverything: Bool = false
        public init(string: String, isSelected: Bool, mandatory: Bool = false, uncheckEverything: Bool = false) { self.string = string; self.isSelected = isSelected; self.mandatory = mandatory; self.uncheckEverything = uncheckEverything }
    }
    public var title: String?, info: String, richInfo: RichText?, description: Description? = nil, ok: String = translate(key: "Modal.OK", []), options: [Option] = [], mode: Mode = .alert, disclaimer: String?
    public var header: Header?, footer: Footer?, footerField: Field?, footer1Field: Field?
    public var alignment: LoomTextAlignment = .center, width: CGFloat? = nil, showCloseButton: Bool = false, backgroundColor: PlatformColor?
    public var stacksButtons: Bool = false, usesExactWidePrimaryActionWidth: Bool = false, isDestructive: Bool = false, needsPress: Bool = false, fullHeader: Bool = false, footerBottomInset: CGFloat = 20
    public var hasClose: Bool { if showCloseButton { return true }; if case let .confirm(_, third) = mode { return third }; return false }
    public init(title: String? = nil, info: String, description: Description? = nil, ok: String = translate(key: "Modal.OK", []), options: [Option] = [], mode: Mode = .alert, disclaimer: String? = nil, header: Header? = nil, footer: Footer? = nil, alignment: LoomTextAlignment = .center, width: CGFloat? = nil, showCloseButton: Bool = false) {
        self.title = title; self.info = info; self.description = description; self.ok = ok; self.options = options; self.mode = mode; self.disclaimer = disclaimer; self.header = header; self.footer = footer; self.alignment = alignment; self.width = width; self.showCloseButton = showCloseButton
    }
}

public struct ModalAlertResult: Equatable {
    public var selected: [Int: Bool] = [:]
    public init(selected: [Int: Bool] = [:]) { self.selected = selected }
}

public struct ModalAlertRequest {
    public let data: ModalAlertData, presentation: TelegramPresentationTheme
    public let completion: (ModalAlertResult) -> Void, cancel: () -> Void
    public let onDeinit: (() -> Void)?, takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)?
}

public enum AlertsLoomScreens {
    public static var environment: (TelegramPresentationTheme) -> LoomUIEnvironment? = { InputDataUIHooks.loomEnvironment($0) }
    public static func startup(title: String, info: String, buttons: [String], theme: TelegramPresentationTheme, environment: LoomUIEnvironment, frame: CGRect, automaticallyUpdatesAppearance: Bool = true) -> LoomEmbeddedScreen? {
        let message: Value = ["title": .string(title), "info": .string(info), "infoColor": .string(theme.colors.darkGrayText.loomSRGBHex(uppercase: false)), "buttons": .list(buttons.map(Value.string))]
        return LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: .module), environment: environment, account: nil, frame: frame, state: ["m": message], automaticallyUpdatesAppearance: automaticallyUpdatesAppearance)
    }
    public static var makeAlert: (ModalAlertRequest) -> LoomScreenLibrary? = { ModalAlertHostBackend.Session($0) }
}

public func showModalAlert(for window: PlatformWindow, data: ModalAlertData, completion: @escaping (ModalAlertResult) -> Void, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil, presentation: TelegramPresentationTheme = theme, takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)? = nil) {
    _ = presentModalAlert(for: window, data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation, takeNewData: takeNewData)
}

@discardableResult
public func presentModalAlert(for window: PlatformWindow, data: ModalAlertData, completion: @escaping (ModalAlertResult) -> Void, cancel: @escaping () -> Void, onDeinit: (() -> Void)?, presentation: TelegramPresentationTheme, takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)?, style: LoomModalStyle = .alert) -> LoomScreenModal? {
    let presentation = presentation === theme ? LoomModals.look(over: window) ?? theme : presentation
    let request = ModalAlertRequest(data: data, presentation: presentation, completion: completion, cancel: cancel, onDeinit: onDeinit, takeNewData: takeNewData)
    guard let environment = AlertsLoomScreens.environment(presentation), let alert = AlertsLoomScreens.makeAlert(request) else { return nil }
    return LoomScreens.present("alerts.modal", environment: environment, for: window, native: ["alert": alert], style: style)
}

public func showDismissableModalAlert(for window: PlatformWindow, data: ModalAlertData, presentation: TelegramPresentationTheme = theme, completion: @escaping (ModalAlertResult) -> Void = { _ in }, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil, style: LoomModalStyle = .alert) -> () -> Void {
    let controller = presentModalAlert(for: window, data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation, takeNewData: nil, style: style)
    return { [weak controller] in controller?.close() }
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
    public let button: String, checked: Bool, dismissed: Bool
    public var ok: Bool { button == "ok" || button == "third" }
    public var third: Bool { button == "third" }
    public init(_ value: Value) {
        let r = recordFields(value)
        button = r["button"]?.text ?? "cancel"; checked = r["checked"]?.isTruthy ?? false; dismissed = r["dismissed"]?.isTruthy ?? false
    }
}

public enum LoomAsk {
    public static var palettes: [String: () -> TelegramPresentationTheme] = ["call": { darkAppearance }]
    public static var headerSources: [String: LoomScreenSource] = [:]
    public static let fieldLimit = 4_096, plainTextLimit = 16_384, plainTitleLimit = 256, plainDisclaimerLimit = 1_024, tableRowLimit = 32, headerHeightLimit: Double = 600
    public static var presentProvider: ((PlatformWindow, Value, String, LoomImageSource?, ModalAlertData.Header?, LoomAskHost?, (() -> Void)?, @escaping (Value) -> Void) -> Void)? = LoomAlertsBackend.presentAsk
    public static func registerHeader(_ source: LoomScreenSource) { if let id = source.id { headerSources[id] = source } }
    public static func answer(button: String, checked: Bool, dismissed: Bool = false, text: String? = nil) -> Value {
        var m: [String: Value] = ["button": .string(button), "ok": .bool(button == "ok" || button == "third"), "checked": .bool(checked), "dismissed": .bool(dismissed)]
        m["text"] = text.map(Value.string)
        return .record(LoomRecord(m))
    }
    public static func plain(_ text: String, limit: Int) -> (text: String, cut: Bool) {
        let bounded = text.unicodeScalars.prefix(limit * 8)
        let visible = String(String.UnicodeScalarView(bounded.filter { switch $0.value { case 0x09, 0x0A: return true; case 0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069, 0xFFF9...0xFFFB: return false; default: return true } }))
        guard visible.count > limit || bounded.count < text.unicodeScalars.count else { return (visible, false) }
        return (String(visible.prefix(limit)), true)
    }
    public static func plainBounded(_ text: String, limit: Int) -> String { let p = plain(text, limit: limit); return p.cut ? p.text + "…" : p.text }
    private static func hexColor(_ v: Value?) -> PlatformColor? { guard let t = nonEmpty(v), t.hasPrefix("#"), t.utf8.count == 7, let rgb = UInt32(t.dropFirst(), radix: 16) else { return nil }; return PlatformColor(rgb: rgb) }
    private static func tableColor(_ v: Value?) -> ModalAlertData.TableColor? {
        switch nonEmpty(v) { case "text": return .text; case "secondary": return .secondary; case "accent": return .accent; case "red": return .red; default: return hexColor(v).map { .fixed($0) } }
    }
    public static func data(_ spec: Value, appName: String, images: LoomImageSource?, host: LoomAskHost? = nil, typed: @escaping (String) -> Void = { _ in }) -> ModalAlertData {
        let s = recordFields(spec)
        let ok = nonEmpty(s["ok"]) ?? translate(key: "Alert.OK", []), cancel = nonEmpty(s["cancel"]) ?? translate(key: "Alert.Cancel", []), third = nonEmpty(s["third"])
        let option = third == nil ? nonEmpty(s["option"]) : nil, checked = s["checked"]?.isTruthy ?? false
        let mode: ModalAlertData.Mode = third.map { .confirm(text: $0, isThird: true) } ?? (s["single"]?.isTruthy == true ? .alert : .confirm(text: cancel, isThird: false))
        let avatarsHdr: ModalAlertData.Header? = (s["avatars"]?.asList).flatMap { names in
            guard names.count == 2 else { return nil }
            let list = names.map(\.text); guard list.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else { return nil }
            let compact = list.first == "badge:username"
            return ModalAlertData.Header(id: compact ? "ask.username" : "ask.avatars", loom: .init(source: .bundled(id: "alerts.ask_header", bundle: .module), state: ["avatars": .list(list.map(Value.string))], height: compact ? 55 : 75, images: images))
        } ?? nonEmpty(s["avatar"]).map { ModalAlertData.Header(id: "ask.avatar", loom: .init(source: .bundled(id: "alerts.ask_header", bundle: .module), state: ["avatar": .string($0)], height: 80, images: images)) }
        var data = ModalAlertData(title: nonEmpty(s["title"]) ?? (s["title"] == .null ? appName : nil), info: s["text"]?.text ?? "", ok: ok, options: option.map { [.init(string: $0, isSelected: checked)] } ?? [], mode: mode, disclaimer: nonEmpty(s["disclaimer"]), header: avatarsHdr)
        data.isDestructive = s["destructive"]?.isTruthy == true; data.fullHeader = s["fullHeader"]?.isTruthy == true; data.showCloseButton = s["closeButton"]?.isTruthy == true
        if let host, case let .record(hr)? = s["header"] {
            let hs = hr.dictionary
            if let screen = nonEmpty(hs["screen"]), screen.utf8.count <= 256,
               let src = LoomScreenRegistry.entry(screen, trust: host.trust)?.source ?? (host.trust.allows(.app) ? headerSources[screen] : nil),
               let h = hs["height"]?.asDouble, h.isFinite, h > 0, h <= headerHeightLimit {
                let ev = nonEmpty(hs["event"]), send = host.send
                data.header = ModalAlertData.Header(id: "header", loom: .init(source: src, state: recordFields(hs["state"]), height: CGFloat(h), account: host.account, images: host.images, layers: host.layers, onEvent: ev.map { e in { send(e, [.string($0), .list($1)]) } }))
            }
        }
        if case let .list(items)? = s["table"], !items.isEmpty {
            let rows = items.prefix(tableRowLimit).map { item -> ModalAlertData.TableRow in
                let r = recordFields(item)
                let badge = nonEmpty(r["badge"]).map { ModalAlertData.TableRow.Badge(text: plainBounded($0, limit: plainTitleLimit), color: hexColor(r["badgeColor"])) }
                let ll: (Value?) -> Int? = { ($0?.asInt).flatMap { $0 > 0 ? min($0, 100) : nil } }
                return .init(title: plainBounded(r["title"]?.text ?? "", limit: plainTitleLimit), value: plainBounded(r["value"]?.text ?? "", limit: plainDisclaimerLimit), valueColor: tableColor(r["valueColor"]), badge: badge, titleLineLimit: ll(r["titleLines"]), valueLineLimit: ll(r["valueLines"]))
            }
            data.footer = .table(id: "footer", rows: Array(rows), titleColor: tableColor(s["tableTitleColor"]))
        }
        if case let .record(fs)? = s["field"], let context = host?.account as? any AccountContextProtocol {
            let lim = min(max(fs["limit"]?.asInt ?? fieldLimit, 1), fieldLimit)
            data.footerField = .init(id: "ask.field", context: context, placeholder: plainBounded(fs["placeholder"]?.text ?? "", limit: plainTitleLimit), limit: lim, text: String((fs["text"]?.text ?? "").prefix(lim))) { v, _ in typed(v) }
        }
        if s["plain"]?.isTruthy == true {
            let runs: [(String, Bool)] = if case let .list(items)? = s["text"] { items.map { if case let .record(r) = $0 { (r["text"]?.text ?? "", r["bold"]?.isTruthy == true) } else { ($0.text, false) } } } else { [(s["text"]?.text ?? "", false)] }
            var text = ""; var marks: [Value] = []; var rem = plainTextLimit
            for (t, bold) in runs where rem > 0 {
                let p = plain(t, limit: rem); rem -= p.text.count; let shown = p.cut ? p.text + "…" : p.text; let off = text.utf16.count; text += shown
                if bold, !shown.isEmpty { marks.append(.record(LoomRecord(["type": .string("medium"), "offset": .int(off), "length": .int(shown.utf16.count)]))) }
                if p.cut { rem = 0 }
            }
            data.info = ""; data.richInfo = .init(text: text, marks: .list(marks))
            data.title = data.title.map { plain($0, limit: plainTitleLimit).text }
            data.disclaimer = data.disclaimer.map { plainBounded($0, limit: plainDisclaimerLimit) }
        }
        return data
    }
    public static func present(for window: PlatformWindow, spec: Value, appName: String, images: LoomImageSource?, header: ModalAlertData.Header? = nil, host: LoomAskHost? = nil, closed: (() -> Void)? = nil, reply: @escaping (Value) -> Void) {
        presentProvider?(window, spec, appName, images, header, host, closed, reply)
    }
    public static func update(owner: AnyObject, spec: Value) { LoomAlertsBackend.updateAsk(owner: owner, spec: spec) }
    public static func anchor(_ id: String, owner: AnyObject) -> (view: LoomView, rect: NSRect)? { LoomAlertsBackend.anchorAsk(id: id, owner: owner) }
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
    public static func ask(_ text: String, title: String? = "Telegram", ok: String? = nil, cancel: String? = nil, third: String? = nil, option: String? = nil, checked: Bool = false, destructive: Bool = false, single: Bool = false, plain: Bool = false, palette: String? = nil, disclaimer: String? = nil, fullHeader: Bool = false, transfer: ModalAlertData.Header.OwnershipTransferPeers? = nil, header: ModalAlertData.Header? = nil, for window: PlatformWindow, closed: (() -> Void)? = nil, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        let req = spec(.string(text), title: title, ok: ok, cancel: cancel, third: third, option: option, checked: checked, destructive: destructive, single: single, plain: plain, palette: palette, disclaimer: disclaimer, fullHeader: fullHeader)
        let hdr = header ?? transfer.map { ModalAlertData.Header(id: "avatar_header", context: $0.context, fromPeer: $0.from, toPeer: $0.to) }
        LoomAsk.present(for: window, spec: req, appName: "Telegram", images: nil, header: hdr, closed: closed) { reply(LoomAskAnswer($0)) }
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
    public static func confirmed(_ text: String, title: String? = "Telegram", ok: String? = nil, header: ModalAlertData.Header? = nil, for window: PlatformWindow) -> Signal<Bool, NoError> {
        Signal { sub in ask(text, title: title, ok: ok, header: header, for: window) { sub.putNext($0.ok); sub.putCompletion() }; return EmptyDisposable }
    }
    public static func info(_ text: String, title: String? = "Telegram", ok: String? = nil, plain: Bool = false, palette: String? = nil, disclaimer: String? = nil, for window: PlatformWindow, closed: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        ask(text, title: title, ok: ok ?? translate(key: "Modal.OK", []), single: true, plain: plain, palette: palette, disclaimer: disclaimer, for: window, reply: closed)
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
