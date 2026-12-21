import Cocoa
import ColorPalette
import Foundation
import InputDataUI
import LoomAppKit
import LoomCore
import Colors; import FoundationUtils
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings

private func recordDict(_ value: Value?) -> [String: Value] { if case let .record(r)? = value { return r.dictionary }; return [:] }

public enum LoomAlertsBackend {
    public static func install() {
        AlertsLoomScreens.registerProvider = registerScreens
        ModalAlertData.Footer.tableRegionProvider = makeTableFooterRegion
        LoomToast.presentProvider = presentToast
        LoomToast.presentSuccessProvider = presentSuccessToast
        LoomAsk.presentProvider = presentAsk
        LoomAsk.updateProvider = updateAsk
        LoomAsk.anchorProvider = anchorAsk
        registerScreens()
    }

    private static func registerScreens() {
        LoomScreenRegistry.register("alerts.progress_modal", bundle: AlertsLoomScreens.loomBundle)
        LoomScreenRegistry.registerScreen("alerts.modal", bundle: AlertsLoomScreens.loomBundle) { _, arguments in
            guard let data = arguments.native("data", as: ModalAlertData.self) else { return nil }
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) ?? theme
            let layout = arguments.native("layout", as: ModalAlertData.Layout.self)
            let takeNewData = arguments.native("takeNewData", as: ((@escaping (ModalAlertData) -> Void) -> Void).self)
            let onDeinit = arguments.native("onDeinit", as: (() -> Void).self)
            let completion = arguments.native("completion", as: ((ModalAlertResult) -> Void).self) ?? { _ in }
            let cancel = arguments.native("cancel", as: (() -> Void).self) ?? {}
            let screen = ModalAlertHostBackend.make(data: data, presentation: presentation, layout: layout, takeNewData: takeNewData, onDeinit: onDeinit)
            return LoomScreenConfiguration(
                account: screen.account, title: data.title ?? "", state: screen.state, libraries: screen.libraries,
                media: screen.media, mediaMeasure: screen.mediaMeasure, images: screen.images, presentation: screen.chromePresentation,
                meta: screen.meta, onResult: { ModalAlertHostBackend.deliverResult($0, field: screen.field(), completion: completion, cancel: cancel) },
                onClose: screen.onClose,
                configure: { if let target = ($0 as? LoomScreenModal)?.screen ?? ($0 as? LoomScreenController) { screen.configureController(target) } },
                configureView: screen.configureView
            )
        }
        if LoomScreenRegistry.entry("alerts.toast") == nil {
            LoomScreenRegistry.registerScreen("alerts.toast", bundle: AlertsLoomScreens.loomBundle) { _, arguments in
                let callback = arguments.native("callback", as: ((String) -> Void).self)
                let icon = arguments.native("icon", as: ToastIconSource.self)
                let libraries = LoomLibraries([LoomTelegramLibraries.library("toast")])
                libraries.implementAction("toast.invoke") { args, _ in callback?(args.first?.text ?? "") }
                return LoomScreenConfiguration(libraries: libraries, images: icon)
            }
        }
    }

    private final class OpenAsk {
        static var open: [OpenAsk] = []
        let host: LoomAskHost, images: LoomImageSource?, appName: String
        var update: ((ModalAlertData) -> Void)?
        weak var controller: LoomScreenModal?
        init(host: LoomAskHost, images: LoomImageSource?, appName: String) { self.host = host; self.images = images; self.appName = appName; Self.open.append(self) }
        func close() { update = nil; Self.open.removeAll { $0 === self || $0.host.owner == nil } }
    }

    private static func presentAsk(window: Window, spec: Value, appName: String, images: LoomImageSource?, header: ModalAlertData.Header?, host: LoomAskHost?, closed: (() -> Void)?, reply: @escaping (Value) -> Void) {
        var typed: String?
        var request = LoomAsk.data(spec, appName: appName, images: images, host: host, typed: { typed = $0 })
        if let header { request.header = header }
        let initialText = request.footerField?.text
        let text: () -> String? = { initialText.map { typed ?? $0 } }
        let sf = recordDict(spec)
        let hasThird = sf["third"].flatMap { $0 == .null || $0.text.isEmpty ? nil : $0.text } != nil
        let open = host.map { OpenAsk(host: $0, images: images, appName: appName) }
        var replied = false
        let once: (Value) -> Void = { v in open?.close(); guard !replied else { return }; replied = true; reply(v) }
        let palName = sf["palette"].flatMap { $0 == .null || $0.text.isEmpty ? nil : $0.text }
        let palette = palName.flatMap { LoomAsk.palettes[$0]?() } ?? theme
        let controller = presentModalAlert(for: window, data: request, completion: { result in
            let picked = result.selected[0] == true
            once(LoomAsk.answer(button: hasThird && picked ? "third" : "ok", checked: !hasThird && picked, text: text()))
        }, cancel: { once(LoomAsk.answer(button: "cancel", checked: false, text: text())) }, onDeinit: {
            once(LoomAsk.answer(button: "cancel", checked: false, dismissed: true, text: text())); closed?()
        }, presentation: palette, takeNewData: open.map { o in { o.update = $0 } })
        if controller == nil { open?.close() }
        open?.controller = controller
    }

    private static func updateAsk(owner: AnyObject, spec: Value) {
        guard let open = OpenAsk.open.last(where: { $0.host.owner === owner }), let update = open.update else { return }
        update(LoomAsk.data(spec, appName: open.appName, images: open.images, host: open.host))
    }

    private static func anchorAsk(id: String, owner: AnyObject) -> (view: LoomView, rect: NSRect)? {
        guard !id.isEmpty, let modal = OpenAsk.open.last(where: { $0.host.owner === owner })?.controller, let root = modal.screen.loomView else { return nil }
        func find(_ view: LoomView) -> (view: LoomView, rect: NSRect)? {
            if let el = view.element(id: id) { return (view, view.rect(of: el)) }
            var found: (view: LoomView, rect: NSRect)?
            view.runtime.root.forEachDescendant { el in guard found == nil, let nested = view.nativeView(for: el) as? LoomView else { return }; found = find(nested) }
            return found
        }
        return find(root)
    }

    private final class ToastIconSource: LoomImageSource {
        private let icon: CGImage
        init(icon: CGImage) { self.icon = icon }
        func handles(_ name: String) -> Bool { name == "toast:icon" }
        func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name == "toast:icon" else { return nil }; update(icon, false); return nil
        }
    }

    private final class NoticeModal: LoomScreenModal {
        private let bordered: Bool
        init(_ screen: LoomScreenController, size: NSSize, bordered: Bool) { self.bordered = bordered; super.init(screen, size: size) }
        override var background: NSColor { .clear }
        override var containerBackground: NSColor { .clear }
        override var contentBelowBackground: Bool { true }
        override var hasBorder: Bool { bordered }
        override var redirectMouseAfterClosing: Bool { true }
        override var shouldCloseAllTheSameModals: Bool { true }
        override var responderPriority: HandlerPriority { .modal }
        override var canBecomeResponder: Bool { false }
        override func firstResponder() -> NSResponder? { nil }
        override func becomeFirstResponder() -> Bool? { nil }
        override func returnKeyAction() -> KeyHandlerResult { .rejected }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            view.layer?.masksToBounds = false; screen.view.clipsToBounds = false; screen.view.layer?.masksToBounds = false
            screen.loomView?.clipsToBounds = false; screen.loomView?.layer?.masksToBounds = false
        }
    }

    private static func presentNotice(_ controller: LoomScreenController, size: NSSize, for window: Window, closable: Bool, appear: LoomModalView.Appear = .scaleCenter) -> LoomModalView? {
        controller.loadViewIfNeeded(NSRect(origin: .zero, size: size))
        controller.view.autoresizingMask = []; controller.view.layer?.masksToBounds = false; controller.loomView?.layer?.masksToBounds = false
        guard let notice = LoomModalView.present(controller.view, size: size, for: window, style: .init(dim: nil, closable: closable, shadow: false), appear: appear, options: [.contentBelowBackground, .redirectMouseAfterClosing]) else { return nil }
        var held: LoomScreenController? = controller
        notice.onDisappear = { let c = held; held = nil; c?.didRemovedFromStack() }
        return notice
    }

    private static func presentToast(_ request: ToastRequest, for window: Window) -> (() -> Void)? {
        if LoomScreenRegistry.entry("alerts.toast") == nil { registerScreens() }
        let target = LoomModalView.windowRedirect?(window) as? Window ?? window
        let sizeInWindow = LoomSkinHost.token("toastMeasureInWindow", screen: "alerts.toast") == 1
        let maxSize = sizeInWindow ? target.frame.size : (LoomModalView.parentViewRedirect?(target)?.frame.size ?? target.frame.size)
        var state: [String: Value] = [
            "timing": LoomSkinHost.toast(screen: "alerts.toast").record, "kind": .string("text"), "text": .string(request.text),
            "title": .string(request.title ?? ""), "button": .string(request.button ?? ""), "seconds": .double(request.seconds ?? 0),
            "forceDark": .bool(request.forceDark), "hasCallback": .bool(request.callback != nil), "maxWidth": .double(Double(maxSize.width))
        ]
        if request.forceDark {
            state["chrome"] = .record(LoomRecord(["isDark": .bool(darkPalette.isDark), "forceDark": .bool(true), "tint": .string(darkPalette.background.loomSRGBHex), "rim": .string(darkPalette.text.withAlphaComponent(0.12).loomSRGBHex), "shadowColor": .string(darkPalette.text.loomSRGBHex), "hairline": .double(Double(System.pixel))]))
        }
        let pres = (request.theme as? TelegramPresentationTheme) ?? theme
        weak var modal: NoticeModal?
        guard let env = InputDataUIHooks.shared.loomEnvironment(pres),
              let controller = LoomScreens.controller("alerts.toast", environment: env, state: state, native: request.callback.map { ["callback": $0] } ?? [:], onResult: { _ in modal?.close() }, onClose: request.closed) as? LoomScreenController else {
            request.closed?(); return nil
        }
        controller.loadViewIfNeeded(NSRect(origin: .zero, size: maxSize))
        guard let view = controller.loomView else { request.closed?(); return nil }
        controller.viewDidResized(maxSize); view.updateNow()
        let bounds = view.element(id: "toast").map { view.rect(of: $0) } ?? .zero
        let measured = bounds.isEmpty ? view.layoutEngine.size(view.runtime.root, maxSize) : bounds.size
        let size = NSMakeSize(ceil(measured.width), ceil(measured.height))
        controller.view.setFrameSize(size)
        let notice = NoticeModal(controller, size: size, bordered: true); modal = notice
        LoomScreens.present(notice, for: window, style: (LoomSkinHost.toast(screen: "alerts.toast").fadeIn > 0 ? LoomModalStyle.fade : .alert).overlaid)
        return { [weak notice] in notice?.close() }
    }

    private static func presentSuccessToast(for window: Window, icon: CGImage, seconds: Double) -> (() -> Void)? {
        if LoomScreenRegistry.entry("alerts.toast") == nil { registerScreens() }
        let timing = LoomSkinHost.toast(screen: "alerts.toast")
        let state: [String: Value] = ["timing": timing.record, "kind": .string("success"), "seconds": .double(seconds), "icon": .record(LoomRecord(["name": .string("toast:icon"), "width": .double(Double(icon.backingSize.width)), "height": .double(Double(icon.backingSize.height))]))]
        weak var shown: LoomModalView?
        guard let env = InputDataUIHooks.shared.loomEnvironment(theme),
              let controller = LoomScreens.controller("alerts.toast", environment: env, state: state, native: ["icon": ToastIconSource(icon: icon)], onResult: { _ in shown?.close() }) as? LoomScreenController,
              let notice = presentNotice(controller, size: NSMakeSize(80, 80), for: window, closable: true, appear: timing.fadeIn > 0 ? .alpha : .scaleCenter) else { return nil }
        shown = notice
        return { [weak notice] in notice?.close() }
    }

    private final class TableIcons: LoomImageSource {
        let images: [String: CGImage]
        init(_ images: [String: CGImage]) { self.images = images }
        func handles(_ name: String) -> Bool { images[name] != nil }
        func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { update(images[name], false); return nil }
    }

    private static func makeTableFooterRegion(rows: [ModalAlertData.TableRow], titleColor: ModalAlertData.TableColor?, onEvent: ((String, [Value]) -> Void)?) -> ModalAlertData.LoomRegion {
        var icons: [String: CGImage] = [:]
        let records = rows.map { row -> Value in
            var iconName = ""
            if let icon = row.icon { iconName = "tableFooterIcon:\(icon.key)"; icons[iconName] = icon.image }
            return .record(["title": .string(row.title), "titleLines": .int(row.titleLineLimit ?? 0), "value": .string(row.value), "color": row.valueColor.map { .string($0.loomValue) } ?? .null, "link": row.link.map(Value.string) ?? .null, "valueLines": .int(row.valueLineLimit ?? 0), "badge": row.badge.map { .string($0.text) } ?? .null, "badgeColor": row.badge?.color.map { .string(ModalAlertData.TableColor.fixed($0).loomValue) } ?? .null, "icon": .string(iconName), "iconLabel": .string(row.icon?.accessibilityLabel ?? "")])
        }
        let source = LoomScreenSource.bundled(id: "alerts.table_footer", bundle: AlertsLoomScreens.loomBundle)
        let runtime = (try? source.bundledDocument()).map { LoomRuntime(document: $0, trust: .app) }
        runtime?.handle("prepare", [.list(records), titleColor.map { .string($0.loomValue) } ?? .null])
        return ModalAlertData.LoomRegion(source: source, state: ["table": runtime?.value(of: "table") ?? .null], height: { proposed in
            runtime?.handle("measure", [.double(Double(proposed))]); return CGFloat(runtime?.value(of: "measuredHeight")?.asDouble ?? 0)
        }, images: icons.isEmpty ? nil : TableIcons(icons), onEvent: onEvent)
    }

    public static func installProgressModal() {
        LoomSpinnerBinding.presentToast = { window, cancellable, cancel in
            guard let window = window as? Window else { return nil }
            if LoomScreenRegistry.entry("alerts.progress_modal") == nil { registerScreens() }
            var disposed = false, closed = false
            func cancelOnce() { guard cancellable, !disposed else { return }; disposed = true; cancel() }
            var closeModal: () -> Void = {}
            let data: Value = .record(["mode": .string("pending"), "cancellable": .bool(cancellable), "hairline": .double(Double(System.pixel))])
            guard let env = InputDataUIHooks.shared.loomEnvironment(theme),
                  let controller = LoomScreens.controller("alerts.progress_modal", environment: env, state: ["data": data], onResult: { r in if r == .string("cancel") { cancelOnce() }; closed = true; closeModal() }) as? LoomScreenController else { return nil }
            controller.onClose = { if !closed { closed = true; cancelOnce() } }
            guard let notice = presentNotice(controller, size: NSMakeSize(44, 44), for: window, closable: false) else { return nil }
            closeModal = { [weak notice] in notice?.close() }
            return { [weak controller, weak notice] in closed = true; if let controller, controller.handle("dismiss") { return }; notice?.close() }
        }
    }
}

