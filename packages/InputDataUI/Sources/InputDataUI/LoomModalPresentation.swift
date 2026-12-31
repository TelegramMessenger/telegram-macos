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
    static func document(for screen: String?) -> Document? { currentDocument.map { skinned?($0, screen) ?? $0 } }
    static func refreshLayerChrome() {
        for modal in LoomDocumentModal.presented {
            guard let controller = modal.content as? LoomNavigationHost, controller.hidesBarChromeAboveRoot,
                  let chrome = document(for: controller.chromeScreenId), chrome != currentDocument,
                  modal.rootView.loomView.pageDocument != chrome else { continue }
            modal.rootView.set(["titleSlide": .int(0), "dimMotion": .null])
            modal.rootView.loomView.update(context: ModalChromeState.context(controller: controller, interactions: modal.interactions), document: chrome)
            modal.updateAppearance()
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
    static func baseContext(_ look: PresentationTheme) -> LoomUIContext {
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

public struct ModalHeaderBadge: Equatable {
    let text: String
    let background, foreground: PlatformColor
}

public struct ModalHeaderData {
    public let title, subtitle: String?
    public internal(set) var image: LoomPixelImage?
    public let handler: (() -> Void)?
    public let isCloseButton: Bool
    public let accessibilityLabel: String?
    let badge: ModalHeaderBadge?
    let letter: Value
    var actionState: LoomRecord = [:]
    public init(title: String? = nil, subtitle: String? = nil, image: LoomPixelImage? = nil, handler: (() -> Void)? = nil, isCloseButton: Bool = true, accessibilityLabel: String? = nil, badge: ModalHeaderBadge? = nil, letter: Value = .null) {
        (self.title, self.subtitle, self.image, self.handler, self.isCloseButton, self.accessibilityLabel, self.badge, self.letter) = (title, subtitle, image, handler, isCloseButton, accessibilityLabel, badge, letter)
    }
}

public struct ModalTheme {
    let text, grayText, background, border, accent, listBackground: PlatformColor
    let hideUnactiveText: Bool
    public init(text: PlatformColor = presentation.colors.text, grayText: PlatformColor = presentation.colors.grayText, background: PlatformColor = .clear, border: PlatformColor = presentation.colors.border, accent: PlatformColor = presentation.colors.accent, listBackground: PlatformColor = presentation.colors.listBackground, hideUnactiveText: Bool = false) {
        (self.text, self.grayText, self.background, self.border, self.accent, self.listBackground, self.hideUnactiveText) = (text, grayText, background, border, accent, listBackground, hideUnactiveText)
    }
    public init(presentation: PresentationTheme) {
        let colors = presentation.colors
        self.init(text: colors.text, grayText: colors.grayText, background: colors.background, border: colors.border, accent: colors.accent, listBackground: colors.listBackground)
    }
}

public protocol ModalPresentable: LoomDocumentModalContent, LoomPresentable {
    var modal: LoomDocumentModal? { get set }
    var agentScreen: LoomScreenReport { get }
    var modalTheme: ModalTheme { get }
    var modalInteractions: ModalInteractions? { get }
    var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? { get }
    var headerOverlaysContent: Bool { get }
    var hasBorder: Bool { get }
    var closable: Bool { get }
    var contentBelowBackground: Bool { get }
    var headerEdgeOnlyWhenActive: Bool { get }
    var shouldCloseAllTheSameModals: Bool { get }
    var background: PlatformColor { get }
    var containerBackground: PlatformColor { get }
    var isVisualEffectBackground: Bool { get }
    var isFullScreen: Bool { get }
    var cornerRadius: CGFloat { get }
    var chromeScreenId: String? { get }
    var chromePlacement: Value? { get }
    var redirectMouseAfterClosing: Bool { get }
    var dynamicSize: Bool { get }
    var handleAllEvents: Bool { get }
    func becomeFirstResponder() -> Bool?
    func escapeKeyAction() -> KeyHandlerResult
    func returnKeyAction() -> KeyHandlerResult
    func close(animationType: ModalAnimationCloseBehaviour)
    func modalBackgroundClick()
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

struct ModalFooterState: Equatable {
    var title: String
    var subtitle: String?, image: LoomPixelImage?
    var enabled = true, extraEnabled = true
    var hidden = false, loading = false, destructive = false, shadow = false, cancelDestructive = false
    var badge = "", extraImage = ""
    var imageInset: CGFloat = 6
    var accent, accentText: PlatformColor?
}

public class ModalInteractions {
    let accept, cancel: (() -> Void)?
    let drawBorder, alignCancelLeft, singleButton: Bool
    public fileprivate(set) var height: CGFloat
    public let extraAction: (() -> Void)?
    let inset: CGFloat
    public var contentFlowsBehind = true, shadowAsContentMask = true, showsShadow = true
    public var glassButtons = false
    var filledCancel = false
    fileprivate var customTheme: () -> ModalTheme
    let footerView: LoomView?
    private(set) var footerState: ModalFooterState
    let cancelTitle: String?
    var changed: (() -> Void)?
    public var acceptTitle: String {
        get { footerState.title }
        set { updateFooter { $0.title = newValue } }
    }
    public init(acceptTitle: String, accept: (() -> Void)? = nil, cancelTitle: String? = nil, cancel: (() -> Void)? = nil, drawBorder: Bool = false, height: CGFloat? = nil, inset: CGFloat = 0, alignCancelLeft: Bool = false, singleButton: Bool = false, footerView: LoomView? = nil, extraAction: (() -> Void)? = nil, customTheme: @escaping () -> ModalTheme = { .init() }) {
        (self.drawBorder, self.accept, self.cancel) = (drawBorder, accept, cancel)
        self.footerState = ModalFooterState(title: acceptTitle)
        self.cancelTitle = cancelTitle
        self.height = height ?? LoomModals.metric("footerHeight", screen: nil)
        (self.inset, self.alignCancelLeft, self.singleButton, self.customTheme, self.footerView, self.extraAction) = (inset, alignCancelLeft, singleButton, customTheme, footerView, extraAction)
    }
    func updateFooter(_ f: (inout ModalFooterState) -> Void) {
        let previous = footerState
        f(&footerState)
        if footerState != previous { changed?() }
    }
}

final class ModalChromeRecord {
    var themeBinding: LoomChromeTheme?
    let interactions: ModalInteractions?
    var press: CGPoint?
    var appliedBadge: ModalHeaderBadge?
    var appliedFooterColors: [PlatformColor?]
    init(interactions: ModalInteractions?, badge: ModalHeaderBadge?) {
        (self.interactions, appliedBadge, appliedFooterColors) = (interactions, badge, ModalChromeState.footerColors(interactions))
    }
}

enum ModalChromeState {
    static func images(controller: ModalPresentable, interactions: ModalInteractions?) -> [String: LoomPixelImage] {
        let header = controller.modalHeader
        return ["modal.left": header?.left?.image, "modal.right": header?.right?.image, "modal.acceptImage": interactions?.footerState.image].compactMapValues { $0 }
    }
    static func initialState(controller: ModalPresentable, interactions: ModalInteractions?, images: [String: LoomPixelImage], bounds: NSSize, size: NSSize) -> [String: Value] {
        let surface = ContainerLayout.evaluate("surface", [.bool(controller.isFullScreen), .bool(controller.containerBackground == .clear),
            .bool(controller.contentBelowBackground), .bool(controller.hasBorder), .bool(controller.isVisualEffectBackground),
            .double(controller.background.alphaComponent)])
        return chromeValues(controller: controller, interactions: interactions, images: images).merging([
            "requested": LoomDocumentModal.requested(size), "full": .bool(controller.isFullScreen),
            "radius": .double(Double(controller.cornerRadius)), "pixel": .double(Double(System.pixel)),
            "bordered": surface["bordered"]!, "shadowed": surface["shadowed"]!, "filled": surface["filled"]!,
            "dimAlpha": .double(controller.background.alphaComponent), "motionStyle": .record(LoomDocumentModal.metrics),
            "dimmed": surface["dimmed"]!, "blur": .bool(controller.isVisualEffectBackground), "isolatedDim": .bool((controller as? LoomScreenModal)?.meta["backdrop"]?.asString == "isolatedDim"),
            "below": .bool(controller.contentBelowBackground), "placement": controller.chromePlacement ?? .null,
            "bw": .double(Double(bounds.width)), "bh": .double(Double(bounds.height)),
        ]) { $1 }
    }
    static func chromeValues(controller: ModalPresentable, interactions: ModalInteractions?, images: [String: LoomPixelImage]) -> [String: Value] {
        let page = (controller as? LoomNavigationHost)?.controller as? LoomScreenController
        return [
            "layerListHeight": .double(Double(page?.listHeight ?? 0)), "fitLayer": page?.meta["fitLayer"] ?? .bool(false),
            "header": headerValue(controller: controller, images: images, page: page),
            "headerH": .double(page?.boxHeaderHeight ?? LoomModals.metric("headerHeight", screen: controller.chromeScreenId)),
            "headerOverlay": .bool(controller.headerOverlaysContent),
            "footer": footerValue(interactions: interactions),
            "edgeOnlyActive": .bool(controller.headerEdgeOnlyWhenActive),
            "edgeBlur": .bool(Platform.current.glass.blurEnabled), "edgeMotion": .bool(false),
            "hideTitle": .bool(controller.modalTheme.hideUnactiveText),
            "cancelTitle": .string(localizedString("Modal.Cancel")),
        ]
    }
    static func footerColors(_ interactions: ModalInteractions?) -> [PlatformColor?] { [interactions?.footerState.accent, interactions?.footerState.accentText] }
    static func context(controller: ModalPresentable, interactions: ModalInteractions?) -> LoomUIContext {
        let look = (LoomSkinHost.official ? (controller as? LoomScreenModal)?.presentation : nil) ?? presentation
        var context = LoomModals.baseContext(look)
        let pres = controller.modalTheme
        let accent = interactions?.footerState.accent ?? pres.accent
        let badge = controller.modalHeader?.center?.badge
        let overrides: [String: PlatformColor] = [
            "text": pres.text, "secondary": pres.grayText, "accent": accent,
            "accentText": interactions?.footerState.accentText ?? (accent == look.colors.accent ? look.colors.underSelectedColor : accent.readableInk),
            "background": pres.background, "listBackground": pres.listBackground, "border": pres.border,
            "modalDim": controller.background, "modalContainer": controller.containerBackground,
            "modalBorder": pres.grayText.withAlphaComponent(ContainerLayout.metric("border")),
            "modalCancelFill": pres.text.withAlphaComponent(ContainerLayout.metric("cancel")),
            "modalCancelFillHighlight": pres.text.withAlphaComponent(ContainerLayout.metric("highlight")),
            "red": look.colors.redUI, "modalBadge": badge?.background ?? .clear, "modalBadgeText": badge?.foreground ?? .clear,
        ]
        for (name, color) in overrides { context.theme.colors[name] = color.cgColor }
        return context
    }
    private static func contrast(_ color: PlatformColor) -> LoomRecord { ContainerLayout.evaluate("contrast", [.double(color.sRGB.lightness)]) }
    private static func headerButton(_ data: ModalHeaderData?, side: String, images: [String: LoomPixelImage], glass: Value) -> Value {
        guard let data else { return .null }
        let image = images[side == "left" ? "modal.left" : "modal.right"]
        let facts: Value = .record(["label": data.accessibilityLabel.map(Value.string) ?? .null, "letter": data.letter,
            "hasImage": .bool(data.image != nil), "title": data.title.map(Value.string) ?? .null, "close": .bool(data.isCloseButton),
            "width": .double(Double(image?.backingSize.width ?? 0)), "glass": glass])
        return .record(ContainerLayout.evaluate("button", [facts, .bool(side == "left"), .string(localizedString("VoiceOver.Common.Close")),
            .string(localizedString("VoiceOver.Common.Back")), .double(ContainerLayout.metric("button"))]).merging(data.actionState))
    }
    private static func headerValue(controller: ModalPresentable, images: [String: LoomPixelImage], page: LoomScreenController?) -> Value {
        guard let header = controller.modalHeader else { return .null }
        let glass = contrast(controller.modalTheme.listBackground)["glass"]!, surface: Value = (page?.meta ?? (controller as? LoomScreenModal)?.meta)?["headerSurface"] ?? .null
        return .record([
            "directory": page?.currentState["directoryId"] ?? .null, "box": .bool(controller is LoomNavigationHost), "surface": surface,
            "title": header.center?.title.map(Value.string) ?? .string(""),
            "subtitle": header.center?.subtitle.map(Value.string) ?? .string(""),
            "left": headerButton(header.left, side: "left", images: images, glass: glass),
            "right": headerButton(header.right, side: "right", images: images, glass: glass),
            "badge": header.center?.badge.map { .record(["text": .string($0.text)]) } ?? .null
        ])
    }
    static func footerValue(interactions: ModalInteractions?) -> Value {
        guard let interactions else { return .null }
        let state = interactions.footerState
        let footerSize = interactions.footerView?.frame.size ?? .zero
        return .record(ContainerLayout.evaluate("footer", [.record([
            "subtitle": .string(state.subtitle ?? ""), "label": .string(state.title),
            "busyLabel": .string(localizedString("VoiceOver.Common.Loading")),
            "enabled": .bool(state.enabled), "hidden": .bool(state.hidden), "loading": .bool(state.loading), "destructive": .bool(state.destructive),
            "image": .string(state.image == nil ? "" : "modal.acceptImage"), "badge": .string(state.badge),
            "imageInset": .double(Double(state.imageInset)), "imageTrailing": .bool(false), "shadow": .bool(state.shadow),
            "cancel": .string(interactions.cancelTitle ?? ""), "cancelDestructive": .bool(state.cancelDestructive),
            "cancelStyle": .string(interactions.filledCancel ? "filled" : "glass"),
            "glass": contrast(interactions.customTheme().listBackground)["glass"]!,
            "cancelLeft": .bool(interactions.alignCancelLeft), "single": .bool(interactions.singleButton),
            "glassButtons": .bool(interactions.glassButtons), "hasCancel": .bool(interactions.cancelTitle != nil),
            "height": .double(Double(interactions.height)), "inset": .double(Double(interactions.inset)),
            "extra": .string(state.extraImage), "extraEnabled": .bool(state.extraEnabled),
            "border": .bool(interactions.drawBorder), "flowsBehind": .bool(interactions.contentFlowsBehind),
            "contentMask": .bool(interactions.shadowAsContentMask), "showsShadow": .bool(interactions.showsShadow),
            "footerView": .bool(interactions.footerView != nil), "footerWidth": .double(Double(footerSize.width)), "footerHeight": .double(Double(footerSize.height)),
        ])]))
    }
    static func keyResult(_ result: KeyHandlerResult) -> LoomDocumentModal.KeyResult {
        switch result { case .invoked: .invoked; case .rejected: .rejected; case .invokeNext: .invokeNext }
    }
    static func handlerResult(_ result: LoomDocumentModal.KeyResult) -> KeyHandlerResult {
        switch result { case .invoked: .invoked; case .rejected: .rejected; case .invokeNext: .invokeNext }
    }
}

public extension ModalPresentable {
    var modalTheme: ModalTheme { .init() }
    var headerOverlaysContent: Bool { false }
    var hasBorder: Bool { false }
    var contentBelowBackground: Bool { false }
    var headerEdgeOnlyWhenActive: Bool { false }
    var isVisualEffectBackground: Bool { false }
    var isFullScreen: Bool { false }
    var chromePlacement: Value? { nil }
    var redirectMouseAfterClosing: Bool { false }
    var handleAllEvents: Bool { true }
    var containerBackground: PlatformColor { presentation.colors.background }
    var modalCornerRadius: CGFloat { cornerRadius }
    var modalBackgroundColor: LoomColor? { containerBackground.cgColor }
    func modalDidResize(_ size: NSSize, animated: Bool) {}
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
        let interactions = (modal?.hostState as? ModalChromeRecord)?.interactions
        var traits = LoomDocumentModal.Traits()
        (traits.handlesAllEvents, traits.redirectsMouse) = (handleAllEvents, redirectMouseAfterClosing)
        (traits.closable, traits.fullScreen, traits.contentBelow, traits.dynamicSize) = (closable, isFullScreen, contentBelowBackground, dynamicSize)
        traits.placed = chromePlacement != nil
        traits.visualEffect = isVisualEffectBackground
        traits.accepts = interactions?.accept != nil
        traits.cancels = interactions?.cancel != nil
        traits.focus = (self as? LoomNavigationHost).map { $0.controller.becomeFirstResponder() } ?? becomeFirstResponder()
        return traits
    }
    func modalChrome(bounds: NSSize) -> LoomDocumentModal.Chrome {
        LoomView.busyLoadingText = localizedString("VoiceOver.Common.Loading")
        LoomView.busyDoneText = localizedString("VoiceOver.Common.Done")
        let interactions = modalInteractions
        let images = ModalChromeState.images(controller: self, interactions: interactions)
        guard let document = LoomModals.document(for: chromeScreenId) else { fatalError("modal.chrome.loomb is missing from InputDataUI's resources") }
        return LoomDocumentModal.Chrome(document: document,
            state: ModalChromeState.initialState(controller: self, interactions: interactions, images: images, bounds: bounds, size: modalSize),
            context: ModalChromeState.context(controller: self, interactions: interactions), images: images, footerView: interactions?.footerView)
    }
    func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult? {
        switch action {
        case "askEscape":
            let navigation = self as? LoomNavigationHost
            let result = navigation?.modalOptions.onEscape?() ?? navigation?.controller.escapeKeyAction() ?? escapeKeyAction()
            if result == .rejected {
                if let navigation, navigation.stack.count > 1 { navigation.back() } else { _ = modal.route("rejected") }
            }
        case "askReturn":
            return ModalChromeState.keyResult((self as? LoomNavigationHost)?.controller.returnKeyAction() ?? returnKeyAction())
        case "headerButton":
            if arguments.first?.asString == "close" { leaveStack { modal.dismiss() }; return nil }
            let header = modalHeader
            guard let button = arguments.first?.asString == "left" ? header?.left : header?.right else { return nil }
            if let handler = button.handler { modal.rootView.loomView.performHeaderAction(arguments.first?.text ?? "right", handler) }
            else if let navigation = self as? LoomNavigationHost {
                if button.isCloseButton { leaveStack { modal.dismiss() } } else { navigation.back() }
            }
        case "accept", "footerAccept": modal.interactions?.accept?()
        case "cancel", "footerCancel": modal.interactions?.cancel?() ?? close(animationType: .common)
        case "extra": modal.interactions?.extraAction?()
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
    public var closable: Bool { modalOptions.isClosable }
    public var headerOverlaysContent: Bool { modalOptions.chromeScreen != nil }
    public var shouldCloseAllTheSameModals: Bool { true }
    public var background: PlatformColor { modalOptions.dynamicBackground?() ?? PlatformColor(UInt32(ContainerLayout.metric("dimRGB")), ContainerLayout.metric("dim")) }
    public var cornerRadius: CGFloat { modalOptions.radius ?? (modalOptions.fillsWindow ? 0 : ContainerLayout.metric("modalCorner")) }
    public var chromeScreenId: String? { modalOptions.chromeScreen }
    public var chromePlacement: Value? { modalOptions.placement }
    public var dynamicSize: Bool { modalOptions.fillsWindow }
    public var modalInteractions: ModalInteractions? { modalOptions.chromeFooter }
    public var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? { modalOptions.header }
    public var modalFrame: NSRect { get { _frameRect } set { _frameRect = newValue } }
    public var modalSize: NSSize { frame.size }
    public func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) {
        self.modal = modal
        guard let modal else { return }
        modal.record?.themeBinding = LoomChromeTheme { [weak self, weak modal] theme in
            guard let modal, !modal.isClosing else { return }
            self?.applyAppearance(theme)
            modal.updateChrome(refreshTheme: true)
        }
        storedWindow = (window as? HandlerWindow)?.native()
        barHeight = 0
    }
    public func modalLoad() { loadViewIfNeeded() }
    public func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void {
        let disposable = (controller.ready.get() |> take(1)).start(next: { _ in ready() })
        return { disposable.dispose() }
    }
    public func modalWillAppear() { viewWillAppear(true); dimWindowControls(true) }
    public func modalDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func modalWillDisappear() { viewWillDisappear(true); dimWindowControls(false) }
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
        let interactions = controller.modalInteractions
        let record = ModalChromeRecord(interactions: interactions, badge: controller.modalHeader?.center?.badge)
        record.press = Platform.current.input.pressEvent(in: window, at: window.pointerLocation)?.locationInWindow
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak record] in record?.press = nil }
        interactions?.changed = { [weak controller] in controller?.modal?.updateChrome() }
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
    public var interactions: ModalInteractions? { record?.interactions }
    var overlayPresentation: ModalOverlay? { attachment as? ModalOverlay }
    func updateChrome(refreshTheme: Bool = false, size: NSSize? = nil, animated: Bool = false) {
        guard let controller = presentable, let record else { return }
        let badge = controller.modalHeader?.center?.badge
        let footerColors = ModalChromeState.footerColors(record.interactions), button = rootView.images["modal.right"]
        rootView.images = ModalChromeState.images(controller: controller, interactions: record.interactions)
        if refreshTheme || button !== rootView.images["modal.right"] || badge != record.appliedBadge || footerColors != record.appliedFooterColors {
            (record.appliedBadge, record.appliedFooterColors) = (badge, footerColors)
            var context = ModalChromeState.context(controller: controller, interactions: record.interactions)
            let lookup = context.theme.images
            context.theme.images = { [weak rootView] name in rootView?.images[name] ?? lookup?(name) }
            rootView.loomView.update(theme: context)
        }
        let values = ModalChromeState.chromeValues(controller: controller, interactions: record.interactions, images: rootView.images)
        if let size { resize(to: size, animated: animated, values: values) } else { apply(values) }
    }
    public func updateHeader(animated: Bool) {
        updateChrome()
        guard animated, presentable != nil else { return }
        rootView.play("retitle", [.int((presentable as? LoomNavigationHost)?.stack.count ?? 1), .bool(Platform.current.accessibility.reduceMotion)], onto: ["title": ["modal.title", "modal.subtitle"]])
    }
    public func setInteractionHeight(height: CGFloat) {
        interactions?.height = height
        resize(to: size, animated: true, values: ["footer": ModalChromeState.footerValue(interactions: interactions)])
    }
    public func updateAppearance() {
        guard let controller = presentable else { return }
        rootView.images = ModalChromeState.images(controller: controller, interactions: interactions)
        rootView.update(context: ModalChromeState.context(controller: controller, interactions: interactions))
        apply(ModalChromeState.initialState(controller: controller, interactions: interactions, images: rootView.images, bounds: rootView.bounds.size, size: size))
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
            if let any = bindings.any { window.set(.All, nil, with: owner, priority: priority) { _ in ModalChromeState.handlerResult(any()) } }
            if let escape = bindings.escape { window.set(.Escape, nil, with: owner, priority: priority) { _ in ModalChromeState.handlerResult(escape()) } }
            if let enter = bindings.enter { window.set(.Return, nil, with: owner, priority: priority) { _ in ModalChromeState.handlerResult(enter()) } }
            if let pointer = bindings.pointer { window.set(.mouseDown, with: owner, priority: priority) { _ in ModalChromeState.handlerResult(pointer()) } }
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
