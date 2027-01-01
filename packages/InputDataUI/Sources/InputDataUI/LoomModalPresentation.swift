import SwiftSignalKit
import AppAnalytics
import Foundation
import LoomApp; import LoomCore
import LoomUI
@_exported import class LoomUI.LoomSpinnerBinding
import PlatformServices; import Colors; import FoundationUtils; import TelegramTheme
import TelegramContext; import TelegramCore; import Localization

public struct LoomModalStyle: Equatable {
    public var motion: ModalAnimationType
    public var overlay, animated: Bool
    public init(_ motion: ModalAnimationType = .bottomToCenter, overlay: Bool = false, animated: Bool = true) {
        (self.motion, self.overlay, self.animated) = (motion, overlay, animated)
    }
    public static let sheet = LoomModalStyle()
    public static let alert = LoomModalStyle(.scaleCenter)
    public static let fade = LoomModalStyle(.alpha)
    public static let background = LoomModalStyle(.animateBackground)
    public static let overlay = LoomModalStyle(overlay: true)
    public init?(name: String) {
        guard let style = ["sheet": Self.sheet, "alert": .alert, "fade": .fade, "overlay": .overlay][name] else { return nil }
        self = style
    }
    public static func scale(from rect: NSRect) -> LoomModalStyle { LoomModalStyle(.scaleFrom(rect)) }
    public var overlaid: LoomModalStyle { LoomModalStyle(motion, overlay: true, animated: animated) }
    public func animated(_ animated: Bool) -> LoomModalStyle { LoomModalStyle(motion, overlay: overlay, animated: animated) }
}
public enum LoomModalSource {
    case automatic
    case element(String, in: any LoomPageView)
    case region(() -> ModalMorphRegion?)
    case snapshot(LoomModalMorphContext.Snapshot)
}
public protocol LoomPresentable: AnyObject {
    var window: HandlerWindow? { get }
    var analyticsContext: AnalyticsContext? { get set }
    var onDeinit: (() -> Void)? { get set }
}
extension LoomScreenHost: LoomPresentable {}
public extension AccountContextProtocol {
    var window: HandlerWindow { hostWindow as! HandlerWindow }
    func setBlocked(_ peerId: EnginePeer.Id, _ blocks: Bool = true, in list: BlockedPeersContext? = nil, window: PlatformWindow? = nil) -> Signal<Bool, NoError> {
        let list = list ?? blockedPeersContext
        let request: Signal<Never, Void> = blocks ? list.add(peerId: peerId) |> mapError { _ in } : list.remove(peerId: peerId) |> mapError { _ in }
        return request |> map { _ -> Bool in } |> then(.single(true)) |> deliverOnMainQueue |> `catch` { _ in
            LoomAppUI.info(translate(key: "UnknownError", []), for: window ?? self.window)
            return .single(false)
        }
    }
    @discardableResult
    func sayIfRefused<T, E>(_ request: Signal<T, E>, answered: @escaping (Bool) -> Void = { _ in }) -> Disposable {
        (request |> deliverOnMainQueue).start(error: { _ in LoomAppUI.info(translate(key: "UnknownError", []), for: self.window); answered(false) }, completed: { answered(true) })
    }
    func withChecklist(_ id: EngineMessage.Id, _ use: @escaping (EngineMessage, TelegramMediaTodo) -> Void) {
        _ = (engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> deliverOnMainQueue).startStandalone(next: { message in
            if let message, let todo = message.media.compactMap({ $0 as? TelegramMediaTodo }).first { use(message, todo) }
        })
    }
    func editChecklist(_ message: EngineMessage, to todo: TelegramMediaTodo, answered: @escaping (Bool) -> Void = { _ in }) {
        account.pendingUpdateMessageManager.add(messageId: message.id, text: "", media: .update(.message(message: MessageReference(message._asMessage()), media: todo)), entities: nil, richText: nil, inlineStickers: [:], disableUrlPreview: false) { result in
            DispatchQueue.main.async {
                guard case .failed = result else { return answered(true) }
                LoomAppUI.info(translate(key: "UnknownError", []), for: self.window)
                answered(false)
            }
        }
    }
    func setCopyProtection(_ enabled: Bool, in peerId: EnginePeer.Id, answering request: EngineMessage.Id? = nil) -> Signal<CopyProtectionResult, Void> {
        engine.peers.toggleMessageCopyProtection(peerId: peerId, enabled: enabled, requestMessageId: request) |> map(Optional.some) |> then(.single(nil)) |> take(1)
        |> castError(Void.self) |> mapToSignal { $0.map { .single($0) } ?? .fail(()) }
    }
    func setDefaultRights(_ rights: TelegramChatBannedRights, in peerId: EnginePeer.Id) -> Signal<Never, Void> {
        let missing = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> castError(Void.self) |> map { peer -> TelegramChatBannedRightsFlags in
            let peer = peer?._asPeer()
            return rights.flags.symmetricDifference(((peer as? TelegramChannel)?.defaultBannedRights ?? (peer as? TelegramGroup)?.defaultBannedRights ?? (peer as? TelegramCommunity)?.defaultBannedRights)?.flags ?? [])
        }
        return missing |> mapToSignal { [engine] switched in
            engine.peers.updateDefaultChannelMemberBannedRights(peerId: peerId, rights: rights) |> mapError { _ in } |> then(missing |> mapToSignal { $0.isDisjoint(with: switched) ? .complete() : .fail(()) })
        }
    }
    func setRights(_ members: [EnginePeer.Id: TelegramChatBannedRights], in peerId: EnginePeer.Id) -> Signal<Void, NoError> {
        let requests = members.map { peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: peerId, memberId: $0.key, bannedRights: $0.value) |> map { _ -> Bool in true } |> then(.single(true)) |> `catch` { _ -> Signal<Bool, NoError> in .single(false) } }
        let title = translate(key: members.values.allSatisfy({ $0.flags.contains(.banReadMessages) }) ? "Supergroup.DeleteRestriction.BanUser" : "Supergroup.DeleteRestriction.RestrictUser", [])
        return combineLatest(queue: .mainQueue(), requests) |> map { if $0.contains(false) { LoomAppUI.info(translate(key: "UnknownError", []), title: title, for: self.window) } }
    }
}
public extension LoomCall { func window(in context: any AccountContextProtocol) -> PlatformWindow { (hostWindow as? HandlerWindow).flatMap { Platform.current.application.windowState($0).isClosed ? nil : $0 } ?? context.window } }
private extension PlatformWindowState { var isClosed: Bool { !isOrderedIn && !isMinimized } }
public func bestWindow(_ context: any AccountContextProtocol, _ controller: LoomScreenHost?) -> HandlerWindow { controller?.window ?? context.window }
public func withLoomSpinner<T, E>(_ signal: Signal<T, E>, progress: LoomSpinnerBinding?, window: PlatformWindow?, delay: Double = LoomSpinnerBinding.link, cancellable: Bool = true) -> Signal<T, E> {
    if let progress { return progress.track(signal, delay: delay) }
    guard let window else { return signal }
    return pendingToast(signal, for: window, cancellable: cancellable)
}
public func pendingToast<T, E>(_ signal: Signal<T, E>, for window: PlatformWindow, delay: Double = LoomSpinnerBinding.control, cancellable: Bool = true, cancelOnDismiss: Bool = true, shouldPresent: @escaping () -> Bool = { true }) -> Signal<T, E> {
    delayedProgress(signal, after: delay) { [weak window] cancel in
        guard let window = window as? HandlerWindow, shouldPresent(), let close = LoomAlertsBackend.presentProgress(window, cancellable: cancellable, cancelOnDismiss: cancelOnDismiss, cancel: cancel) else { return nil }
        return ActionDisposable { if Thread.isMainThread { close() } else { Queue.mainQueue().async(close) } }
    }
}
public func keyWindow(or fallback: HandlerWindow) -> HandlerWindow { (Platform.current.application.keyWindow as? HandlerWindow) ?? fallback }
public extension LoomScreens {
    @discardableResult
    static func present(_ id: String, context: any AccountContextProtocol, state: [String: Value] = [:], native: [String: Any] = [:], style: LoomModalStyle = .sheet, source: LoomModalSource = .automatic, window: PlatformWindow? = nil, trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        guard let controller = modal(id, context: context, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) else { return nil }
        present(controller, for: window ?? context.window, style: style, source: source)
        return controller
    }
    @discardableResult
    static func present(_ id: String, environment: LoomUIEnvironment, account: AnyObject? = nil, for window: PlatformWindow, state: [String: Value] = [:], native: [String: Any] = [:], style: LoomModalStyle = .sheet, source: LoomModalSource = .automatic, trust: LoomTrust = .app, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) -> LoomScreenModal? {
        guard let controller = modal(id, environment: environment, account: account, state: state, native: native, trust: trust, onResult: onResult, onClose: onClose) else { return nil }
        present(controller, for: window, style: style, source: source)
        return controller
    }
    @discardableResult
    static func present(_ content: LoomPresentable?, for window: PlatformWindow, style: LoomModalStyle = .sheet, source: LoomModalSource = .automatic, replacesSameClass: Bool? = nil, ordersFront: Bool? = nil, morphRegion: (() -> ModalMorphRegion?)? = nil) -> Bool {
        guard let controller = content as? ModalPresentable, let requested = window as? HandlerWindow else { return false }
        assert(controller.modal == nil)
        let redirectedWindow = LoomDocumentModal.windowRedirect?(requested) ?? requested
        let overlayPresentation = Hosts.current.modalOverlay(for: redirectedWindow)
        let window = overlayPresentation?.overlay ?? redirectedWindow
        if let page = (controller as? LoomScreenModal)?.screen, let id = page.screenId,
           let stack = LoomModals.controllers(in: window).last as? LoomNavigationHost, stack.chromePlacement != nil,
           stack.stack.contains(where: { ($0 as? LoomScreenController)?.boundState("childPagesState")?.asList?.contains(.string(id)) == true }) {
            (page.hostModal, page.pageHost, page.isModalScreen) = (nil, nil, false)
            page.doneTitleKey = page.doneTitleKey ?? page.meta["button"]?.asString
            stack.push(page)
            return true
        }
        let standalone = !(controller is LoomNavigationHost) || controller.chromePlacement != nil
        for modal in LoomModals.stack where (replacesSameClass ?? standalone) && overlayPresentation == nil && modal.overlayPresentation == nil {
            if let presented = modal.content as? ModalPresentable, type(of: presented) == type(of: controller), presented.shouldCloseAllTheSameModals { modal.close() }
        }
        if !style.overlay, let box = controller as? LoomScreenModal, box.presentation == nil, let look = LoomModals.look(over: window) { (box.presentation, box.screen.presentationOverride) = (look, look) }
        let modal = LoomDocumentModal(controller: controller, for: window, animated: style.animated, isOverlay: style.overlay, animationType: style.motion, source: source, morphRegion: morphRegion)
        if let overlayPresentation {
            modal.attachment = overlayPresentation
            modal.presents = { [weak overlayPresentation] window in (window as? HandlerWindow).map { overlayPresentation?.covers($0) == true } ?? false }
            overlayPresentation.onClose(LoomModals.windowCloses)
        }
        if (ordersFront ?? standalone) || overlayPresentation != nil { window.makeKeyAndOrderFront(nil) }
        modal.show()
        return true
    }
}
public enum LoomModals {
    public static var makeContext: (() -> LoomUIContext)?
    public static var skinned: ((Document, String?) -> Document)?
    public static func readOpening(_ pages: [LoomScreenSource], additional: [LoomScreenSource], prepare: (Document) -> Void) {
        let menus = ["ui.menu", "ui.menu.motion", "ui.modal.footer"].map { LoomScreenSource.bundled(id: $0, bundle: .module) }
        if let document { prepare(document) }
        LoomScreenSource.readOpening(pages + menus, additional: additional, prepare: prepare)
    }
    private static let document = LoomScreenSource.ownBinary(id: "modal.chrome", bundle: .module).flatMap { try? Document(data: $0, limits: .bundled) }
    #if DEBUG
    private static var liveDocument: Document?
    static func applyLiveDocument(_ document: Document) {
        guard document != currentDocument else { return }
        liveDocument = document
        for modal in LoomDocumentModal.presented {
            if let content = modal.content as? ModalPresentable { modal.rootView.reload(Self.document(for: content.chromeScreenId) ?? document) }
        }
    }
    #endif
    private static var currentDocument: Document? {
        #if DEBUG
        if let liveDocument { return liveDocument }
        #endif
        return document
    }
    static let pageState = document?.meta["pageState"]?.asList?.compactMap(\.asString) ?? []
    static func document(for screen: String?) -> Document? { currentDocument.map { skinned?($0, screen) ?? $0 } }
    static func refreshLayerChrome() {
        for modal in LoomDocumentModal.presented {
            guard let controller = modal.content as? LoomNavigationHost, controller.hidesBarChromeAboveRoot,
                  let chrome = document(for: controller.chromeScreenId), chrome != currentDocument,
                  modal.rootView.loomView.pageDocument != chrome else { continue }
            modal.rootView.set(["titleSlide": .int(0), "dimMotion": .null])
            modal.rootView.loomView.update(context: baseContext(controller), document: chrome)
            modal.apply(controller.chromeGeometry(modal.rootView.bounds.size, size: modal.size))
            modal.updateChrome(theme: true)
        }
    }
    public static func metric(_ key: String, screen: String?) -> CGFloat { CGFloat(document(for: screen)?.meta[key]?.asDouble ?? 0) }
    private static var cachedContext: (theme: ObjectIdentifier, skin: Int, value: LoomUIContext)?
    public static let darkStages = NSHashTable<AnyObject>.weakObjects()
    static func look(over window: PlatformWindow) -> TelegramPresentationTheme? {
        guard LoomSkinHost.official else { return nil }
        let boxes = controllers(in: window)
        return (boxes.last as? LoomScreenModal)?.presentation ?? (darkStages.contains(window) || boxes.contains { darkStages.contains($0) } ? darkAppearance : nil)
    }
    static func baseContext(_ controller: ModalPresentable, tokens: LoomRecord = [:], container: Value? = nil) -> LoomUIContext {
        var context = baseContext((controller as? LoomScreenModal)?.presentation ?? presentation)
        let theme = context.theme, page = controller.chromePage.map { $0.overridden($0.environment.context).theme } ?? theme
        for (name, value) in tokens { context.theme.colors[name] = theme.colorOrNil(ColorRef(value)) ?? PlatformColor.clear.cgColor }
        context.theme.colors["modalContainer"] = container.flatMap { page.colorOrNil(ColorRef($0)) } ?? PlatformColor.clear.cgColor
        return context
    }
    private static func baseContext(_ look: PresentationTheme) -> LoomUIContext {
        let key = (ObjectIdentifier(look), LoomSkinHost.generation)
        if let cachedContext, cachedContext.theme == key.0, cachedContext.skin == key.1 { return cachedContext.value }
        let own = look === presentation ? nil : (look as? TelegramPresentationTheme).flatMap(InputDataUIHooks.loomEnvironment)?.context
        var context = own ?? makeContext?() ?? LoomUIContext(theme: .light, localize: { $0 })
        context = LoomSkinHost.style?("modal.chrome", context, .bundled) ?? context
        for case let (name, .record(spec)) in ContainerLayout.evaluate("fonts", []) {
            let size = spec.dimension("size"), weight = spec["weight"]?.asString
            context.theme.nativeFonts[name] = weight == "medium" ? LoomFont.medium(size) : weight == "bold" ? LoomFont.bold(size) : LoomFont.normal(size)
        }
        cachedContext = (key.0, key.1, context)
        return context
    }
    public static let stackDidChange = Notification.Name("ModalStackDidChange")
    fileprivate static let backdrop = ValuePipe<(HandlerWindow, NSPoint)>()
    public static var backdropDismissals: Signal<(HandlerWindow, NSPoint), NoError> { backdrop.signal() }
    fileprivate static var stack: [LoomDocumentModal] { LoomDocumentModal.presented.filter { ($0.content as? LoomScreenModal)?.isNotice != true } }
    private static func presented(in window: PlatformWindow?, of modals: [LoomDocumentModal] = stack) -> [LoomDocumentModal] { modals.filter { modal in window.map { ($0 as? HandlerWindow).map { modal.isPresented(in: $0.native()) } ?? false } ?? true } }
    private static func closable(in window: PlatformWindow?) -> [LoomDocumentModal] { presented(in: window).filter { ($0.content as? ModalPresentable)?.closable == true } }
    public static func has(in window: PlatformWindow? = nil) -> Bool { !presented(in: window).isEmpty }
    public static func blocksContent(in window: PlatformWindow, of page: LoomScreenHost? = nil) -> Bool {
        guard let window = window as? HandlerWindow, let top = LoomDocumentModal.presented.last(where: { $0.blocksContentInteraction && $0.isPresented(in: window.native()) }) else { return false }
        return page.map { page in page.popover == nil && top.content.map { !page.view.isDescendant(of: $0.view) } ?? true } ?? true
    }
    public static func pageKey<Event>(in window: HandlerWindow, of page: LoomScreenHost? = nil, _ action: @escaping (Event) -> KeyHandlerResult) -> (Event) -> KeyHandlerResult {
        { [weak window, weak page] event in window.map { blocksContent(in: $0, of: page) } == false ? action(event) : .rejected }
    }
    public static func recordsKey(_ event: PlatformInputEvent, for view: (any LoomPageView)?) -> Bool {
        guard let view, let window = view.window as? HandlerWindow, event.hostWindow === window else { return false }
        guard let top = LoomDocumentModal.presented.last(where: { $0.blocksContentInteraction && $0.isPresented(in: window.native()) }) else { return true }
        return top.content.map { view.isDescendant(of: $0.view) } ?? false
    }
    public static func controllers(in window: PlatformWindow) -> [ModalPresentable] {
        stack.filter { $0.presentingWindow === window }.compactMap { $0.content as? ModalPresentable }
    }
    public static func holds(_ window: PlatformWindow) -> Bool {
        window.hasSheet || Platform.current.filePanels.isOpen(over: window) || controllers(in: window).contains { $0.modal?.isClosing == false }
    }
    public static func hasDialog(in window: PlatformWindow) -> Bool { presented(in: window).contains { ($0.content as? ModalPresentable)?.redirectMouseAfterClosing != true } }
    public static func find<T: AnyObject>(_ type: T.Type, above controller: AnyObject? = nil) -> T? {
        let stack = stack.compactMap(\.content), first = stack.firstIndex { $0 === controller }.map { $0 + 1 } ?? 0
        return stack[first...].first { ObjectIdentifier(Swift.type(of: $0)) == ObjectIdentifier(type) } as? T
    }
    public static func keep(_ page: AnyObject, in window: PlatformWindow) { controllers(in: window).forEach { ($0 as? LoomScreenModal)?.keptPages.append(page) } }
    public static func closeAll(in window: PlatformWindow? = nil) { closable(in: window).forEach { $0.close() } }
    static func windowCloses(_ window: PlatformWindow) { presented(in: window, of: LoomDocumentModal.presented).filter { ($0.content as? LoomScreenModal)?.isNotice == true }.forEach { $0.close(animationType: .noneDelayed(duration: 0)) }; closeAll(in: window) }
    public static func closeAll(in window: PlatformWindow? = nil, then proceed: @escaping () -> Void) {
        let close = { closeAll(in: window); proceed() }
        if !asks(closable(in: window).flatMap { ($0.content as? ModalPresentable)?.screens ?? [] }, then: close) { close() }
    }
    fileprivate static func asks(_ screens: [LoomScreenHost], then leave: @escaping () -> Void) -> Bool { screens.reversed().contains { ($0 as? LoomScreenController)?.asksBeforeLeaving(then: leave) == true } }
    public static func dismissAll(in window: PlatformWindow, then proceed: @escaping () -> Void = {}) {
        var boxes = closable(in: window).compactMap { $0.content as? ModalPresentable }
        func next() {
            guard let box = boxes.popLast() else { return proceed() }
            if let screen = box as? LoomScreenModal { return screen.dismissForNavigation(then: next) }
            box.modalBackgroundClick()
            next()
        }
        next()
    }
    public static func putAway(in window: PlatformWindow) { closable(in: window).forEach { if $0.overlayPresentation == nil, ($0.content as? ModalPresentable)?.holdsInput == true { $0.rootView.view.isHidden = true } else { $0.close() } } }
    public static func bringBack() { LoomDocumentModal.presented.forEach { $0.rootView.view.isHidden = false } }
}

