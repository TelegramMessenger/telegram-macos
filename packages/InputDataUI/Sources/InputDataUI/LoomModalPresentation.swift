import SwiftSignalKit
import AppAnalytics
import Foundation
import LoomApp; import LoomCore
import LoomUI
@_exported import class LoomUI.LoomSpinnerBinding
import PlatformServices; import Colors; import FoundationUtils; import TelegramTheme
import TelegramContext; import TelegramCore; import Localization

public struct LoomModalStyle: Equatable {
    fileprivate var motion: String, source: CGRect? = nil
    public var overlay = false, animated = true
    public static let sheet = LoomModalStyle(motion: "bottom")
    public static let alert = LoomModalStyle(motion: "scale")
    public static let fade = LoomModalStyle(motion: "alpha")
    public static let background = LoomModalStyle(motion: "background")
    public static let overlay = sheet.overlaid
    public static let named = ["sheet": sheet, "alert": alert, "fade": fade, "overlay": overlay]
    public static func scale(from rect: CGRect) -> LoomModalStyle { LoomModalStyle(motion: "rect", source: rect) }
    public var overlaid: LoomModalStyle { LoomModalStyle(motion: motion, source: source, overlay: true, animated: animated) }
    public func animated(_ animated: Bool) -> LoomModalStyle { LoomModalStyle(motion: motion, source: source, overlay: overlay, animated: animated) }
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
        let navigation = controller as? LoomNavigationHost, standalone = navigation == nil || navigation?.chromePlacement != nil
        for modal in LoomModals.stack where (replacesSameClass ?? standalone) && overlayPresentation == nil && modal.overlayPresentation == nil {
            if let presented = modal.content, type(of: presented) == type(of: controller), [presented, controller].allSatisfy({ ($0 as? LoomScreenModal)?.isPassive != false }) { modal.close() }
        }
        if !style.overlay, let box = controller as? LoomScreenModal, box.presentation == nil, let look = LoomModals.look(over: window) { (box.presentation, box.screen.presentationOverride) = (look, look) }
        guard let modal = LoomModalSheet(controller, for: window, style: style, source: morphRegion.map(LoomModalSource.region) ?? source, over: overlayPresentation) else { return false }
        overlayPresentation?.onClose(LoomModals.windowCloses)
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
        for modal in sheets {
            guard let content = modal.content else { continue }
            Platform.current.compositor.openImplicit()
            modal.view?.reload(context: baseContext(content), document: Self.document(for: content.chromeScreenId) ?? document)
            modal.fitContent()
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
        for modal in sheets {
            guard let controller = modal.content as? LoomNavigationHost, controller.hidesBarChromeAboveRoot,
                  let chrome = document(for: controller.chromeScreenId), chrome != currentDocument,
                  let view = modal.view, view.runtime.document != chrome else { continue }
            modal.set(["titleSlide": .int(0), "dimMotion": .null])
            view.update(context: baseContext(controller), document: chrome)
            modal.set(chromeGeometry(controller, size: modal.size))
            modal.updateChrome(theme: true)
        }
    }
    static func chromeGeometry(_ content: ModalPresentable, size: NSSize) -> [String: Value] {
        ["requested": LoomDocumentModal.requested(size), "radius": .double(Double(content.cornerRadius)), "pixel": .double(Double(System.pixel)),
         "motionStyle": .record(LoomDocumentModal.metrics), "placement": (content as? LoomNavigationHost)?.chromePlacement ?? .null]
    }
    public static func metric(_ key: String, screen: String?) -> CGFloat { CGFloat(document(for: screen)?.meta[key]?.asDouble ?? 0) }
    private static var cachedContext: (theme: ObjectIdentifier, skin: Int, value: LoomUIContext)?
    public static let darkStages = NSHashTable<AnyObject>.weakObjects()
    static func isStage(_ window: PlatformWindow) -> Bool { darkStages.contains(window) || controllers(in: window).contains { darkStages.contains($0) } }
    static func look(over window: PlatformWindow) -> TelegramPresentationTheme? {
        guard LoomSkinHost.official else { return nil }
        return (controllers(in: window).last as? LoomScreenModal)?.presentation ?? (isStage(window) ? darkAppearance : nil)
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
    public static let stackDidChange = LoomDocumentModal.stackDidChange
    fileprivate static let backdrop = ValuePipe<(HandlerWindow, NSPoint)>()
    public static var backdropDismissals: Signal<(HandlerWindow, NSPoint), NoError> { backdrop.signal() }
    public static var sheets: [LoomModalSheet] { LoomDocumentModal.presented.compactMap { $0 as? LoomModalSheet } }
    fileprivate static var stack: [LoomModalSheet] { sheets.filter { $0.card?.isNotice != true } }
    private static func presented(in window: PlatformWindow?, of modals: [LoomModalSheet] = stack) -> [LoomModalSheet] { modals.filter { modal in window.map { ($0 as? HandlerWindow).map(modal.isPresented) ?? false } ?? true } }
    private static func closable(in window: PlatformWindow?) -> [LoomModalSheet] { presented(in: window).filter { $0.content?.closable == true } }
    private static func blocker(in window: HandlerWindow) -> LoomModalSheet? { sheets.last { $0.blocksContentInteraction && $0.isPresented(in: window) } }
    public static func has(in window: PlatformWindow? = nil) -> Bool { !presented(in: window).isEmpty }
    public static func blocksContent(in window: PlatformWindow, of page: LoomScreenHost? = nil) -> Bool {
        guard let window = window as? HandlerWindow, let top = blocker(in: window) else { return false }
        return page.map { page in page.popover == nil && top.content.map { !page.view.isDescendant(of: $0.view) } ?? true } ?? true
    }
    public static func pageKey<Event>(in window: HandlerWindow, of page: LoomScreenHost? = nil, _ action: @escaping (Event) -> KeyHandlerResult) -> (Event) -> KeyHandlerResult {
        { [weak window, weak page] event in window.map { blocksContent(in: $0, of: page) } == false ? action(event) : .rejected }
    }
    public static func recordsKey(_ event: PlatformInputEvent, for view: (any LoomPageView)?) -> Bool {
        guard let view, let window = view.window as? HandlerWindow, event.hostWindow === window else { return false }
        guard let top = blocker(in: window) else { return true }
        return top.content.map { view.isDescendant(of: $0.view) } ?? false
    }
    public static func controllers(in window: PlatformWindow) -> [ModalPresentable] {
        stack.filter { $0.window === window }.compactMap(\.content)
    }
    public static func holds(_ window: PlatformWindow) -> Bool {
        window.hasSheet || Platform.current.filePanels.isOpen(over: window) || controllers(in: window).contains { $0.modal?.isClosing == false }
    }
    public static func hasDialog(in window: PlatformWindow) -> Bool { presented(in: window).contains { $0.card?.isPassive != true } }
    public static func find<T: AnyObject>(_ type: T.Type, above controller: AnyObject? = nil) -> T? {
        let stack = stack.filter { $0.card?.isPassive != true }.compactMap(\.content), first = stack.firstIndex { $0 === controller }.map { $0 + 1 } ?? 0
        return stack[first...].first { ObjectIdentifier(Swift.type(of: $0)) == ObjectIdentifier(type) } as? T
    }
    public static func keep(_ page: AnyObject, in window: PlatformWindow) { controllers(in: window).forEach { ($0 as? LoomScreenModal)?.keptPages.append(page) } }
    public static func closeAll(in window: PlatformWindow? = nil) { closable(in: window).forEach { $0.close() } }
    static func windowCloses(_ window: PlatformWindow) { presented(in: window, of: sheets).filter { $0.card?.isNotice == true }.forEach { $0.close(animationType: .none) }; closeAll(in: window) }
    public static func closeAll(in window: PlatformWindow? = nil, then proceed: @escaping () -> Void) {
        let close = { closeAll(in: window); proceed() }
        if !asks(closable(in: window).flatMap { $0.content?.screens ?? [] }, then: close) { close() }
    }
    fileprivate static func asks(_ screens: [LoomScreenHost], then leave: @escaping () -> Void) -> Bool { screens.reversed().contains { ($0 as? LoomScreenController)?.asksBeforeLeaving(then: leave) == true } }
    public static func dismissAll(in window: PlatformWindow, then proceed: @escaping () -> Void = {}) {
        var boxes = closable(in: window).compactMap(\.content)
        func next() {
            guard let box = boxes.popLast() else { return proceed() }
            if let screen = box as? LoomScreenModal { return screen.dismissForNavigation(then: next) }
            box.modalBackgroundClick()
            next()
        }
        next()
    }
    public static func putAway(in window: PlatformWindow) { closable(in: window).forEach { if $0.overlayPresentation == nil, $0.content?.holdsInput == true { $0.view?.isHidden = true } else { $0.close() } } }
    public static func bringBack() { sheets.forEach { $0.view?.isHidden = false } }
}

public protocol ModalPresentable: LoomPresentable {
    var modal: LoomModalSheet? { get }
    var view: LoomPlatformView { get }
    var agentScreen: LoomScreenReport { get }
    var frame: NSRect { get }
    var closable: Bool { get }
    var background: PlatformColor { get }
    var cornerRadius: CGFloat { get }
    var chromeScreenId: String? { get }
    var chromePage: LoomScreenController? { get }
    var chromeFacts: LoomRecord { get }
    var dynamicSize: Bool { get }
    func viewWillAppear(_ animated: Bool)
    func viewDidAppear(_ animated: Bool)
    func viewWillDisappear(_ animated: Bool)
    func viewDidDisappear(_ animated: Bool)
    func becomeFirstResponder() -> Bool?
    func escapeKeyAction() -> KeyHandlerResult
    func returnKeyAction() -> KeyHandlerResult
    func modalAttach(_ modal: LoomModalSheet?)
    func applyAppearance(_ theme: AnyObject)
    func modalLayout(_ frame: NSRect, curve: LoomCurve?)
    func close(animationType: ModalAnimationCloseBehaviour)
    func modalBackgroundClick()
    func handlePrimary(directInput: Bool)
    func headerAction(_ name: String)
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

public typealias ModalMorphRegion = LoomDocumentModal.Region
public enum ModalAnimationCloseBehaviour { case common, noMorph, none }

extension LoomScreenController {
    func chromeFacts(_ meta: LoomRecord) -> LoomRecord {
        let state = LoomModals.pageState.compactMap { key in meta[key]?.asString.flatMap(slotValue).map { (key, $0) } }
        return ["meta": .record(meta), "state": .record(LoomRecord(pairs: state)), "title": .string(defaultBarTitle), "done": doneAction?.first ?? .null, "list": .double(Double(listHeight))]
    }
}

public extension ModalPresentable {
    var screens: [LoomScreenHost] { (self as? LoomNavigationHost)?.stack ?? (self as? LoomScreenModal).map { [$0.screen] + $0.pages } ?? [] }
    var holdsInput: Bool { screens.contains { ($0 as? LoomScreenController).map { $0.hasUnsavedInput || $0.meta["holdsInput"]?.isTruthy == true } == true } }
    func close() { close(animationType: .common) }
    func close(animationType: ModalAnimationCloseBehaviour) { modal?.close(animationType: animationType) }
    func modalBackgroundClick() { closeIfAllowed() }
    func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void {
        let presentation = DispatchWorkItem(block: ready), page = (self as? LoomNavigationHost)?.controller ?? screens[0]
        let disposable = (page.ready.get() |> take(1)).start(next: { [weak self] _ in
            guard let card = self as? LoomScreenModal, let modal = card.modal, card.meta["ready"] != nil else { return ready() }
            if card.dynamicSize, let size = modal.view?.bounds.size { card.modalMeasure(size) }
            DispatchQueue.main.async(execute: presentation)
        })
        return { disposable.dispose(); presentation.cancel() }
    }
    internal func closeIfAllowed() { if closable, modal?.isClosing == false { leaveStack { self.close() } } }
    internal var takesKeyboard: Value { ((self as? LoomNavigationHost).map { $0.controller.becomeFirstResponder() } ?? becomeFirstResponder()).map(Value.bool) ?? .null }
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
        case "close": leaveStack { self.modal?.close() }
        case "back": back()
        case "done": chromePage?.pressDone()
        case "boxMenu": chromePage?.handle(name)
        default: _ = chromePage?.performBarButton(name)
        }
    }
    public var modal: LoomModalSheet? { LoomModals.sheets.first { $0.content === self } }
    public func modalAttach(_ modal: LoomModalSheet?) {
        guard let modal else { return }
        storedWindow = modal.window.native()
        barHeight = 0
    }
    public func modalLayout(_ frame: NSRect, curve: LoomCurve?) { updateFrame(frame, curve: curve) }
}