public func installProgressModalLoom() { LoomAlertsBackend.installProgressModal() }

public enum LoomToastCall {
    private static func nonEmpty(_ v: Value?) -> String? { guard let v, v != .null else { return nil }; let t = v.text; return t.isEmpty ? nil : t }
    public static func request(_ args: [Value], _ call: LoomCall) -> ToastRequest {
        let opts = recordDict(args.count > 2 ? args[2] : nil)
        let event = nonEmpty(opts["event"]), tap = nonEmpty(opts["tap"]), link = nonEmpty(opts["link"]), button = nonEmpty(opts["button"])
        let arguments = opts["value"].map { [$0] } ?? []
        let answer: ((Value) -> Void)? = {
            guard opts["answer"]?.isTruthy == true, let owner = (call.origin as? LoomView).flatMap(LoomScreenController.owner(of:)) else { return nil }
            weak var screen = owner; var answered = false
            return { v in guard !answered else { return }; answered = true; guard let screen, screen.view.window != nil else { return }; screen.finish(v) }
        }()
        let callback: ((String) -> Void)? = event == nil && tap == nil && link == nil && (answer == nil || button == nil) ? nil : { value in
            if value == "action", let event { call.send(event, arguments) }
            else if !value.isEmpty, value != "action", let link { call.send(link, [.string(value)]) }
            else if value != "action", let tap { call.send(tap, arguments) }
            answer?(.string(value))
        }
        return ToastRequest(text: args.first?.text ?? "", title: nonEmpty(args.count > 1 ? args[1] : nil), button: button, seconds: opts["seconds"]?.asDouble, forceDark: opts["dark"]?.isTruthy == true, callback: callback, closed: answer.map { a in { a(.null) } })
    }
}