public protocol ModalPresentable: LoomDocumentModalContent, LoomPresentable {
    var modal: LoomDocumentModal? { get set }
    var agentScreen: LoomScreenReport { get }
    var frame: NSRect { get }
    var closable: Bool { get }
    var contentBelowBackground: Bool { get }
    var shouldCloseAllTheSameModals: Bool { get }
    var background: PlatformColor { get }
    var isVisualEffectBackground: Bool { get }
    var isFullScreen: Bool { get }
    var cornerRadius: CGFloat { get }
    var chromeScreenId: String? { get }
    var chromePlacement: Value? { get }
    var chromePage: LoomScreenController? { get }
    var chromeFacts: LoomRecord { get }
    var redirectMouseAfterClosing: Bool { get }
    var dynamicSize: Bool { get }
    var handleAllEvents: Bool { get }
    func viewWillAppear(_ animated: Bool)
    func viewDidAppear(_ animated: Bool)
    func viewWillDisappear(_ animated: Bool)
    func becomeFirstResponder() -> Bool?
    func escapeKeyAction() -> KeyHandlerResult
    func returnKeyAction() -> KeyHandlerResult
    func close(animationType: ModalAnimationCloseBehaviour)
    func modalBackgroundClick()
    func handlePrimary(directInput: Bool)
    func headerAction(_ name: String)
    func chromeDidChange(_ answer: LoomRecord)
}