extension LoomDocumentModal {
    public static var windowRedirect: ((HandlerWindow) -> HandlerWindow)?
    public static var parentViewRedirect: ((HandlerWindow) -> LoomPlatformView?)?
}

public final class LoomModalSheet: PageEvents {
    public let window: HandlerWindow, isOverlay: Bool
    public private(set) var content: ModalPresentable?
    public private(set) weak var view: (any LoomPageView)?
    public private(set) var isClosing = false
    public private(set) var size: NSSize
    private(set) var overlayPresentation: ModalOverlay?
    private(set) var blocksContentInteraction = false
    private(set) var answer: LoomRecord = [:]
    private let appearance = MetaDisposable()
    private let container = LoomHostView(frame: .zero)
    private lazy var slot = LoomViewSlot(container)
    private var facts: LoomRecord { didSet { view?.runtime.set("modal", .record(facts)) } }
    private var snapshot: LoomModalMorphContext.Snapshot?
    private var page: Page?
    private(set) var read: LoomRecord?
    private var isShown = false, stopWaiting: (() -> Void)?
    private var press: CGPoint?
    private var laid = NSSize.zero, curve: LoomCurve?, asked: (values: [String: Value], curve: LoomCurve?)?
    var card: LoomScreenModal? { content as? LoomScreenModal }
    private var navigation: LoomNavigationHost? { content as? LoomNavigationHost }
    fileprivate var responder: LoomFocusTarget? { navigation?.controller.firstResponder() ?? card?.firstResponder() }