public enum LoomTooltipCall {
    private static func nonEmpty(_ v: Value?) -> String? { guard let v, v != .null else { return nil }; let t = v.text; return t.isEmpty ? nil : t }
    public static func show(at anchor: InteractionContentAnchor.Region, text: String, options: Value = .null, call: LoomCall? = nil) {
        let values = recordDict(options)
        let linkEvent = nonEmpty(values["link"]), width = CGFloat(min(max(values["width"]?.asDouble ?? 350, 40), 600)), seconds = min(max(values["seconds"]?.asDouble ?? 3.0, 0.5), 30)
        let alignment: NSTextAlignment = values["alignment"]?.asString == "left" ? .left : (values["alignment"]?.asString == "right" ? .right : .center)
        let event = nonEmpty(values["event"])
        let button: (String, () -> Void)? = nonEmpty(values["button"]).map { t in (t, { if let event { call?.send(event, []) } }) }
        let r: NSRect? = {
            let d = recordDict(values["rect"])
            guard let x = d["x"]?.asDouble, let y = d["y"]?.asDouble, let w = d["width"]?.asDouble, let h = d["height"]?.asDouble, [x, y, w, h].allSatisfy({ $0.isFinite && abs($0) <= 10_000 }), w >= 0, h >= 0 else { return nil }
            return NSMakeRect(CGFloat(x), CGFloat(y), CGFloat(w), CGFloat(h))
        }()
        let target = r.map { InteractionContentAnchor.Region(view: anchor.view, rect: $0) } ?? anchor
        LoomTooltip.show(at: target, text: text, markdown: linkEvent != nil, openLink: { link in
            guard let linkEvent, let url = link as? String, !url.isEmpty, url.utf8.count <= 2048 else { return }
            call?.send(linkEvent, [.string(url)])
        }, button: button, maxWidth: width, timeout: seconds, alignment: alignment)
    }
}