public extension LoomPresentable {
    func adoptAnalyticsPresentation(_ context: AnalyticsContext, presentation existing: AnalyticsPresentation? = nil, onDeinit finish: (() -> Void)? = nil) {
        analyticsContext = context
        (self as? LoomScreenModal)?.screen.analyticsContext = context
        let lifetime = existing ?? context.beginPresentation()
        let previous = onDeinit
        onDeinit = {
            if let finish { context.withPresentation { previous?(); finish() } } else { previous?() }
            lifetime.end()
        }
    }
}

public typealias ModalAnimationType = LoomModalAppear
public typealias ModalAnimationCloseBehaviour = LoomDocumentModal.Dismissal
public typealias ModalMorphRegion = LoomDocumentModal.Region

final class ModalChromeRecord {
    var themeBinding: LoomChromeTheme?
    var press: CGPoint?
    fileprivate var page: LoomRecord?
    fileprivate(set) var answer: LoomRecord = [:]
    var values: LoomRecord { if case let .record(values)? = answer["values"] { values } else { [:] } }
    var footer: LoomRecord? { if case let .record(footer)? = values["footer"] { footer } else { nil } }
}

private extension LoomDocumentModal.KeyResult {
    init(_ result: KeyHandlerResult) {
        self = switch result { case .invoked: .invoked; case .rejected: .rejected; case .invokeNext: .invokeNext }
    }
    var handled: KeyHandlerResult {
        switch self { case .invoked: .invoked; case .rejected: .rejected; case .invokeNext: .invokeNext }
    }
}