    public init?(_ content: ModalPresentable, for window: HandlerWindow, style: LoomModalStyle = .sheet, source: LoomModalSource = .automatic, over overlay: ModalOverlay? = nil) {
        _ = LoomModals.installEngineHost
        guard let document = LoomModals.document(for: content.chromeScreenId) else { fatalError("modal.chrome.loomb is missing from InputDataUI's resources") }
        LoomPlatformView.busyLoadingText = localizedString("VoiceOver.Common.Loading")
        LoomPlatformView.busyDoneText = localizedString("VoiceOver.Common.Done")
        let host: LoomPlatformWindow = window.native(), parent = LoomDocumentModal.parentViewRedirect?(window), card = content as? LoomScreenModal, isFull = card?.isFullScreen == true
        if isFull, let bounds = (parent ?? host.contentView)?.bounds { card?.modalFrame = bounds }
        (self.content, self.window, isOverlay, overlayPresentation, size) = (content, window, style.overlay, overlay, content.frame.size)
        facts = ["motion": .string(style.motion), "from": style.source.map { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) } ?? .null, "wait": true, "animated": .bool(style.animated), "overlay": .bool(style.overlay), "redirects": .bool(card?.isPassive == true), "keys": .bool(card?.handleAllEvents != false), "focus": content.takesKeyboard]
        press = Platform.current.input.pressEvent(in: window, at: window.pointerLocation)?.locationInWindow
        container.isEventLess = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.press = nil }
        content.modalAttach(self)
        let state = LoomModals.chromeGeometry(content, size: size).merging(["full": .bool(isFull), "modal": .record(facts)]) { $1 }
        let destination = LoomPlatformView.destination(id: "modal.chrome", document: document, context: LoomModals.baseContext(content), frame: .zero, trust: .app, over: host, covering: parent, mount: mount)
        let environment = LoomApp.Environment(direction: LoomPlatformView.interfaceRightToLeft ? .rightToLeft : .leftToRight, reducedMotion: Platform.current.accessibility.reduceMotion)
        do { try opening(from: source) { _ = try LoomApp.open(document: "modal.chrome", in: destination, values: state, environment: environment, events: self) } } catch {
            content.modalAttach(nil)
            return nil
        }
        window.onCloseModals(LoomModals.windowCloses)
    }

    deinit { appearance.dispose() }

    private func opening(from source: LoomModalSource, _ open: () throws -> Void) rethrows {
        switch source {
        case .automatic: try open()
        case let .element(id, view):
            let location = view.popoverLocation(id)
            try LoomModalMorphContext.withRegion({ [weak view] in view.flatMap { host in location?().map { ModalMorphRegion(view: host, rect: $0) } } }, perform: open)
        case let .region(resolve): try LoomModalMorphContext.withRegion(resolve, perform: open)
        case let .snapshot(value):
            snapshot = value
            _ = LoomModalMorphContext.consumeOwner()
            try open()
        }
    }

    private func mount(_ host: LoomPlatformView) {
        guard let content, let view = host as? any LoomPageView else { return }
        self.view = view
        view.media = { element, _ -> LoomNativeControl? in element.image.hasPrefix("modal:content") ? self.slot : self.card?.footer?.platformView.map { LoomHostedControl($0) } }
        view.onUpdate = { [weak self] _ in self?.layout() }
        updateChrome()
        container.addSubview(content.view)
        guard card?.presentation == nil else { return }
        var applied = appAppearance
        appearance.set(appearanceSignal.start(next: { [weak self] next in
            guard let self, !isClosing, next != applied else { return }
            applied = next
            self.content?.applyAppearance(next.presentation)
            if navigation != nil { updateChrome(theme: true) }
        }))
    }

    public func show() {
        guard !isShown, !isClosing, stopWaiting == nil, let content else { return }
        let stop = content.modalWhenReady { [weak self] in self?.reveal() }
        if isClosing { stop() } else { stopWaiting = stop }
    }

    private func reveal() {
        guard !isClosing, facts["wait"] != nil, let content, let view else { return }
        if let snapshot { LoomModalMorphContext.register(image: snapshot.image, screenRect: snapshot.screenRect) }
        (facts["wait"], facts["focus"]) = (nil, content.takesKeyboard)
        view.updateNow()
    }

    public func close(animationType: ModalAnimationCloseBehaviour = .common) {
        guard !isClosing, let page else { return }
        (facts["animated"], facts["morphs"]) = (.bool(animationType != .none), .bool(animationType == .common))
        page.close()
    }

    public var containerView: LoomPlatformView? { container.superview }
    func isPresented(in window: HandlerWindow) -> Bool { self.window === window || covers(window) }
    func covers(_ window: HandlerWindow) -> Bool { overlayPresentation?.covers(window) == true }
    func waits(at event: PlatformInputEvent) -> Bool {
        !isClosing && view?.superview == nil && press.map { hypot($0.x - event.locationInWindow.x, $0.y - event.locationInWindow.y) < 8 } == true
    }
    private func dimControls(_ shown: Bool) {
        guard let content else { return }
        (overlayPresentation?.main ?? window).dimControls(alpha: shown && card?.isFullScreen != true ? content.background.alphaComponent : 0, for: ObjectIdentifier(content))
    }

    public func value(_ key: String) -> Value? { view?.runtime.value(of: key) }
    var values: LoomRecord { if case let .record(values)? = answer["values"] { values } else { [:] } }
    var footer: LoomRecord? { if case let .record(footer)? = values["footer"] { footer } else { nil } }

    func updateChrome(theme: Bool = false, resizes: Bool = false, forced: Bool = false, animated: Bool = false) {
        guard let content, let view else { return }
        let opens = read == nil, page = content.chromeFacts
        guard theme || forced || page != read else { return }
        read = page
        let dim = content.background
        let look: LoomRecord = ["dim": .string(dim.loomSRGBHex), "dimAlpha": .double(Double(dim.alphaComponent)), "edgeBlur": .bool(Platform.current.glass.blurEnabled), "below": .bool(card?.isPassive == true)]
        view.dispatch("read", [.record(page.merging(look))])
        guard case let .record(answer)? = value("chrome") else { return }
        let height = footer?["height"], recolored = answer["tokens"] != self.answer["tokens"] || answer["container"] != self.answer["container"]
        self.answer = answer
        if theme || recolored, case let .record(tokens)? = answer["tokens"] {
            view.images = card?.currentPage.images
            view.update(theme: LoomModals.baseContext(content, tokens: tokens, container: answer["container"]))
        }
        let values = values.dictionary, requested = (answer["size"]?.asList ?? []).compactMap(\.asDouble)
        if !opens, resizes, requested.count == 2, content.dynamicSize || NSMakeSize(requested[0], requested[1]) != size { resize(to: NSMakeSize(requested[0], requested[1]), animated: animated, values: values) }
        else if !opens, height != footer?["height"] { resize(to: size, animated: true, values: values) }
        else { set(values) }
        card?.chromeDidChange(answer)
    }

    public func updateHeader(animated: Bool) {
        updateChrome()
        guard animated, content != nil, let view else { return }
        Platform.current.compositor.openImplicit()
        view.dispatch("retitle", [.int(navigation?.stack.count ?? 1), .bool(Platform.current.accessibility.reduceMotion)])
        let style = LoomDocumentModal.metrics
        LoomKeyframePlayer.host.play("fade", [0, 1, style["resize"] ?? .null, style["resizeCurve"] ?? .null], ["modal.title", "modal.subtitle"].flatMap(view.attachmentLayers).map { .play("fade", on: $0) })
    }

    func setHeaderActive(_ active: Bool, animated: Bool) { set(["active": .bool(active), "edgeMotion": .bool(animated)]) }

    public func resize(to size: NSSize, animated: Bool = true, values: [String: Value] = [:]) {
        let style = LoomDocumentModal.metrics, smallest = style.dimension("smallest"), moves = animated && value("morphing") != true
        self.size = NSMakeSize(max(smallest, size.width), max(smallest, size.height))
        set(values.merging(["requested": LoomDocumentModal.requested(self.size)]) { $1 },
            curve: moves ? LoomCurve(kind: .timing(style["resizeCurve"]?.asString ?? "easeOut"), duration: Double(style.dimension("resize")), delay: 0) : nil)
        if view?.isUpdating == false { layout(resizing: true) }
    }

    private func layout(resizing: Bool = false) {
        if let asked, !isClosing { self.asked = nil; set(asked.values, curve: asked.curve, deferred: true) }
        let size = frame(of: "modal.page").size
        guard !isClosing, let content, size != .zero, laid != size || resizing && content.view.frame.size != size else { return }
        laid = size
        content.modalLayout(NSRect(origin: .zero, size: size), curve: curve)
        fitContent()
    }

    func set(_ values: [String: Value], curve: LoomCurve? = nil, deferred: Bool = false) {
        guard let view else { return }
        if view.isUpdating && !deferred { asked = ((asked?.values ?? [:]).merging(values) { $1 }, curve); return }
        let changed = values.filter { value($0.key) != $0.value }
        guard !changed.isEmpty else { return }
        Platform.current.compositor.openImplicit()
        for (key, value) in changed { view.runtime.set(key, value) }
        if let curve { view.runtime.animateNextFlush(curve.duration, curve: curve) }
        self.curve = curve
        if !view.isUpdating { view.updateNow() }
        self.curve = nil
    }

    func fitContent() {
        if let style = view?.visualStyle(ofElement: "modal.content") { slot.applySlot(style) }
    }

    var boxOrigin: CGPoint { frame(of: "modal.container").origin }
    private func frame(of id: String) -> CGRect { view?.pageRect(id: id, layoutOnly: true) ?? .zero }

    private func fit(opening: Bool = false) {
        guard let size = view?.bounds.size else { return }
        if card?.dynamicSize == true { card?.modalMeasure(size) }
        if card?.dynamicSize == true, !opening { return }
        if card?.isFullScreen == true || navigation?.dynamicSize == true { resize(to: size, animated: false) }
        else if navigation?.chromePlacement != nil { resize(to: frame(of: "modal.content").size, animated: false) }
    }

    private func step(_ page: Page, _ arguments: [Value]) {
        guard let content else { return }
        switch arguments.first?.asString {
        case "opens": (self.page, blocksContentInteraction) = (page, arguments.last == true)
        case "appears":
            isShown = true
            content.viewWillAppear(true)
            dimControls(true)
            fit(opening: true)
            layout(resizing: true)
        case "resized":
            guard isShown else { return }
            if let view, !view.isUpdating, view.hasPendingUpdate { view.updateNow() }
            fit()
        case "appeared": content.viewDidAppear(facts["animated"] == true)
        case "closes":
            isClosing = true
            stopWaiting?()
            stopWaiting = nil
            content.viewWillDisappear(true)
            dimControls(false)
        case "closed":
            content.view.removeFromSuperview()
            content.viewDidDisappear(true)
            navigation?.stack.reversed().forEach { $0.didRemovedFromStack() }
            content.modalAttach(nil)
            (self.content, self.page, overlayPresentation) = (nil, nil, nil)
        default: break
        }
    }

    public func action(_ page: Page, name: String, arguments: [Value]) {
        guard let content else { return }
        let rootPage = content.screens.first as? LoomScreenController, directInput = Platform.current.input.currentEvent?.kind == .mouseUp
        switch name {
        case "modal": step(page, arguments)
        case "headerButton":
            let side = arguments.first?.text ?? "right"
            guard case let .record(header)? = value("header"), case let .record(button)? = header[side], let action = button["action"]?.asString else { return }
            view?.performHeaderAction(side) { content.headerAction(action) }
        case "accept", "footerAccept": content.handlePrimary(directInput: directInput)
        case "cancel", "footerCancel":
            if footer?["hasCancel"] != true || rootPage?.handle("cancel") != true { content.leaveStack { content.close() } }
        case "extra": rootPage?.handle("extraAction", directInput: directInput)
        case "background":
            if let event = Platform.current.input.currentEvent, [.mouseDown, .mouseUp].contains(event.kind), event.clickCount > 1 { break }
            let point = arguments.count == 2 ? view?.convert(NSPoint(x: arguments[0].asDouble ?? 0, y: arguments[1].asDouble ?? 0), to: nil) : nil
            content.modalBackgroundClick()
            if let point, isClosing, !LoomModals.has(in: window) { LoomModals.backdrop.putNext((window, point)) }
        case "close": content.leaveStack { content.close() }
        default: break
        }
    }

    public func call(_ page: Page, request: Request, library: String, function: String, arguments: [Value]) {
        guard let content else { return }
        let reply: Value
        switch function {
        case "askFocus":
            window.makeFirstResponder(responder)
            reply = true
        case "askEscape":
            if (navigation?.controller.escapeKeyAction() ?? content.escapeKeyAction()) == .rejected {
                if let navigation, navigation.stack.count > 1 { navigation.back() } else { content.closeIfAllowed() }
            }
            reply = true
        case "askReturn":
            let result = navigation?.controller.returnKeyAction() ?? content.returnKeyAction()
            reply = result == .invokeNext ? "next" : .bool(result == .invoked)
        default: return
        }
        try? page.reply(to: request, result: .success(reply))
    }
}