private enum ModalAlertHostBackend {
    enum Slot: String { case header, footer, footer1 }
    struct Screen {
        let state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory, images: LoomImageSource, mediaMeasure: LoomNativeControlMeasure, meta: [String: Value]
        let account: AnyObject?, chromePresentation: TelegramPresentationTheme?, field: () -> ModalAlertData.Field?
        let configureView: (LoomView) -> Void, configureController: (LoomScreenController) -> Void, onClose: () -> Void
    }
    static var supportsField: Bool { (try? LoomScreenSource.bundled(id: "alerts.modal", bundle: AlertsLoomScreens.loomBundle).bundledDocument())?.meta["richField"]?.isTruthy == true }

    final class OwnershipTransferImages: LoomImageSource {
        private var account: ObjectIdentifier?, avatars: (any LoomPeerAvatarSource)?
        func record(_ header: ModalAlertData.Header.Content?) -> Value {
            guard case let .ownershipTransfer(peers)? = header else { account = nil; avatars = nil; return .null }
            let id = ObjectIdentifier(peers.context.account)
            if id != account { account = id; avatars = LoomPeerAvatars.make(account: peers.context.account, placeholderFont: { _ in .avatar(15) }) }
            avatars?.replacePeers([peers.from, peers.to])
            return .record(["from": peerRecord(peers.from), "to": peerRecord(peers.to)])
        }
        private func peerRecord(_ peer: Peer) -> Value {
            var fields = LoomPeerRecord.name(peer) ?? LoomRecord(); fields["image"] = .string(LoomPeerAvatars.name(peer.id))
            if let f = peer as? TelegramFilterCategory { fields["title"] = f.displayTitle.map(Value.string) }
            else if let r = peer as? TelegramStoryRepostPeerObject { fields["title"] = r.displayTitle.map(Value.string); fields["repost"] = .bool(true) }
            return .record(fields)
        }
        func handles(_ name: String) -> Bool { avatars?.handles(name) ?? false }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { avatars?.loadImage(name, size: size, scale: scale, update: update) }
    }