extension LoomScreenController {
    func chromeFacts(_ meta: LoomRecord) -> LoomRecord {
        let state = LoomModals.pageState.compactMap { key in meta[key]?.asString.flatMap(slotValue).map { (key, $0) } }
        return ["meta": .record(meta), "state": .record(LoomRecord(pairs: state)), "title": .string(defaultBarTitle), "done": doneAction?.first ?? .null, "list": .double(Double(listHeight))]
    }
}

public extension ModalPresentable {
    var contentBelowBackground: Bool { false }
    var isVisualEffectBackground: Bool { false }
    var isFullScreen: Bool { false }
    var chromePlacement: Value? { nil }
    var redirectMouseAfterClosing: Bool { false }
    var handleAllEvents: Bool { true }
    var modalCornerRadius: CGFloat { cornerRadius }
    var modalBackgroundColor: LoomColor? { modal?.rootView.loomView.theme.colors["modalContainer"] }
    func chromeDidChange(_ answer: LoomRecord) {}
    func modalDidResize(_ size: NSSize, animated: Bool) {}
    var modalSize: NSSize { frame.size }
    func modalWillAppear() { viewWillAppear(true); dimWindowControls(true) }
    func modalDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    func modalWillDisappear() { viewWillDisappear(true); dimWindowControls(false) }
    var screens: [LoomScreenHost] { (self as? LoomNavigationHost)?.stack ?? (self as? LoomScreenModal).map { [$0.screen] + $0.pages } ?? [] }
    var holdsInput: Bool { screens.contains { ($0 as? LoomScreenController).map { $0.hasUnsavedInput || $0.meta["holdsInput"]?.isTruthy == true } == true } }
    func close() { close(animationType: .common) }
    func close(animationType: ModalAnimationCloseBehaviour) { modal?.close(animationType: animationType) }
    func modalBackgroundClick() { _ = modal?.route("defaultBackground") }
    func dimWindowControls(_ shown: Bool) {
        let window = modal.flatMap { $0.overlayPresentation?.main ?? $0.window }
        window?.dimControls(alpha: shown && !isFullScreen ? background.alphaComponent : 0, for: ObjectIdentifier(self))
    }
    var modalTraits: LoomDocumentModal.Traits {
        let footer = modal?.record?.footer
        var traits = LoomDocumentModal.Traits()
        (traits.handlesAllEvents, traits.redirectsMouse) = (handleAllEvents, redirectMouseAfterClosing)
        (traits.closable, traits.fullScreen, traits.contentBelow, traits.dynamicSize) = (closable, isFullScreen, contentBelowBackground, dynamicSize)
        traits.placed = chromePlacement != nil
        traits.visualEffect = isVisualEffectBackground
        traits.accepts = footer != nil
        traits.cancels = footer?["hasCancel"] == true
        traits.focus = (self as? LoomNavigationHost).map { $0.controller.becomeFirstResponder() } ?? becomeFirstResponder()
        return traits
    }
    func modalChrome(bounds: NSSize) -> LoomDocumentModal.Chrome {
        LoomPlatformView.busyLoadingText = localizedString("VoiceOver.Common.Loading")
        LoomPlatformView.busyDoneText = localizedString("VoiceOver.Common.Done")
        guard let document = LoomModals.document(for: chromeScreenId) else { fatalError("modal.chrome.loomb is missing from InputDataUI's resources") }
        return LoomDocumentModal.Chrome(document: document, state: chromeGeometry(bounds, size: modalSize), context: LoomModals.baseContext(self), footerView: (self as? LoomScreenModal)?.footerView)
    }
    internal func chromeGeometry(_ bounds: NSSize, size: NSSize) -> [String: Value] {
        ["requested": LoomDocumentModal.requested(size), "radius": .double(Double(cornerRadius)), "pixel": .double(Double(System.pixel)),
         "motionStyle": .record(LoomDocumentModal.metrics), "placement": chromePlacement ?? .null, "bw": .double(Double(bounds.width)), "bh": .double(Double(bounds.height))]
    }
    func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult? {
        switch action {
        case "askEscape":
            let navigation = self as? LoomNavigationHost
            let result = navigation?.controller.escapeKeyAction() ?? escapeKeyAction()
            if result == .rejected {
                if let navigation, navigation.stack.count > 1 { navigation.back() } else { _ = modal.route("rejected") }
            }
        case "askReturn":
            return LoomDocumentModal.KeyResult((self as? LoomNavigationHost)?.controller.returnKeyAction() ?? returnKeyAction())
        case "headerButton":
            if arguments.first?.asString == "close" { leaveStack { modal.dismiss() }; return nil }
            let side = arguments.first?.text ?? "right"
            guard case let .record(header)? = modal.rootView.value("header"), case let .record(button)? = header[side], let action = button["action"]?.asString else { return nil }
            modal.rootView.loomView.performHeaderAction(side) { headerAction(action) }
        case "accept", "footerAccept": handlePrimary(directInput: Platform.current.input.currentEvent?.kind == .mouseUp)
        case "cancel", "footerCancel":
            if modal.record?.footer?["hasCancel"] != true || rootPage?.handle("cancel") != true { leaveStack { self.close(animationType: .common) } }
        case "extra": rootPage?.handle("extraAction", directInput: Platform.current.input.currentEvent?.kind == .mouseUp)
        case "background":
            if let event = Platform.current.input.currentEvent, [.mouseDown, .mouseUp].contains(event.kind), event.clickCount > 1 { break }
            let point = arguments.count == 2 ? modal.rootView.view.convert(NSPoint(x: arguments[0].asDouble ?? 0, y: arguments[1].asDouble ?? 0), to: nil) : nil
            modalBackgroundClick()
            if let point, modal.isClosing, !LoomModals.has(in: modal.window) { LoomModals.backdrop.putNext((modal.window, point)) }
        case "close": leaveStack { self.close(animationType: .common) }
        default: break
        }
        return nil
    }
    private var rootPage: LoomScreenController? { screens.first as? LoomScreenController }
    internal func leaveStack(_ close: @escaping () -> Void) {
        if (self as? LoomNavigationHost)?.asksBeforeReplacing(then: close) != true { close() }
    }
}

