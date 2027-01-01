import Colors
import Foundation
import LoomApp; import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

enum LoomAlertsBackend {
    private final class NoticeModal: LoomScreenModal {
        private let clickable: Bool
        init(_ screen: LoomScreenController, size: CGSize, clickable: Bool) { self.clickable = clickable; super.init(screen, size: size) }
        override var background: PlatformColor { .clear }
        override var containerBackground: PlatformColor { .clear }
        override var contentBelowBackground: Bool { true }
        override var redirectMouseAfterClosing: Bool { true }
        override var shouldCloseAllTheSameModals: Bool { true }
        override var responderPriority: HandlerPriority { .modal }
        override var canBecomeResponder: Bool { false }
        override func firstResponder() -> LoomFocusTarget? { nil }
        override func becomeFirstResponder() -> Bool? { nil }
        override func returnKeyAction() -> KeyHandlerResult { .rejected }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            for host: LoomPlatformView? in [view, screen.view, screen.platformView] { host?.layer?.masksToBounds = false }
            if !clickable { screen.platformView?.allowsHitTest = { _ in false }; (view as? LoomHostView)?.isEventLess = true }
        }
    }

    static func present(_ screen: LoomScreenController, element: String, for window: PlatformWindow, clickable: Bool = true, fades: Bool = false, isNotice: Bool = true) -> (() -> Void)? {
        guard let window = window as? HandlerWindow else { return nil }
        let target = LoomDocumentModal.windowRedirect?(window) ?? window
        let sizeInWindow = LoomSkinHost.token("toastMeasureInWindow", screen: "alerts.toast") == 1
        let room = sizeInWindow ? target.frame.size : (LoomDocumentModal.parentViewRedirect?(target)?.frame.size ?? target.frame.size)
        screen.set("maxWidth", .double(Double(room.width)))
        screen.loadViewIfNeeded(CGRect(origin: .zero, size: room))
        guard let view = screen.platformView else { return nil }
        screen.viewDidResized(room); view.updateNow()
        let measured = view.pageRect(id: element).flatMap { $0.isEmpty ? nil : $0.size } ?? view.measurePage(in: room)
        let size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
        screen.view.setFrameSize(size)
        let notice = NoticeModal(screen, size: size, clickable: clickable)
        notice.isNotice = isNotice
        guard LoomScreens.present(notice, for: window, style: (fades ? LoomModalStyle.fade : .alert).overlaid, replacesSameClass: isNotice ? false : nil, ordersFront: isNotice ? false : nil) else { return nil }
        return { [weak notice] in notice?.close() }
    }

    private static func present(_ id: String, element: String, state: [String: Value], native: [String: Any] = [:], look: TelegramPresentationTheme = theme, clickable: Bool = true, fades: Bool = false, isNotice: Bool = true, for window: PlatformWindow, onResult: @escaping (Value) -> Void = { _ in }, onClose: (() -> Void)? = nil) -> (() -> Void)? {
        var close: (() -> Void)?
        guard let environment = InputDataUIHooks.loomEnvironment(look),
              let screen = LoomScreens.controller(id, environment: environment, state: state, native: native, onResult: { onResult($0); close?() }, onClose: onClose) as? LoomScreenController else { return nil }
        close = present(screen, element: element, for: window, clickable: clickable, fades: fades, isNotice: isNotice)
        return close
    }

    static func presentToast(_ request: ToastRequest, for window: PlatformWindow) -> (() -> Void)? {
        let timing = LoomSkinHost.toast(screen: "alerts.toast"), libraries = LoomLibraries([LoomTelegramLibraries.library("toast")])
        libraries.implementAction("toast.invoke") { args, _ in request.callback?(args.first?.text ?? "") }
        let state: [String: Value] = ["timing": timing.record, "text": .string(request.text), "title": .string(request.title ?? ""), "button": .string(request.button ?? ""), "seconds": .double(request.seconds ?? 0),
                                      "forceDark": .bool(request.forceDark), "hasCallback": .bool(request.callback != nil)]
        guard let close = present("alerts.toast", element: "toast", state: state, native: ["libraries": libraries], look: (request.theme as? TelegramPresentationTheme) ?? theme, clickable: request.button != nil || request.callback != nil,
                                  fades: timing.fadeIn > 0, isNotice: false, for: window, onClose: request.closed) else {
            request.closed?()
            return nil
        }
        Platform.current.accessibility.announce([request.title, LoomMarkdown.parse(request.text).string, request.button].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". "))
        return close
    }

    static func presentSuccessToast(for window: PlatformWindow, icon: LoomPixelImage, seconds: Double) -> (() -> Void)? {
        let timing = LoomSkinHost.toast(screen: "alerts.toast"), size = icon.backingSize
        let state: [String: Value] = ["timing": timing.record, "kind": "success", "seconds": .double(seconds), "icon": ["name": "toast:icon", "width": .double(Double(size.width)), "height": .double(Double(size.height))]]
        return present("alerts.toast", element: "success", state: state, native: ["images": LoomClosureImageSource(prefix: "toast:icon") { _ in icon }], fades: timing.fadeIn > 0, for: window)
    }

    static func presentProgress(_ window: HandlerWindow, cancellable: Bool, cancelOnDismiss: Bool, cancel: @escaping () -> Void) -> (() -> Void)? {
        var isOver = false
        func end(cancels: Bool) {
            guard !isOver else { return }
            isOver = true
            if cancels, cancellable { cancel() }
        }
        let close = present("alerts.progress_modal", element: "pending", state: ["data": ["mode": "pending", "cancellable": .bool(cancellable)]], for: window, onResult: { end(cancels: $0 == "cancel" || ($0 == "leave" && cancelOnDismiss)) }, onClose: { end(cancels: cancelOnDismiss) })
        return close.map { close in { end(cancels: false); close() } }
    }
}