    final class RegionHost {
        let screen: LoomEmbeddedScreen, control: LoomDocumentModalView.HostedControl
        private var appliedState: [String: Value], hadMedia: Bool, hadMediaMeasure: Bool, hadLayers: Bool
        init?(session: Session, region: ModalAlertData.LoomRegion, size: CGSize) {
            guard size.width > 0, let env = InputDataUIHooks.shared.loomEnvironment(session.currentPresentation),
                  let screen = LoomEmbeddedScreen(region.source, environment: env, account: region.account, frame: CGRect(origin: .zero, size: size), state: region.state, libraries: region.libraries, images: region.images, media: region.media, mediaMeasure: region.mediaMeasure, layers: region.layers, automaticallyUpdatesAppearance: session.fixedPresentation == nil, rendersInitially: false, hostTextRegistry: region.hostText) else { return nil }
            if let fixed = session.fixedPresentation { screen.presentationOverride = fixed }
            screen.view.backgroundToken = "clear"; screen.view.acceptsFocus = false; screen.view.shapesOffMain = false; screen.onEvent = region.onEvent
            self.screen = screen; self.control = LoomDocumentModalView.HostedControl(view: screen.view)
            appliedState = region.state; hadMedia = region.media != nil; hadMediaMeasure = region.mediaMeasure != nil; hadLayers = region.layers != nil
        }
        func fittingHeight(width: CGFloat) -> CGFloat {
            let v = screen.view; if let slot = screen.document.meta["widthState"]?.asString { v.runtime.set(slot, .int(Int(width))) }
            _ = v.runtime.flush(); return v.layoutEngine.size(v.runtime.root, CGSize(width: width, height: .infinity)).height
        }
        func apply(_ region: ModalAlertData.LoomRegion) {
            var dirty = false; let ctx = region.account as? LoomUIContextProviding, imgs = region.images ?? ctx?.loomImages
            if screen.view.images !== imgs { screen.view.images = imgs; dirty = true }
            if let m = region.media { let am = ctx?.loomMedia; screen.view.media = { m($0, $1) ?? am?($0, $1) }; hadMedia = true; dirty = true }
            else if hadMedia { screen.view.media = ctx?.loomMedia; hadMedia = false; dirty = true }
            if region.mediaMeasure != nil || hadMediaMeasure { screen.view.mediaMeasure = region.mediaMeasure; hadMediaMeasure = region.mediaMeasure != nil; dirty = true }
            if region.layers != nil || hadLayers { screen.view.hostedLayers = region.layers; hadLayers = region.layers != nil; dirty = true }
            for k in appliedState.keys where region.state[k] == nil { screen.view.runtime.set(k, .null); dirty = true }
            for (k, v) in region.state where appliedState[k] != v { screen.view.runtime.set(k, v); dirty = true }
            appliedState = region.state; screen.onEvent = region.onEvent; if dirty { screen.view.updateNow() }
        }
    }