public extension AccountContextProtocol {
    var openChatSession: NavigationChat? {
        let navigation = bindings.rootNavigation(), stack = navigation.stack
        guard let top = stack.lastIndex(of: navigation.controller) else { return nil }
        for case let page as LoomScreenController in stack[...top].reversed() {
            if let owner = page.account, owner !== self { return nil }
            if let chat = page.pageSession as? NavigationChat, chat.navigationChat != nil { return page.account === self ? chat : nil }
        }
        return nil
    }
    var openChatLocation: ChatLocation? { openChatSession?.navigationChat?.location }
    var openChatLocations: Signal<ChatLocation?, NoError> {
        deferred { [weak self] () -> Signal<ChatLocation?, NoError> in
            guard let self else { return .single(nil) }
            return (.single(()) |> then(self.bindings.rootNavigation().controllerChanges)) |> mapToSignal { [weak self] _ -> Signal<ChatLocation?, NoError> in
                guard let chat = self?.openChatSession?.navigationChat else { return .single(nil) }
                return chat.updates |> map { Optional($0) }
            } |> distinctUntilChanged
        } |> runOn(.mainQueue())
    }
}

public extension LoomNavigationHost {
    private var askingPage: LoomScreenController? { stack.reversed().lazy.compactMap { $0 as? LoomScreenController }.first { $0.asksWhenReplaced } }
    var asksWhenReplaced: Bool { askingPage != nil }
    func restoreOnRefusal(_ restore: @escaping () -> Void) {
        let current = controller as? LoomScreenController
        (current?.leavingQuestion?(false) != nil ? current : askingPage)?.restoreOnRefusal = restore
    }
    func asksBeforeReplacing(keeping count: Int = 0, under boxes: [ModalPresentable] = [], then replace: @escaping () -> Void) -> Bool {
        LoomModals.asks(stack.dropFirst(count) + boxes.flatMap(\.screens), then: replace)
    }
    func asksBeforeClosing(_ window: PlatformWindow, then close: @escaping () -> Void) -> Bool {
        let boxes = LoomModals.controllers(in: window)
        if let top = boxes.last, let draft = boxes.first(where: { ($0 as? LoomScreenModal)?.screen.meta["holdsInput"]?.isTruthy == true }) {
            top.close()
            if top !== draft || top.modal?.isClosing == false { return true }
        }
        return asksBeforeReplacing(under: boxes, then: close)
    }
    func replacing(keeping count: Int = 0, under boxes: [ModalPresentable] = [], dropping: Bool = false, _ replace: @escaping () -> Void) {
        if !asksBeforeReplacing(keeping: count, under: boxes, then: { [weak self] in if dropping { self?.to(index: count - 1) }; replace() }) { replace() }
    }
}