extension LoomModals {
    static let installEngineHost: Void = {
        var host = LoomDocumentModal.host
        host.bind = { window, view, bindings, listener in
            guard let window = window as? HandlerWindow, let sheet = listener as? LoomModalSheet else { return }
            let priority = sheet.card?.responderPriority ?? .modal
            window.set(.mouseDown, with: view, priority: priority) { [weak sheet] in sheet?.waits(at: $0) == true ? .invoked : .rejected }
            if bindings.responder != nil {
                window.set(responder: { nil }, with: view, priority: priority)
                window.set(responder: { [weak sheet] in sheet?.responder }, with: view, priority: priority, ignoreKeys: [.Home, .End, .PageUp, .PageDown])
            }
            if let any = bindings.any { window.set(.All, nil, with: view, priority: priority) { _ in any() } }
            if let escape = bindings.escape { window.set(.Escape, nil, with: view, priority: priority) { _ in escape() } }
            if let enter = bindings.enter { window.set(.Return, nil, with: view, priority: priority) { _ in enter() } }
            if let pointer = bindings.pointer { window.set(.mouseDown, with: view, priority: priority) { _ in pointer() } }
            if let press = bindings.closingPress {
                for type in [PlatformEventKind.mouseDown, .rightMouseDown, .scroll] {
                    window.set(type, with: view, priority: .supreme) { if $0.kind != .scroll || $0.momentumScrollPhase == .none && ($0.scrollingDeltaX != 0 || $0.scrollingDeltaY != 0) { press() }; return .rejected }
                }
            }
        }
        host.unbind = { window, view in (window as? HandlerWindow)?.removeAllHandlers(for: view) }
        host.inset = { ($0 as? HandlerWindow)?.modalInset ?? 0 }
        host.presents = { listener, window in (window as? HandlerWindow).map { (listener as? LoomModalSheet)?.covers($0) == true } ?? false }
        host.controlShape = { LoomModalMorph.controlShape($0, coverageRatio: ContainerLayout.metric("sourceCoverage")) }
        host.arrowCursor = { Platform.current.cursor.set(.arrow) }
        LoomDocumentModal.host = host
    }()
}