    final class Regions {
        private var mounted: [Slot: RegionHost] = [:], pending: [Slot: RegionHost] = [:]
        func measure(_ session: Session, slot: Slot, width: CGFloat) -> CGSize? {
            guard width > 0, width < CGFloat(Int.max), let region = session.region(for: slot) else { return nil }
            if let h = region.height { return CGSize(width: width, height: h(width)) }
            let host = mounted[slot] ?? pending[slot] ?? { guard let c = RegionHost(session: session, region: region, size: CGSize(width: width, height: 0)) else { return nil }; pending[slot] = c; return c }()
            return host.map { CGSize(width: width, height: $0.fittingHeight(width: width)) }
        }
        func mount(_ session: Session, slot: Slot, size: CGSize) -> LoomNativeControl? {
            guard let region = session.region(for: slot), let host = pending.removeValue(forKey: slot) ?? RegionHost(session: session, region: region, size: size) else { return nil }
            mounted[slot] = host; host.screen.view.updateNow(); return host.control
        }
        func update(_ slot: Slot, region: ModalAlertData.LoomRegion?) {
            if let region { (mounted[slot] ?? pending[slot])?.apply(region) } else { mounted[slot] = nil; pending[slot] = nil }
        }
    }

    final class Session {
        var data: ModalAlertData, revision = 1, headerRevision = 0, footerRevision = 0, footer1Revision = 0, fieldRevision = 0
        let fixedPresentation: TelegramPresentationTheme?, layout: ModalAlertData.Layout?, ownershipTransfer = OwnershipTransferImages()
        lazy var supportsField: Bool = ModalAlertHostBackend.supportsField
        weak var loomView: LoomView?, controller: LoomScreenController?
        var regions = Regions()
        private let appearanceDisposable = MetaDisposable()
        private var onDeinit: (() -> Void)?, isClosed = false
        var currentPresentation: TelegramPresentationTheme { fixedPresentation ?? theme }
        var chromePresentation: TelegramPresentationTheme? { layout?.usesFullHeaderInset == true ? fixedPresentation : nil }
        var showsField: Bool { data.footer != nil && data.footer1Field != nil && supportsField }
        var shownField: ModalAlertData.Field? { data.footerField ?? (showsField ? data.footer1Field : nil) }