extension LoomNavigationHost: ModalPresentable {
    private var box: LoomSkinBox? { self as? LoomSkinBox }
    private var rootMeta: LoomRecord? { box == nil ? (stack.first as? LoomScreenController)?.meta : nil }
    public var closable: Bool { rootMeta?["closable"]?.isTruthy != false }
    public var shouldCloseAllTheSameModals: Bool { true }
    public var background: PlatformColor { dynamicSize ? PlatformColor(stack[0].backdorColor) : box.flatMap { LoomSkinHost.dim($0.placement) } ?? PlatformColor(UInt32(ContainerLayout.metric("dimRGB")), ContainerLayout.metric("dim")) }
    public var cornerRadius: CGFloat { dynamicSize ? 0 : LoomSkinHost.cornerRadius(ContainerLayout.metric("modalCorner"), screen: chromeScreenId) }
    public var chromeScreenId: String? { box?.screenId }
    public var chromePlacement: Value? { (box?.placement).map(Value.record) }
    public var dynamicSize: Bool { rootMeta?["fullScreen"]?.isTruthy == true }
    public var chromePage: LoomScreenController? { controller as? LoomScreenController }
    public var chromeFacts: LoomRecord {
        let page = chromePage, root = stack.first as? LoomScreenController
        page?.syncBarButtons()
        var facts = page.map { $0.chromeFacts($0.meta) } ?? ["title": .string(controller.defaultBarTitle)]
        (facts["bare"], facts["directory"], facts["buttons"]) = (.bool(controller.barHeight == 0), page?.slotValue("directoryId") ?? .null, .list(page?.barButtonActions ?? []))
        return ["depth": .int(stack.count), "layer": .bool(hidesBarChromeAboveRoot), "placed": .bool(box != nil), "page": .record(facts),
                "root": (box?.footerMeta).flatMap { meta in root.map { .record($0.chromeFacts(meta)) } } ?? .null]
    }
    public func handlePrimary(directInput: Bool = false) { (stack.first as? LoomScreenController)?.handle("primary", directInput: directInput) }
    public func headerAction(_ name: String) {
        switch name {
        case "close": leaveStack { self.modal?.dismiss() }
        case "back": back()
        case "done": chromePage?.pressDone()
        case "boxMenu": chromePage?.handle(name)
        default: _ = chromePage?.performBarButton(name)
        }
    }
    public var modalFrame: NSRect { get { _frameRect } set { _frameRect = newValue } }
    public func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) {
        self.modal = modal
        guard let modal else { return }
        modal.updateChrome()
        modal.record?.themeBinding = LoomChromeTheme { [weak self, weak modal] theme in
            guard let modal, !modal.isClosing else { return }
            self?.applyAppearance(theme)
            modal.updateChrome(theme: true)
        }
        storedWindow = (window as? HandlerWindow)?.native()
        barHeight = 0
    }
    public func modalLoad() { loadViewIfNeeded() }
    public func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void {
        let disposable = (controller.ready.get() |> take(1)).start(next: { _ in ready() })
        return { disposable.dispose() }
    }
    public func modalDidDisappear() { viewDidDisappear(true); stack.reversed().forEach { $0.didRemovedFromStack() } }
    public func modalMeasure(_ size: NSSize) { if dynamicSize { modal?.resize(to: size, animated: false) } }
    public func modalFirstResponder() -> LoomFocusTarget? { controller.firstResponder() }
    public func modalLayout(_ frame: NSRect, duration: Double?, curve: String) { updateFrame(frame, curve: duration.map { LoomCurve(kind: .timing(curve), duration: $0, delay: 0) }) }
}