public enum LoomToastCall {
    public static func request(_ args: [Value], _ call: LoomCall) -> ToastRequest {
        let opts = recordFields(args.count > 2 ? args[2] : nil)
        let event = nonEmpty(opts["event"]), tap = nonEmpty(opts["tap"]), link = nonEmpty(opts["link"]), button = nonEmpty(opts["button"])
        let arguments = opts["value"].map { [$0] } ?? []
        let answer: ((Value) -> Void)? = {
            guard opts["answer"]?.isTruthy == true, let owner = call.ownerScreen else { return nil }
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
    public static func show(at anchor: InteractionContentAnchor.Region, text: String, options: Value = .null, call: LoomCall? = nil) {
        let values = recordFields(options)
        let linkEvent = nonEmpty(values["link"]), width = CGFloat(min(max(values["width"]?.asDouble ?? 350, 40), 600)), seconds = min(max(values["seconds"]?.asDouble ?? 3.0, 0.5), 30)
        let alignment: LoomTextAlignment = values["alignment"]?.asString == "left" ? .leading : (values["alignment"]?.asString == "right" ? .trailing : .center)
        let event = nonEmpty(values["event"])
        let button: (String, () -> Void)? = nonEmpty(values["button"]).map { t in (t, { if let event { call?.send(event, []) } }) }
        let r: CGRect? = {
            let d = recordFields(values["rect"])
            guard let x = d["x"]?.asDouble, let y = d["y"]?.asDouble, let w = d["width"]?.asDouble, let h = d["height"]?.asDouble, [x, y, w, h].allSatisfy({ $0.isFinite && abs($0) <= 10_000 }), w >= 0, h >= 0 else { return nil }
            return CGRect(x: x, y: y, width: w, height: h)
        }()
        let target = r.map { InteractionContentAnchor.Region(view: anchor.view, rect: $0) } ?? anchor
        if let hovering = values["hovering"], !LoomTooltip.follows(hovering: hovering.isTruthy, at: target) { return }
        LoomTooltip.show(at: target, text: text, markdown: linkEvent != nil, openLink: { link in
            guard let linkEvent, let url = link as? String, !url.isEmpty, url.utf8.count <= 2048 else { return }
            call?.send(linkEvent, [.string(url)])
        }, button: button, maxWidth: width, timeout: seconds, alignment: alignment)
    }
}

public final class LoomQuestion: LoomScreenLibrary {
    private final class Mounted {
        let screen: LoomEmbeddedScreen, control: LoomDocumentModalView.HostedControl
        private var state: [String: Value]
        var isPlaced = false
        init?(_ region: LoomAskRegion, look: TelegramPresentationTheme?, size: CGSize) {
            guard size.width > 0, let env = InputDataUIHooks.loomEnvironment(look ?? theme),
                  let screen = LoomEmbeddedScreen(region.source, environment: env, account: region.account, frame: CGRect(origin: .zero, size: size), state: region.state, images: region.images, layers: region.layers, automaticallyUpdatesAppearance: look == nil, rendersInitially: false) else { return nil }
            if let look { screen.presentationOverride = look }
            let view = screen.platformView; view.backgroundToken = "clear"; view.acceptsFocus = false; screen.onEvent = region.onEvent
            #if os(macOS) && !LOOM_PORTABLE
            screen.legacyView?.shapesOffMain = false
            #endif
            (self.screen, state, control) = (screen, region.state, LoomDocumentModalView.HostedControl(view: view))
        }
        func height(_ width: CGFloat) -> CGFloat {
            if let slot = screen.document.meta["widthState"]?.asString { screen.set(slot, .int(Int(width))) }
            screen.legacyView?.flushState()
            return screen.platformView.measurePage(in: CGSize(width: width, height: .infinity)).height
        }
        func apply(_ region: LoomAskRegion) {
            let view = screen.platformView
            view.images = region.images ?? (region.account as? LoomUIContextProviding)?.loomImages
            view.hostedLayers = region.layers
            for name in state.keys where region.state[name] == nil { screen.set(name, .null) }
            for (name, value) in region.state where state[name] != value { screen.set(name, value) }
            (state, screen.onEvent) = (region.state, region.onEvent)
            view.updateNow()
        }
    }

    public var header: LoomAskRegion?
    private let footer: LoomAskRegion?, link: ((String) -> Any?)?, style: LoomModalStyle
    private var account: AnyObject?, look: TelegramPresentationTheme?
    private var spec: [String: Value] = [:], askedHeader: LoomAskRegion?, mounted: [String: Mounted] = [:]
    private var appName = "", images: LoomImageSource?, host: LoomAskHost?
    private var reply: ((Value) -> Void)?, closed: (() -> Void)?
    private weak var screen: LoomScreenController?
    private(set) weak var modal: LoomScreenModal?
    private let appearanceDisposable = MetaDisposable()

    public init(header: LoomAskRegion? = nil, footer: LoomAskRegion? = nil, account: AnyObject? = nil, look: TelegramPresentationTheme? = nil, style: LoomModalStyle = .alert, link: ((String) -> Any?)? = nil) {
        (self.header, self.footer, self.account, self.look, self.style, self.link) = (header, footer, account, look, style, link)
    }
    deinit { close() }

    static func open(for owner: AnyObject) -> LoomQuestion? {
        LoomDocumentModal.presented.reversed().lazy.compactMap { ($0.content as? LoomScreenModal)?.screen.host(LoomQuestion.self) }.first { $0.host?.owner === owner && $0.reply != nil }
    }

    func present(_ spec: Value, appName: String, images: LoomImageSource?, host: LoomAskHost?, for window: PlatformWindow, closed: (() -> Void)?, reply: @escaping (Value) -> Void) {
        guard let window = window as? HandlerWindow else { return }
        let palette = look ?? nonEmpty(recordFields(spec)["palette"]).flatMap { LoomAsk.palettes[$0]?() }
        let shown = palette.flatMap { $0 === theme ? nil : $0 } ?? LoomModals.look(over: window) ?? theme
        guard let environment = AlertsLoomScreens.environment(shown) else { return }
        look = shown === theme ? nil : shown
        (self.appName, self.images, self.host, self.closed, self.reply) = (appName, images, host, closed, reply)
        account = account ?? host?.account
        read(spec)
        modal = LoomScreens.present("alerts.modal", environment: environment, for: window, native: ["question": self], style: style)
        if modal == nil { close() }
    }
    public func update(_ spec: Value) {
        guard let screen, reply != nil else { return }
        let earlier = regions
        read(spec)
        for slot in ["header", "footer"] {
            if let region = region(slot), regions[slot] == earlier[slot] { mounted[slot]?.apply(region) } else { mounted[slot] = nil }
        }
        screen.set("regions", .record(LoomRecord(regions)))
        screen.set("ask", .record(LoomRecord(self.spec)))
        screen.platformView?.invalidateMedia { [regions] name in regions.values.contains(.string(name)) }
    }
    public func dismiss() { modal?.close() }
    func anchor(_ id: String) -> InteractionContentAnchor.Region? {
        func find(_ host: LoomPlatformView) -> InteractionContentAnchor.Region? {
            if let page = host as? any LoomPageView, let rect = page.pageRect(id: id) { return .init(view: page, rect: rect) }
            return host.subviews.lazy.compactMap(find).first
        }
        return id.isEmpty ? nil : screen?.platformView.flatMap(find)
    }

    private func read(_ value: Value) {
        spec = LoomAsk.bounded(value, appName: appName, isHosted: host != nil)
        if !(account is any AccountContextProtocol) { spec["field"] = nil }
        askedHeader = nil
        guard let host, case let .record(asked)? = spec["header"], let id = nonEmpty(asked["screen"]), id.utf8.count <= 256,
              let source = LoomScreenRegistry.entry(id, trust: host.trust)?.source ?? (host.trust.allows(.app) ? LoomAsk.headerSources[id] : nil),
              let height = asked["height"]?.asDouble, height.isFinite, height > 0, height <= LoomAsk.headerHeightLimit else { return }
        let event = nonEmpty(asked["event"]), send = host.send
        askedHeader = LoomAskRegion(source: source, state: recordFields(asked["state"]), height: { _ in CGFloat(height) }, account: host.account, images: host.images, layers: host.layers,
                                    onEvent: event.map { event in { send(event, [.string($0), .list($1)]) } })
    }
    private func region(_ slot: String) -> LoomAskRegion? { slot == "header" ? header ?? askedHeader : footer }
    private var regions: [String: Value] {
        var names: [String: Value] = [:]
        for slot in ["header", "footer"] { names[slot] = .string(region(slot).map { "question:\(slot):\($0.source.id ?? "")" } ?? "") }
        return names
    }
    private func mount(_ name: String, size: CGSize) -> Mounted? {
        guard let slot = regions.first(where: { $0.value == .string(name) })?.key, let region = region(slot) else { return nil }
        if let ready = mounted[slot], !ready.isPlaced || size.height == 0 { return ready }
        mounted[slot] = Mounted(region, look: look, size: size)
        return mounted[slot]
    }
    private func height(_ name: String, width: CGFloat) -> CGFloat? {
        guard width > 0, width < CGFloat(Int.max), let slot = regions.first(where: { $0.value == .string(name) })?.key else { return nil }
        return region(slot)?.height?(width) ?? mount(name, size: CGSize(width: width, height: 0))?.height(width)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomTelegramLibraries.requests { [weak self] name, args, call in
            if name == "openLink", let target = args.first?.asString, let link = self?.resolve(target) { LinkHooks.openLink(link) }
            call.reply(.null)
        }
        libraries.linkValue = { [weak self] in self?.resolve($0) }
        (screen.account, screen.title, screen.libraries, screen.images) = (spec["field"] == nil ? nil : account, nonEmpty(spec["title"]) ?? "", libraries, images)
        screen.media = { [weak self] element, _ in
            let placed = self?.mount(element.style.image, size: element.frame.size)
            placed?.isPlaced = true
            placed?.screen.platformView.updateNow()
            return placed?.control
        }
        screen.mediaMeasure = { [weak self] element, width in self?.height(element.style.image, width: width).map { CGSize(width: width, height: $0) } }
        screen.presentation = look
        screen.state.merge(["ask": .record(LoomRecord(spec)), "regions": .record(LoomRecord(regions)), "look": lookRecord]) { $1 }
        if spec["fullHeader"]?.isTruthy == true { screen.meta["horizontalInset"] = 0 }
    }
    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        guard look == nil else { return }
        var applied = appAppearance
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self, appearance != applied else { return }
            applied = appearance
            self.screen?.set("look", lookRecord)
        }))
    }
    private var lookRecord: Value {
        let colors = (look ?? theme).colors
        return ["dark": .bool(colors.isDark), "monochrome": .bool(colors.parent.isMonochrome)]
    }
    private func resolve(_ target: String) -> Any? {
        if target.hasPrefix("md:") { return link?(String(target.dropFirst(3))) ?? LinkHooks.makeLink(String(target.dropFirst(3)), true) }
        if target.hasPrefix("ext:") { return LinkHooks.makeLink(String(target.dropFirst(4)), false) }
        return target.hasPrefix("rich:") ? link?(String(target.dropFirst(5))) : nil
    }

    public func finish(_ result: Value) {
        let fields = recordFields(result)
        switch fields["action"]?.asString {
        case "confirm": answer("ok", checked: fields["selected"]?.asList?.first?.isTruthy == true, text: fields["fieldText"]?.asString, entities: fields["fieldEntities"])
        case "third": answer("third")
        case "cancel": answer("cancel")
        default: break
        }
    }
    private func answer(_ button: String, checked: Bool = false, dismissed: Bool = false, text: String? = nil, entities: Value? = nil) {
        let reply = self.reply
        self.reply = nil
        reply?(LoomAsk.answer(button: button, checked: checked, dismissed: dismissed, text: text ?? recordFields(spec["field"])["text"]?.asString, entities: entities))
    }
    public func close() {
        appearanceDisposable.dispose()
        mounted = [:]
        answer("cancel", dismissed: true)
        let closed = self.closed
        self.closed = nil
        closed?()
    }
}