        init(data: ModalAlertData, presentation: TelegramPresentationTheme, layout: ModalAlertData.Layout?, onDeinit: (() -> Void)?) {
            self.data = data; self.fixedPresentation = layout?.usesFullHeaderInset == true || presentation !== theme ? presentation : nil; self.layout = layout; self.onDeinit = onDeinit
        }
        deinit { finish() }
        func attach(_ view: LoomView) { loomView = view; startAppearance() }
        func attach(_ controller: LoomScreenController) { self.controller = controller; startAppearance() }
        private func startAppearance() {
            guard fixedPresentation == nil else { return }
            var applied = appAppearance
            appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] a in guard a != applied else { return }; applied = a; self?.refreshTheme() }))
        }
        private func push(_ record: Value) { if let controller { controller.set("data", record) } else { loomView?.runtime.set("data", record) } }
        func finish() {
            guard !isClosed else { return }; isClosed = true; appearanceDisposable.dispose(); regions = Regions()
            let h = onDeinit; onDeinit = nil; h?()
        }
        func region(for slot: Slot) -> ModalAlertData.LoomRegion? {
            switch slot {
            case .header: if case let .loom(r)? = data.header?.content { return r }; return nil
            case .footer: if case let .loom(r)? = data.footer?.content { return r }; return nil
            case .footer1: if !rowKey(for: .footer1).isEmpty, case let .loom(r)? = data.footer1?.content { return r }; return nil
            }
        }
        func apply(_ updated: ModalAlertData) {
            guard !isClosed else { return }
            var prev: [Slot: String] = [:]
            for slot in [Slot.header, .footer, .footer1] where region(for: slot) != nil { prev[slot] = rowKey(for: slot) }
            if updated.header != data.header { headerRevision += 1 }
            if updated.footer != data.footer { footerRevision += 1 }
            if updated.footer1 != data.footer1 || (updated.footer == nil) != (data.footer == nil) { footer1Revision += 1 }
            if updated.footerField != data.footerField || updated.footer1Field != data.footer1Field { fieldRevision += 1 }
            data = updated; revision += 1
            var keys: Set<String> = []
            for slot in [Slot.header, .footer, .footer1] {
                let k = rowKey(for: slot), cur = prev[slot] == k ? region(for: slot) : nil
                regions.update(slot, region: cur); if cur != nil { keys.insert(k) }
            }
            push(makeRecord())
            if !keys.isEmpty { (controller?.loomView ?? loomView)?.invalidateMedia { keys.contains($0) } }
        }
        func refreshTheme() { guard !isClosed else { return }; push(makeRecord()) }
        func rowKey(for slot: Slot) -> String {
            switch slot {
            case .header: if case .loom? = data.header?.content { return "modalAlert:header:\(headerRevision)" }; return ""
            case .footer: return data.footer == nil ? "" : "modalAlert:footer:\(footerRevision)"
            case .footer1: return data.footer == nil || showsField ? "" : footer1MediaKey
            }
        }
        private var footer1MediaKey: String { data.footer1 == nil ? "" : "modalAlert:footer1:\(footer1Revision)" }
        func parseSlot(_ name: String) -> Slot? {
            guard name.hasPrefix("modalAlert:") else { return nil }
            let parts = name.split(separator: ":")
            guard parts.count == 3, let slot = Slot(rawValue: String(parts[1])), name == rowKey(for: slot) else { return nil }
            return slot
        }
        func resolveLink(_ target: String) -> Any? {
            if target.hasPrefix("md:") { return LinkHooks.shared.markdownLink(String(target.dropFirst(3))) }
            if target.hasPrefix("ext:") { return LinkHooks.shared.externalLink(String(target.dropFirst(4)), false) }
            if target.hasPrefix("rich:") { return Self.richLink(data.richInfo, String(target.dropFirst(5))) }
            if target.hasPrefix("note:") { return Self.richLink(data.footerNote?.text, String(target.dropFirst(5))) }
            return nil
        }
        private static func richLink(_ rich: ModalAlertData.RichText?, _ key: String) -> Any? { rich.flatMap { $0.link?(key) ?? ($0.markdown ? LinkHooks.shared.markdownLink(key) : nil) } }
        func makeRecord() -> Value {
            let colors = currentPresentation.colors
            let desc: Value = data.description.map { .record(["text": .string($0.string), "onlyWhenEnabled": .bool($0.onlyWhenEnabled)]) } ?? .null
            let opts: [Value] = data.options.map { .record(["text": .string($0.string), "selected": .bool($0.isSelected), "mandatory": .bool($0.mandatory), "uncheckEverything": .bool($0.uncheckEverything)]) }
            var rec: [String: Value] = [
                "ready": .bool(true), "revision": .int(revision), "monochrome": .bool(colors.parent.isMonochrome), "dark": .bool(colors.isDark),
                "backgroundColor": data.backgroundColor.map { .string($0.loomSRGBHex(uppercase: false, fallback: "text")) } ?? .null,
                "destructive": .bool(data.isDestructive), "alignment": .int(data.alignment.rawValue), "usesFullHeaderInset": .bool(layout?.usesFullHeaderInset ?? false),
                "richInfo": data.richInfo?.record ?? .null, "info": .string(data.info),
                "darkGrayText": .string(colors.darkGrayText.loomSRGBHex(uppercase: false, fallback: "text")),
                "textColor": .string(colors.text.loomSRGBHex(uppercase: false, fallback: "text")),
                "accentColor": .string(colors.accent.loomSRGBHex(uppercase: false, fallback: "text")),
                "options": .list(opts), "description": desc, "disclaimer": data.disclaimer.map(Value.string) ?? .null,
                "headerKey": .string(rowKey(for: .header)), "ownershipTransfer": ownershipTransfer.record(data.header?.content),
                "footerKey": .string(rowKey(for: .footer)), "footer1Key": .string(footer1MediaKey),
                "footerBottomInset": .double(Double(data.footerBottomInset)), "ok": .string(data.ok), "title": data.title.map(Value.string) ?? .null,
                "hasClose": .bool(data.hasClose), "fixedWidth": data.width.map { .double(Double($0)) } ?? .null, "fieldRevision": .int(fieldRevision),
                "stacksButtons": .bool(data.stacksButtons), "exactWidePrimaryActionWidth": .bool(data.usesExactWidePrimaryActionWidth)
            ]
            if data.richInfo != nil || data.footerNote != nil {
                rec["monospacedCode"] = .string(colors.monospacedCode.loomSRGBHex(uppercase: false, fallback: "text"))
                rec["monospacedPre"] = .string(colors.monospacedPre.loomSRGBHex(uppercase: false, fallback: "text"))
            }
            if data.isDestructive { let red = colors.redUI; rec["destructiveTint"] = .string((red.blended(withFraction: 0.25, of: .black) ?? red).loomSRGBHex(uppercase: false, fallback: "text")) }
            if case let .confirm(text, third) = data.mode { rec["confirm"] = .record(["text": .string(text), "isThird": .bool(third)]) }
            if let note = data.footerNote { rec["footerNote"] = .record(["rich": note.text.record, "top": .double(note.top), "bottom": .double(note.bottom), "alignment": .int(note.alignment.rawValue)]) }
            rec["plainField"] = data.footerField.map(fieldRecord)
            if let rf = data.footer1Field { rec["supportsRichField"] = .bool(supportsField); rec["richField"] = fieldRecord(rf) }
            return .record(rec)
        }
        private func fieldRecord(_ f: ModalAlertData.Field) -> Value {
            var r: LoomRecord = ["placeholder": .string(f.placeholder), "limit": .int(f.limit), "emoji": .bool(f.emoji), "transforms": .bool(f.transforms), "text": .string(f.text), "entities": f.entities]
            r["placeholderKey"] = f.placeholderKey.map(Value.string)
            return .record(r)
        }
    }

    static func make(data: ModalAlertData, presentation: TelegramPresentationTheme, layout: ModalAlertData.Layout?, takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)?, onDeinit: (() -> Void)?) -> Screen {
        let session = Session(data: data, presentation: presentation, layout: layout, onDeinit: onDeinit)
        let libraries = LoomTelegramLibraries.requests { name, args, call in
            if name == "openLink", let t = args.first?.asString, let link = session.resolveLink(t) { LinkHooks.shared.globalLinkExecutor().processURL(link) }
            call.reply(.null)
        }
        libraries.linkValue = { [weak session] in session?.resolveLink($0) }
        takeNewData? { [weak session] u in if Thread.isMainThread { session?.apply(u) } else { DispatchQueue.main.async { session?.apply(u) } } }
        var meta: [String: Value] = [:]
        if let layout { meta["horizontalInset"] = .double(Double(layout.horizontalInset)) }
        return Screen(
            state: ["data": session.makeRecord()], libraries: libraries,
            media: { el, _ in session.parseSlot(el.style.image).flatMap { session.regions.mount(session, slot: $0, size: el.frame.size) } },
            images: session.ownershipTransfer,
            mediaMeasure: { el, w in session.parseSlot(el.style.image).flatMap { session.regions.measure(session, slot: $0, width: w) } },
            meta: meta, account: session.shownField?.context, chromePresentation: session.chromePresentation,
            field: { [weak session] in session?.shownField }, configureView: { session.attach($0) }, configureController: { session.attach($0) }, onClose: { session.finish() }
        )
    }

    static func deliverResult(_ value: Value, field: ModalAlertData.Field? = nil, completion: @escaping (ModalAlertResult) -> Void, cancel: @escaping () -> Void) {
        guard case let .record(fields) = value, let action = fields["action"]?.asString else { return }
        switch action {
        case "confirm":
            if let field, let text = fields["fieldText"]?.asString { field.update(text, fields["fieldEntities"] ?? .list([])) }
            var selected: [Int: Bool] = [:]
            if let list = fields["selected"]?.asList { for (i, item) in list.enumerated() { selected[i] = item.isTruthy } }
            completion(ModalAlertResult(selected: selected))
        case "third": completion(ModalAlertResult(selected: [0: true]))
        case "cancel": cancel()
        default: break
        }
    }
}