extension LoomDocumentModal {
    public static var windowRedirect: ((HandlerWindow) -> HandlerWindow)?
    public static var parentViewRedirect: ((HandlerWindow) -> LoomPlatformView?)?
    public convenience init(controller: ModalPresentable, for window: HandlerWindow, animated: Bool = true, isOverlay: Bool, animationType: ModalAnimationType, source: LoomModalSource = .automatic, morphRegion: (() -> ModalMorphRegion?)? = nil) {
        _ = LoomModals.installEngineHost
        var region = morphRegion
        var snapshot: LoomModalMorphContext.Snapshot?
        var morphSource = LoomModalMorphContext.current
        switch source {
        case .automatic:
            region = region ?? LoomModalMorphContext.currentRegion.map { src in { src().map { ModalMorphRegion(view: $0.view, rect: $0.rect) } } }
        case let .element(id, view as LoomView): morphSource = { [weak view] in view?.interactionView(id: id) }
        case let .element(id, view):
            let location = view.popoverLocation(id)
            region = region ?? { [weak view] in view.flatMap { host in location?().map { ModalMorphRegion(view: host, rect: $0) } } }
        case let .region(resolve): region = region ?? resolve
        case let .snapshot(value): snapshot = value
        }
        if region != nil { morphSource = nil }
        if morphSource == nil, snapshot == nil, region == nil, let owner = LoomModalMorphContext.consumeOwner() { morphSource = { [weak owner] in owner } }
        (controller as? LoomScreenModal)?.presentationWindow = window
        let record = ModalChromeRecord()
        record.press = Platform.current.input.pressEvent(in: window, at: window.pointerLocation)?.locationInWindow
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak record] in record?.press = nil }
        self.init(content: controller, window: window.native(), animated: animated, isOverlay: isOverlay, appear: animationType, parentView: Self.parentViewRedirect?(window),
                  morphSource: morphSource, morphSnapshot: snapshot.map { ($0.image, $0.screenRect) }, morphRegion: region, hostState: record)
        window.onCloseModals(LoomModals.windowCloses)
    }
    var record: ModalChromeRecord? { hostState as? ModalChromeRecord }
    private var presentable: ModalPresentable? { content as? ModalPresentable }
    func waits(at event: PlatformInputEvent) -> Bool {
        !isClosing && rootView.view.superview == nil && record?.press.map { hypot($0.x - event.locationInWindow.x, $0.y - event.locationInWindow.y) < 8 } == true
    }
    public var window: HandlerWindow { presentingWindow as! HandlerWindow }
    var overlayPresentation: ModalOverlay? { attachment as? ModalOverlay }
    func updateChrome(theme: Bool = false, resizes: Bool = false, forced: Bool = false, animated: Bool = false) {
        guard let controller = presentable else { return }
        let record = record ?? ModalChromeRecord()
        hostState = record
        let opens = record.page == nil, page = controller.chromeFacts
        guard theme || forced || page != record.page else { return }
        record.page = page
        let dim = controller.background, runtime = rootView.loomView.runtime
        let look: LoomRecord = ["dim": .string(dim.loomSRGBHex), "dimAlpha": .double(Double(dim.alphaComponent)), "edgeBlur": .bool(Platform.current.glass.blurEnabled), "below": .bool(controller.contentBelowBackground)]
        runtime.handle("read", [.record(page.merging(look))])
        guard case let .record(answer)? = runtime.value(of: "chrome") else { return }
        let height = record.footer?["height"], recolored = answer["tokens"] != record.answer["tokens"] || answer["container"] != record.answer["container"]
        record.answer = answer
        if theme || recolored, case let .record(tokens)? = answer["tokens"] {
            rootView.loomView.images = (controller as? LoomScreenModal)?.currentPage.images
            rootView.loomView.update(theme: LoomModals.baseContext(controller, tokens: tokens, container: answer["container"]))
        }
        let values = record.values.dictionary, requested = (answer["size"]?.asList ?? []).compactMap(\.asDouble)
        if opens { rootView.set(values) }
        else if resizes, requested.count == 2, controller.dynamicSize || NSMakeSize(requested[0], requested[1]) != size { resize(to: NSMakeSize(requested[0], requested[1]), animated: animated, values: values) }
        else if height != record.footer?["height"] { resize(to: size, animated: true, values: values) }
        else { apply(values) }
        controller.chromeDidChange(answer)
    }
    public func updateHeader(animated: Bool) {
        updateChrome()
        guard animated, presentable != nil else { return }
        rootView.play("retitle", [.int((presentable as? LoomNavigationHost)?.stack.count ?? 1), .bool(Platform.current.accessibility.reduceMotion)], onto: ["title": ["modal.title", "modal.subtitle"]])
    }
    public func close(animationType: ModalAnimationCloseBehaviour = .common) { dismiss(animationType) }
    func setHeaderActive(_ active: Bool, animated: Bool) { rootView.set(["active": .bool(active), "edgeMotion": .bool(animated)]) }
}

extension LoomModals {
    static let installEngineHost: Void = {
        var host = LoomDocumentModal.host
        host.bind = { window, owner, bindings, content in
            guard let window = window as? HandlerWindow else { return }
            let priority = (content as? LoomScreenModal)?.responderPriority ?? .modal
            window.set(.mouseDown, with: owner, priority: priority) { [weak modal = owner as? LoomDocumentModal] in modal?.waits(at: $0) == true ? .invoked : .rejected }
            if bindings.responder != nil { window.set(responder: { nil }, with: owner, priority: priority) }
            if let responder = bindings.responder { window.set(responder: responder, with: owner, priority: priority, ignoreKeys: [.Home, .End, .PageUp, .PageDown]) }
            if let any = bindings.any { window.set(.All, nil, with: owner, priority: priority) { _ in any().handled } }
            if let escape = bindings.escape { window.set(.Escape, nil, with: owner, priority: priority) { _ in escape().handled } }
            if let enter = bindings.enter { window.set(.Return, nil, with: owner, priority: priority) { _ in enter().handled } }
            if let pointer = bindings.pointer { window.set(.mouseDown, with: owner, priority: priority) { _ in pointer().handled } }
            if let press = bindings.closingPress {
                (owner as? LoomDocumentModal)?.rootView.redirectsMouse = true
                for type in [PlatformEventKind.mouseDown, .rightMouseDown, .scroll] {
                    window.set(type, with: owner, priority: .supreme) { if $0.kind != .scroll || $0.momentumScrollPhase == .none && ($0.scrollingDeltaX != 0 || $0.scrollingDeltaY != 0) { press() }; return .rejected }
                }
            }
        }
        host.unbind = { window, owner in (window as? HandlerWindow)?.removeAllHandlers(for: owner) }
        host.inset = { ($0 as? HandlerWindow)?.modalInset ?? 0 }
        host.controlShape = { LoomModalMorph.controlShape($0, coverageRatio: ContainerLayout.metric("sourceCoverage")) }
        host.arrowCursor = { Platform.current.cursor.set(.arrow) }
        LoomDocumentModal.host = host
    }()
}