private final class StartupAlertWindow: NSWindow {
    var onReturn: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, (event.keyCode == 36 || event.keyCode == 76) { onReturn?(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

@discardableResult
public func runStartupAlert(title: String, info: String, buttons: [String], usesAppTheme: Bool = false, activates: Bool = true) -> Int {
    assert(Thread.isMainThread)
    let titles = Array(buttons.prefix(3))
    guard !titles.isEmpty else { assertionFailure("startup alert could not be presented"); return -1 }
    let pres = usesAppTheme ? theme : generateTheme(palette: Platform.current.application.effectiveAppearance == .dark ? darkPalette : dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13.0, wallpaper: ThemeWallpaper())
    guard let env = InputDataUIHooks.shared.loomEnvironment(pres) else { assertionFailure("startup alert could not be presented"); return -1 }
    let colors = pres.colors, width: CGFloat = 350
    let state: [String: Value] = ["m": .record(["title": .string(title), "info": .string(info), "infoColor": .string(colors.darkGrayText.loomSRGBHex(uppercase: false, fallback: "text")), "buttons": .list(titles.map(Value.string))])]
    guard let screen = LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: AlertsLoomScreens.loomBundle), environment: env, account: nil, frame: NSRect(x: 0, y: 0, width: width, height: 1000), state: state, automaticallyUpdatesAppearance: false) else { return -1 }
    let visH = Platform.current.screens.main?.visibleFrame.height ?? 800
    let height = min(max(screen.view.firstScroll()?.contentSize.height ?? 0, 120), max(visH - 80, 120))
    let window = StartupAlertWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.title = title; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false; window.isExcludedFromWindowsMenu = true; window.hidesOnDeactivate = false; window.appearance = colors.appearance; window.backgroundColor = colors.background
    for k in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(k)?.isHidden = true }
    window.contentView = screen.view; screen.view.frame = NSRect(x: 0, y: 0, width: width, height: height); screen.view.updateNow()
    var finished = false
    func finish(_ idx: Int) { guard !finished, idx >= 0, idx < titles.count else { return }; finished = true; Platform.current.application.stopModal(code: idx) }
    screen.onEvent = { name, args in if name == "press", let i = args.first?.asInt { finish(i) } }
    window.onReturn = { finish(0) }
    if activates { Platform.current.application.activate(ignoringOtherApps: true) }
    window.center()
    let resp = Platform.current.application.runModal(for: window)
    screen.onEvent = nil; window.onReturn = nil; window.close(); window.contentView = nil
    return resp >= 0 ? resp : -1
}
