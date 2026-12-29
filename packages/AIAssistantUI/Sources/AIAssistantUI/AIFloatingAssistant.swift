import Foundation; import PlatformServices
import FoundationUtils; import Colors; import LoomSignalBridge
import TelegramContext
import TelegramTheme
import LocalAgent
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

#if DEBUG
func floatDebug(_ text: String) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("floatdbg.log")
    let line = "\(Date().timeIntervalSince1970) \(text)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(line.data(using: .utf8)!)
        handle.closeFile()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif

func peerAvatarImageSignal(account: Account, peer: EngineRawPeer, side: CGFloat, font: LoomFont, synchronousLoad: Bool) -> Signal<(LoomPixelImage?, Bool), NoError> {
    peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, EnginePeer(peer).namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(side * System.backingScale, side * System.backingScale), font: font, genCap: true, synchronousLoad: synchronousLoad)
}

func peerAvatarImageSignal(account: Account, peerId: Int64, side: CGFloat, font: LoomFont, synchronousLoad: Bool) -> Signal<(LoomPixelImage?, Bool), NoError> {
    TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(peerId))) |> mapToSignal { peer in
        guard let peer else { return .single((nil, false)) }
        return peerAvatarImageSignal(account: account, peer: peer._asPeer(), side: side, font: font, synchronousLoad: synchronousLoad)
    }
}

private enum HoverTarget {
    case message(AIFloatingMessageTarget)
    case peer(AIFloatingPeerTarget)
    case window(AIFloatingWindowTarget)
    case external(AIFloatingExternalWindow)

    var key: AnyHashable {
        switch self {
        case let .message(target): return AnyHashable(target.message.id)
        case let .peer(target): return AnyHashable(target.peer.id)
        case let .window(target): return AnyHashable("window:" + target.key)
        case let .external(target): return AnyHashable("external:\(target.number)")
        }
    }

    var rect: NSRect {
        switch self {
        case let .message(target): return target.rect
        case let .peer(target): return target.rect
        case let .window(target): return target.rect
        case let .external(target): return target.frame
        }
    }

    var window: PlatformWindow? {
        switch self {
        case let .message(target): return target.view.hostWindow
        case let .peer(target): return target.view.hostWindow
        case let .window(target): return target.view.hostWindow
        case .external: return nil
        }
    }

    var isRow: Bool {
        switch self {
        case .message, .peer: return true
        case .window, .external: return false
        }
    }
}

public struct AIFloatingPeerDropMatch {
    public enum Item {
        case peer(EngineRawPeer)
        case message(EngineRawMessage, chat: EngineRawPeer)
    }

    public let item: Item
    public let rect: NSRect
    public let cornerRadius: CGFloat

    public init(item: Item, rect: NSRect, cornerRadius: CGFloat) {
        self.item = item
        self.rect = rect
        self.cornerRadius = cornerRadius
    }
}

public final class AIFloatingAssistant {
    public static var currentChat: ((any AccountContextProtocol) -> (peer: EngineRawPeer, title: String, place: String)?)?
    public static var messageTarget: ((any AccountContextProtocol, NSPoint) -> AIFloatingMessageTarget?)?
    public static var peerDropTarget: ((PlatformWindow, NSPoint) -> AIFloatingPeerDropMatch?)?
    public static var navigationChanges: ((any AccountContextProtocol) -> Signal<Void, NoError>)?
    public static var selectedMessages: ((any AccountContextProtocol) -> (peer: EngineRawPeer, ids: [EngineMessage.Id], clear: () -> Void)?)?
    public static var windowTargets: [(any AccountContextProtocol, PlatformWindow, NSPoint) -> AIFloatingWindowTarget?] = []
    public static var contextTargetAdapter: ((any AccountContextProtocol, AssistantDropTarget) -> AIFloatingWindowTarget?)?
    private static let hoverSlack: CGFloat = 16

    private static let shownKey = "ai_floating_assistant_shown"
    private static let positionKey = "ai_floating_assistant_position"
    private static let screenKey = "ai_floating_assistant_screen"

    public static var isShown: Bool {
        get { UserDefaults.settings.object(forKey: shownKey) as? Bool ?? true }
        set {
            UserDefaults.settings.set(newValue, forKey: shownKey)
            instances.allObjects.forEach { $0.updateVisibility() }
            NotificationCenter.default.post(name: visibilityChanged, object: nil)
        }
    }

    static let visibilityChanged = Notification.Name("AIFloatingAssistantVisibilityChanged")

    public private(set) static var isAvailable = DictatorInstaller.shared.value.app != nil

    private static let availability: Disposable = (DictatorInstaller.shared.state
        |> map { $0.app != nil }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { available in
            guard available != isAvailable else { return }
            isAvailable = available
            instances.allObjects.forEach { $0.updateVisibility() }
            NotificationCenter.default.post(name: visibilityChanged, object: nil)
        })

    private static let duckModel: Disposable = (DictatorInstaller.shared.state
        |> map { state in state.app.map { "\($0.url.path)#\($0.build)" } }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { _ in
            let app = DictatorInstaller.shared.value.app?.url
            guard instances.allObjects.contains(where: { $0.bubble.isAttached }), !AIDuckRigStore.shared.isSettled(for: app) else { return }
            AIDuckRigStore.shared.prepare(app: app) {
                instances.allObjects.filter { $0.bubble.isAttached }.forEach { $0.bubble.applyDuckMode() }
            }
        })

    static var floats: Bool { isShown && isAvailable }

    public static var isLocked = false {
        didSet {
            guard oldValue != isLocked else { return }
            instances.allObjects.forEach { $0.updateVisibility() }
        }
    }

    private static let instances = NSHashTable<AIFloatingAssistant>.weakObjects()

    public static func closeAll() {
        instances.allObjects.forEach { $0.close(animated: true, reason: "close all") }
    }

    @discardableResult
    public static func open(for context: any AccountContextProtocol, with target: AssistantDropTarget, attachment: AIAssistantAttachment? = nil) -> Bool {
        guard !isLocked, let assistant = instances.allObjects.first(where: { $0.context.account.peerId == context.account.peerId }) ?? instances.allObjects.first else { return false }
        assistant.open(with: target, attachment: attachment)
        return true
    }

    static func messageShortcuts(context: any AccountContextProtocol, message: EngineRawMessage) -> [ChatCustomActionChip]? {
        guard AIAssistantService.shared.currentConnection.isOnline, let peer = message.peers[message.id.peerId], !AIAssistantProtectedChat.isProtected(message.id.peerId) else { return nil }
        var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.media.isEmpty {
            text = text.isEmpty ? "[media]" : "\(text) [with media]"
        }
        let quote = AIAssistantRecord.Quote(peer: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id, chat: peer.displayTitle, author: message.author?.displayTitle ?? peer.displayTitle, text: text)
        let shortcuts = AIAssistantChats.shared(context: context).shortcuts
        let scope = AIShortcutStore.scope(peer: peer.id.toInt64(), conversation: 0)
        let chips = shortcuts.store.chips(in: scope, hasChat: true).filter { $0.kind == .pinned }.prefix(AIAssistantShortcuts.messageChipLimit).map { chip in
            shortcuts.messageChip(chip, scope: scope, run: { shortcut in
                runShortcut(shortcut, context: context, peer: peer, quote: quote)
            })
        }
        return chips + [shortcuts.addChip(contents: nil)]
    }

    private static func runShortcut(_ shortcut: AIShortcut, context: any AccountContextProtocol, peer: EngineRawPeer, quote: AIAssistantRecord.Quote) {
        let chats = AIAssistantChats.shared(context: context)
        let contents: AIAssistantChatContents
        if floats, !isLocked, let assistant = instances.allObjects.first(where: { $0.context.account.peerId == context.account.peerId && $0.overlay != nil }) {
            contents = assistant.openChat(with: peer)
        } else {
            contents = chats.contents(chats.store.chatConversation(peer: peer.id.toInt64(), title: peer.displayTitle).id)
            contents.companion = peer
            AIAssistantChats.open?(context, contents, true, nil)
        }
        chats.shortcuts.run(shortcut, contents: contents, focus: quote)
    }

    static func liveChanged() {
        instances.allObjects.forEach { $0.refreshState() }
    }

    private let context: any AccountContextProtocol
    private weak var window: AssistantWindow?
    private var overlay: FloatingOverlayWindow?
    private var passThroughTimer: Foundation.Timer?
    private var viewSubscriptions: [Disposable] = []
    private var refreshSubscriptions: [Disposable] = []
    private let bubble = AIFloatingBubbleView()
    private var physics = AIFloatingPhysics(position: .zero)
    private var timer: Foundation.Timer? {
        didSet { viewportStateChanged() }
    }
    private var selectionTimer: Foundation.Timer?
    private var lastTick: TimeInterval = 0
    private var lastDrag: TimeInterval = 0
    private var pressPoint: NSPoint? {
        didSet { viewportStateChanged() }
    }
    private var grabOffset = AIFloatingPhysics.Vector.zero
    private var moved = false
    private var dragPoint: NSPoint?
    private var hoverTimer: Foundation.Timer? {
        didSet { viewportStateChanged() }
    }
    private var hover: (target: HoverTarget, dwell: AIFloatingHoverDwell)? {
        didSet { viewportStateChanged() }
    }
    private var highlight: AIFloatingMessageHighlight?
    private var panel: AIFloatingPanelView? {
        didSet { scheduleRefresh() }
    }
    private var closingPanel: AIFloatingPanelView? {
        didSet {
            viewportStateChanged()
            scheduleRefresh()
        }
    }
    private var parkedPanel: AIFloatingPanelView?
    private var headerPress: (point: NSPoint, frame: NSRect, right: Bool, top: Bool)?
    private var draggingPanel = false {
        didSet { viewportStateChanged() }
    }
    private var resizePress: (cursor: PlatformCursorShape, right: Bool, top: Bool)? {
        didSet { viewportStateChanged() }
    }
    private var releasedSince: TimeInterval?
    private static let headerHeight: CGFloat = 56
    private var chat: LoomScreenHost?
    private var plan: MorphPlan? {
        didSet { viewportStateChanged() }
    }
    private var planStart: TimeInterval = 0
    private var generation = 0
    private var contents: AIAssistantChatContents? {
        didSet { scheduleRefresh() }
    }
    private var monitor: PlatformObservation?
    private var outsideMonitor: PlatformObservation?
    private var chosenConversation: Int32? {
        didSet { scheduleRefresh() }
    }
    private var pinnedConversation: Int32? {
        didSet { scheduleRefresh() }
    }
    private var taskLock: Int32?
    private var transientTarget: AIAssistantChatContents?
    private var shownBubblePeer: Int64?
    private let bubbleAvatarDisposable = MetaDisposable()
    private var prefersGeneral = false {
        didSet { scheduleRefresh() }
    }
    private var previousApp: PlatformRunningApplication?
    private var armedApp: PlatformRunningApplication?
    private var spare: (contents: AIAssistantChatContents, chat: LoomScreenHost)? {
        didSet { scheduleRefresh() }
    }
    private var finishSwap: (() -> Void)?
    private var swapTimeline: LoomEmbeddedScreen?
    private var refreshScheduled = false
    private var avatarCache: [Int64: LoomPixelImage] = [:]
    private var duckSlot: (content: LoomView, renderer: AIDuckChatBubbleRenderer)?
    private var duckBubbleTimer: Foundation.Timer?
    private var duckBubbleTick: TimeInterval = 0
    private var duckBubblePacer = AIDuckBubblePacer()
    private var activationObservers: [NSObjectProtocol] = []
    private var duckBubbleKey: [Int64]?
    private var duckFlights = AIDuckFlightState() {
        didSet { viewportStateChanged() }
    }
    private var overlaySpace: NSRect = .zero
    private var viewportRect: NSRect?
    private var compactSince: TimeInterval?
    private var lastGazePoint: NSPoint?
    private var duckFlightLive = false
    private var duckHeader: HeaderAvatars?
    private let duckBubbleDisposable = MetaDisposable()
    private var shortcutMonitor: PlatformObservation?
    private var swallowMonitor: PlatformObservation?
    private var moveMonitor: PlatformObservation?
    private var globalMoveMonitor: PlatformObservation?
    private var forwardingPress = false
    private var scrollPassUntil: TimeInterval?
    private var scrollMonitor: PlatformObservation?
    private var globalScrollMonitor: PlatformObservation?
    private static let shortcutKeyCode: UInt16 = 38
    private let contextDropController = AIFloatingContextDropController()

    public init(context: any AccountContextProtocol, window: AssistantWindow) {
        self.context = context
        self.window = window
        AIFloatingAssistant.instances.add(self)
        AIDuckDictationReporter.shared.onCue = { AIFloatingAssistant.deliverDuckCue($0) }
        _ = AIFloatingAssistant.availability
        contextDropController.onDockedWindowMoved = { [weak self] docked in
            self?.syncPositionToDockedWindow(docked)
        }
        contextDropController.onDetach = { [weak self] in
            guard let self, let contents = self.contents, let key = contents.attachment?.key else { return }
            contents.detach(key: key, note: nil)
        }
        _ = AIFloatingAssistant.duckModel
        registerFloating()
        bubble.apply(theme: theme)
        bubble.install(context: context)
        bubble.onPress = { [weak self] event in self?.press(event) }
        bubble.passesThrough = { [weak self] in self?.panel != nil }
        bubble.onDrag = { [weak self] event in self?.drag(event) }
        bubble.onRelease = { [weak self] event in self?.release(event) }
        bubble.onRightClick = { [weak self] event in self?.showBubbleMenu(event) }
        bubble.onAccessibilityPress = { [weak self] in
            guard let self else {
                return
            }
            if self.panel == nil {
                self.open()
            } else {
                self.close(animated: true, reason: "accessibility press")
            }
        }
        bubble.onAccessibilityMenu = { [weak self] in
            guard let self, let host = self.host, let window = host.hostWindow, self.bubble.isAttached else {
                return
            }
            let point = host.point(NSMakePoint(self.bubble.frame.midX, self.bubble.frame.midY), toHost: nil)
            if let event = Platform.current.input.pointerEvent(.rightMouseDown, at: point, in: window) {
                self.showBubbleMenu(event)
            }
        }
        bubble.setDuckCursor { [weak self] in
            guard let self, Platform.current.application.isActive, let overlay = self.overlay, self.panel == nil, self.closingPanel == nil, self.pressPoint == nil else {
                return nil
            }
            guard let host = self.host else {
                return nil
            }
            let frame = overlay.convertToScreen(host.rect(self.bubble.frame, toHost: nil))
            let mouse = Platform.current.input.mouseLocation
            let vector = AIFloatingPhysics.Vector(dx: mouse.x - frame.midX, dy: mouse.y - frame.midY)
            return hypot(vector.dx, vector.dy) < 900 ? vector : nil
        }
        let resizeObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didChangeScreenParameters), object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        activationObservers = [resizeObserver] + [Platform.current.application.notification(.didBecomeActive), Platform.current.application.notification(.didResignActive)].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateDuckBubblePace()
            }
        }
        let themeObservation = (themeSignal |> deliverOnMainQueue).start(next: { [weak self] theme in
            self?.overlay?.follow(theme.colors.appearance)
            self?.bubble.apply(theme: theme)
        })
        updateVisibility()
        shortcutMonitor = Platform.current.input.monitorLocal([.keyDown]) { [weak self] event in
            guard let self, event.hostWindow === self.window || (event.hostWindow != nil && event.hostWindow === self.overlay), event.keyPress == AIFloatingAssistant.shortcutKeyCode, event.modifiers == .command, self.window.map({ !LoomModals.has(in: $0) }) ?? true else {
                return event
            }
            self.toggle()
            return nil
        }
        let unreadObservation = (AIAssistantChats.shared(context: context).changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshState()
        })
        let peerObservation = (context.openChatLocations |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshState()
            DispatchQueue.main.async {
                self?.refreshState()
            }
        })
        let connectionObservation = (AIAssistantService.shared.connection |> map { $0.isOnline } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshState()
        })
        let toolsObservation = (AIAssistantChats.shared(context: context).usingToolsChanges |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshState()
        })
        viewSubscriptions = [unreadObservation, peerObservation, themeObservation]
        refreshSubscriptions = [connectionObservation]
        if let navigationChanges = AIFloatingAssistant.navigationChanges?(context) {
            refreshSubscriptions.append((navigationChanges |> deliverOnMainQueue).start(next: { [weak self] in
                self?.refreshState()
            }))
        }
        refreshSubscriptions.append(toolsObservation)
        activationObservers.append(NotificationCenter.default.addObserver(forName: AIDuckRigStore.drawingChanged, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRefresh()
        })
        bubble.onAttach = { [weak self] in
            self?.scheduleRefresh()
        }
        activationObservers += [Platform.current.application.notification(.didBecomeActive), Platform.current.application.notification(.didResignActive), Platform.current.application.notification(.didHide), Platform.current.application.notification(.didUnhide)].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateSelectionTimer()
            }
        }
        activationObservers.append(NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeOcclusion), object: nil, queue: .main) { [weak self] notification in
            self?.occlusionChanged(notification.object as? PlatformWindow)
        })
        refreshState()
        refreshSelection()
        updateSelectionTimer()
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshState()
        }
    }

    private func refreshSelection() {
        bubble.setSelected(AIFloatingAssistant.selectedMessages?(context)?.ids.count ?? 0)
    }

    private func registerFloating() {
        AIAssistantChats.shared(context: context).floating = (
            isShowing: { [weak self] contents in self?.panel != nil && self?.contents === contents },
            show: { [weak self] id in self?.switchConversation(id) },
            forget: { [weak self] id in self?.forget(id) },
            toggle: { [weak self] in self?.toggleContext() },
            menu: { [weak self] in self?.chatMenuData() },
            isAuto: { [weak self] in self?.pinnedConversation == nil }
        )
    }

    private static func removeEventMonitor(_ monitor: inout PlatformObservation?) {
        if let current = monitor { current.cancel() }
        monitor = nil
    }


    deinit {
        AIDuckDictationReporter.shared.update(self, nil)
        viewSubscriptions.forEach { $0.dispose() }
        passThroughTimer?.invalidate()
        Self.removeEventMonitor(&scrollMonitor)
        Self.removeEventMonitor(&globalScrollMonitor)
        refreshSubscriptions.forEach { $0.dispose() }
        selectionTimer?.invalidate()
        timer?.invalidate()
        hoverTimer?.invalidate()
        duckBubbleTimer?.invalidate()
        duckBubbleDisposable.dispose()
        duckSlot?.content.removeFromSuperview()
        activationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        removeMonitor()
        Self.removeEventMonitor(&shortcutMonitor)
        Self.removeEventMonitor(&swallowMonitor)
        bubble.content?.removeFromSuperview()
        panel?.content.removeFromSuperview()
        closingPanel?.content.removeFromSuperview()
        parkedPanel?.content.removeFromSuperview()
        overlay?.closeRequest = nil
        overlay?.orderOut(nil)
        overlay?.close()
    }

    private var host: PlatformHost? { overlay?.contentHost }
    private var fullSpace: NSRect { NSRect(origin: .zero, size: overlaySpace.size) }

    private var viewportAnimating: Bool {
        timer != nil || pressPoint != nil || hoverTimer != nil || hover != nil || closingPanel != nil || draggingPanel || resizePress != nil || plan != nil || duckFlights.flying
    }

    private func viewportStateChanged() {
        updateDuckBubblePace()
        guard viewportAnimating else { return }
        compactSince = nil
        applyViewport(fullSpace)
    }

    private func updateViewport(now: TimeInterval) {
        guard overlay != nil, host != nil, !overlaySpace.isEmpty else { return }
        guard !viewportAnimating else {
            compactSince = nil
            applyViewport(fullSpace)
            return
        }
        guard headerPress == nil else { return }
        updateFacing(settled: true)
        guard let since = compactSince else {
            compactSince = now
            return
        }
        guard now - since >= AIFloatingViewport.settle else { return }
        let state = AIFloatingViewport.State(space: fullSpace, bubbleCenter: NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), soap: duckSlot != nil, panel: panel?.frame, animating: false)
        applyViewport(AIFloatingViewport.rect(state))
    }

    private func applyViewport(_ rect: NSRect) {
        guard let overlay, let host, !overlaySpace.isEmpty, !rect.isEmpty, viewportRect != rect else { return }
        viewportRect = rect
        withoutLayerActions {
            overlay.place(AIFloatingViewport.screenFrame(rect, space: overlaySpace, flipped: host.isFlipped), contentOrigin: rect.origin, display: false)
        }
    }

    private func accessibilityPasses(at screenPoint: NSPoint) -> Bool {
        guard let host, let local = fromScreen(screenPoint) else { return true }
        if bubble.frame.contains(local) { return false }
        if let panel = panel ?? closingPanel, panel.frame.contains(local) { return false }
        if let (slot, renderer) = duckSlot, renderer.contains(slot.point(local, fromHost: host)) { return false }
        return true
    }

    private func setOverlaySpace(_ frame: NSRect, display: Bool) {
        releasePanel()
        overlaySpace = frame
        compactSince = nil
        viewportRect = NSRect(origin: .zero, size: frame.size)
        withoutLayerActions {
            overlay?.place(frame, contentOrigin: .zero, display: display)
        }
    }

    private func restoredScreen() -> PlatformScreen? {
        let stored = UserDefaults.settings.object(forKey: AIFloatingAssistant.screenKey) as? NSNumber
        return AIFloatingPlacement.screen(in: Platform.current.screens, saved: stored?.uint32Value, near: window?.frame)
    }

    private func makeOverlay(on screen: PlatformScreen) -> FloatingOverlayWindow {
        let rect = AIFloatingPlacement.space(on: screen)
        let overlay = makeFloatingOverlay(frame: rect, title: AIAssistantChatContents.title)
        overlay.closeRequest = { [weak self] in self?.close(animated: true, reason: "window close request") }
        overlay.passesAccessibility = { [weak self] point in self?.accessibilityPasses(at: point) ?? true }
        overlay.scrollRoute = { [weak self] event in self?.routeScroll(event) ?? false }
        overlay.follow(theme.colors.appearance)
        setOverlaySpace(rect, display: false)
        return overlay
    }

    public func updateVisibility() {
        if AIFloatingAssistant.floats, !AIFloatingAssistant.isLocked {
            guard !bubble.isAttached, bubble.content != nil, let screen = restoredScreen() else { return }
            let app = DictatorInstaller.shared.value.app?.url
            guard AIDuckRigStore.shared.isSettled(for: app) else {
                AIDuckRigStore.shared.prepare(app: app) { [weak self] in self?.updateVisibility() }
                return
            }
            bubble.applyDuckMode()
            let overlay = self.overlay ?? makeOverlay(on: screen)
            self.overlay = overlay
            guard let host, let content = bubble.content else { return }
            host.attachSlot(content, below: nil)
            bubble.attached()
            let stored = UserDefaults.settings.array(forKey: AIFloatingAssistant.positionKey) as? [Double]
            physics = AIFloatingPhysics(position: AIFloatingPlacement.restored(stored, in: fullSpace, size: AIFloatingBubbleView.size, flipped: bubble.content?.superview?.isFlipped == true))
            apply()
            overlay.orderFrontRegardless()
            startPassThrough()
            updateSelectionTimer()
        } else {
            close(animated: false, reason: "assistant hidden")
            releaseDuckBubble()
            bubble.setDuckPaused(true)
            bubble.content?.removeFromSuperview()
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            updateSelectionTimer()
            overlay?.orderOut(nil)
            AIDuckDictationReporter.shared.update(self, nil)
        }
    }

    private func occlusionChanged(_ changed: PlatformWindow?) {
        guard let changed else { return }
        if changed === overlay {
            updatePassThroughTimer()
        } else if changed === window {
            updateSelectionTimer()
        }
    }

    private func updatePassThroughTimer() {
        guard bubble.isAttached, duckVisible else {
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            return
        }
        startPassThrough()
    }

    private func updateSelectionTimer() {
        let windowVisible = window.map { Platform.current.application.windowState($0).isVisible } ?? true
        guard bubble.isAttached, Platform.current.application.isActive, !Platform.current.application.isHidden, windowVisible else {
            selectionTimer?.invalidate()
            selectionTimer = nil
            return
        }
        guard selectionTimer == nil else { return }
        let timer = PlatformTimer.runLoop(after: 0.2, repeats: true) { [weak self] _ in self?.refreshSelection() }
        RunLoop.main.add(timer, forMode: .common)
        selectionTimer = timer
        refreshSelection()
    }

    private func startPassThrough() {
        if let rate = overlay?.displayRate {
            bubble.setDuckDisplayRate(Double(max(60, rate)))
        }
        guard passThroughTimer == nil else { return }
        let timer = PlatformTimer.runLoop(after: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.updatePassThrough() }
        RunLoop.main.add(timer, forMode: .common)
        passThroughTimer = timer
        updatePassThrough()
    }

    private func updatePassThrough() {
        guard let overlay, let host else { return }
        updateViewport(now: ProcessInfo.processInfo.systemUptime)
        reportDuckForDictation()
        if pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil {
            let now = ProcessInfo.processInfo.systemUptime
            if Platform.current.input.pressedMouseButtons & 1 != 0 {
                releasedSince = nil
            } else if let since = releasedSince, now - since > 0.3 {
                releasedSince = nil
                endStuckPress()
            } else if releasedSince == nil {
                releasedSince = now
            }
            if pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil {
                overlay.ignoresMouseEvents = false
                return
            }
        }
        if forwardingPress, Platform.current.input.pressedMouseButtons & 1 == 0 { forwardingPress = false }
        let point = overlay.convertPoint(fromScreen: Platform.current.input.mouseLocation)
        let hit = overlay.host(at: point)
        var ignores = hit == nil || hit === host
        if ignores, let panel {
            let local = host.point(point, fromHost: nil)
            if panelShield(panel).contains(where: { $0.contains(local) }) { ignores = false }
        }
        if AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: ProcessInfo.processInfo.systemUptime) {
            ignores = true
        } else if scrollPassUntil != nil {
            endScrollPass()
        }
        if overlay.ignoresMouseEvents != ignores { overlay.ignoresMouseEvents = ignores }
        armForClick(hovering: !ignores)
        bubble.setDuckPaused(!duckVisible || (panel != nil && plan == nil))
        updateDuckBubblePace()
        let local = host.point(point, fromHost: nil)
        let center = NSPoint(x: bubble.frame.midX, y: bubble.frame.midY)
        let vector = AIFloatingPhysics.Vector(dx: local.x - center.x, dy: local.y - center.y)
        let near = Platform.current.application.isActive && panel == nil && closingPanel == nil && hypot(vector.dx, vector.dy) < 900
        bubble.duckLook(toward: near ? vector : nil, moved: lastGazePoint.map { hypot($0.x - local.x, $0.y - local.y) > 0.5 } ?? true)
        lastGazePoint = local
    }

    private func endStuckPress() {
        #if DEBUG
        floatDebug("BUBBLEDBG stuck press cleared press=\(pressPoint != nil) header=\(headerPress != nil) dragging=\(draggingPanel)")
        #endif
        if pressPoint != nil {
            _ = stopHovering()
            if host != nil {
                physics.release(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingPlacement.margin)
                startTicking()
            }
        }
        if draggingPanel {
            physics.target = nil
            physics.velocity = .zero
            savePosition()
        }
        if resizePress != nil { finishResize(panel) }
        pressPoint = nil
        headerPress = nil
        draggingPanel = false
    }

    private func toScreen(_ point: NSPoint) -> NSPoint? {
        guard let overlay, let host else { return nil }
        return AIFloatingPlacement.toScreen(point, window: overlay.frame, bounds: host.bounds, flipped: host.isFlipped)
    }

    private func fromScreen(_ point: NSPoint) -> NSPoint? {
        guard let overlay, let host else { return nil }
        return AIFloatingPlacement.fromScreen(point, window: overlay.frame, bounds: host.bounds, flipped: host.isFlipped)
    }

    private func moveOverlay(to screen: PlatformScreen) {
        let frame = AIFloatingPlacement.space(on: screen)
        guard overlay != nil, overlaySpace != frame else { return }
        let position = toScreen(physics.position)
        let target = physics.target.flatMap { toScreen($0) }
        let press = pressPoint.flatMap { toScreen($0) }
        let drag = dragPoint.flatMap { toScreen($0) }
        setOverlaySpace(frame, display: true)
        if let position = position.flatMap({ fromScreen($0) }) { physics.position = position }
        physics.target = target.flatMap { fromScreen($0) }
        pressPoint = press.flatMap { fromScreen($0) }
        dragPoint = drag.flatMap { fromScreen($0) }
        if let id = screen.displayID {
            UserDefaults.settings.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
        }
        apply()
    }

    private func bubblePeerId(includingPanel: Bool = true) -> Int64? {
        let chats = AIAssistantChats.shared(context: context)
        if let pinned = pinnedConversation { return chats.store.conversation(pinned)?.peer }
        if includingPanel, let contents, panel != nil, !isChatContext(contents) {
            return chats.store.conversation(contents.conversationId)?.peer
        }
        guard !prefersGeneral else { return nil }
        return AIFloatingAssistant.currentChat?(context)?.peer.id.toInt64()
    }

    private func updateBubbleAvatar() {
        let peerId = bubblePeerId()
        guard peerId != shownBubblePeer else { return }
        shownBubblePeer = peerId
        guard let peerId else {
            bubbleAvatarDisposable.set(nil)
            applyBubbleAvatar(nil)
            return
        }
        if let cached = avatarCache[peerId] { applyBubbleAvatar(cached) }
        let signal = peerAvatarImageSignal(account: context.account, peerId: peerId, side: AIFloatingBubbleView.avatarSize, font: .avatar(15), synchronousLoad: true) |> deliverOnMainQueue
        bubbleAvatarDisposable.set(signal.start(next: { [weak self] image, _ in
            guard let self, self.shownBubblePeer == peerId else { return }
            if let image { self.avatarCache[peerId] = image }
            self.applyBubbleAvatar(image)
        }))
    }

    private func applyBubbleAvatar(_ image: LoomPixelImage?) {
        bubble.setAvatar(image)
        if let peer = shownBubblePeer, duckBubbleKey?.first == peer {
            duckSlot?.renderer.showImage(for: peer)
        }
        for item in [panel, parkedPanel, closingPanel].compactMap({ $0 }) { item.setAvatar(image) }
    }

    private func refreshState() {
        guard bubble.isAttached else { return }
        updateBubbleAvatar()
        updateTaskLock()
        let chats = AIAssistantChats.shared(context: context)
        var ids: Set<Int32> = [pinnedConversation ?? chosenConversation ?? chats.store.current]
        if let peer = AIFloatingAssistant.currentChat?(context)?.peer.id.toInt64(), let conversation = chats.store.conversation(peer: peer) {
            ids.insert(conversation.id)
        }
        [contents, spare?.contents].compactMap { $0 }.filter(chats.has).forEach { ids.insert($0.conversationId) }
        let state = chats.conversationState(ids: ids)
        updateHints()
        let live = AIAssistantLiveTranscript.isAnyLive
        bubble.setLive(live && !state.busy)
        bubble.setDuck(usingTools: chats.isUsingTools(ids: ids), online: AIAssistantService.shared.currentConnection.isOnline)
        bubble.setBusy((state.busy || live) && panel == nil)
        updateDuckBubble()
        bubble.setUnread(state.unread)
    }

    private func makeDuckBubble() -> (content: LoomView, renderer: AIDuckChatBubbleRenderer)? {
        guard let host, let content = bubble.content else { return nil }
        let renderer = AIDuckChatBubbleRenderer()
        var theme = content.theme
        theme.images = { [weak self] name in AIDuckChatBubbleRenderer.imageOwner(name).flatMap { self?.avatarCache[$0] } }
        let slot = LoomView(document: content.pageDocument, theme: theme,
                            initialState: ["chatSurface": .bool(true)], frame: fullSpace,
                            layers: { element in element.style.image == "bubble.core" ? AIAssistantActivityLayer() : nil },
                            trust: content.trust, startsSources: false)
        slot.backgroundToken = "clear"
        slot.acceptsFocus = false
        renderer.onChange = { [weak slot] value in _ = slot?.handle("showSoap", [value]) }
        slot.onEmit = { [weak self, weak slot] name, _ in
            guard name == "chatHidden", let self, let slot, self.duckSlot?.content === slot else { return }
            self.finishHidingDuckBubble()
        }
        slot.hostHitTest = { [weak self, weak slot, weak renderer] point, _ in
            self?.panel == nil && self?.duckBubbleKey != nil && renderer?.contains(point) == true ? slot : nil
        }
        slot.onHostPrimaryPointer = { [weak self] event, _ in
            switch event.kind {
            case .mouseDown: self?.press(event)
            case .mouseDragged: self?.drag(event)
            case .mouseUp: self?.release(event)
            default: return false
            }
            return true
        }
        host.attachSlot(slot, below: content)
        duckSlot = (slot, renderer)
        return duckSlot
    }

    @discardableResult
    private func configureDuckBubble(_ slot: LoomView, _ renderer: AIDuckChatBubbleRenderer, key: [Int64], busy: Bool) -> [Int64] {
        for id in key {
            if avatarCache[id] != nil { renderer.showImage(for: id) }
        }
        let members = duckBubbleMembers(key, renderer: renderer)
        renderer.configure(members: members, duckCenter: duckBubbleCenter(in: slot), duckRadius: AIFloatingBubbleView.duckBodyRadius, bounds: slot.bounds, busy: busy)
        return members
    }

    private func stopDuckBubbleTimer() {
        duckBubbleTimer?.invalidate()
        duckBubbleTimer = nil
    }

    private func updateDuckBubble() {
        guard AIFloatingBubbleView.usesDuck, host != nil, !duckFlights.flying else { return }
        let chats = AIAssistantChats.shared(context: context)
        let closed = panel == nil && bubble.isAttached
        let peerId = closed ? bubblePeerId(includingPanel: false) : nil
        let agents = peerId.map { chats.chatAgentPeers($0) } ?? []
        let key = peerId.map { [$0] + agents.map { $0.id.toInt64() } }
        let busy = peerId.flatMap { chats.store.conversation(peer: $0) }.map { chats.isBusy($0.id) } ?? false
        duckSlot?.renderer.setBusy(busy)
        updateDuckBubblePace()
        guard key != duckBubbleKey else { return }
        guard let key else {
            duckBubbleKey = nil
            hideDuckBubble()
            return
        }
        let fresh = duckBubbleKey == nil
        let from = duckBubbleOpacity ?? 0
        guard let (slot, renderer) = duckSlot ?? makeDuckBubble() else { return }
        duckBubbleKey = key
        if slot.frame != fullSpace { slot.frame = fullSpace }
        configureDuckBubble(slot, renderer, key: key, busy: busy)
        if fresh { _ = slot.handle("showChat", [.double(from)]) }
        loadDuckBubbleAvatars(key, agents: agents)
        startDuckBubble()
    }

    private func loadDuckBubbleAvatars(_ key: [Int64], agents: [EngineRawPeer]) {
        let signals = agents.filter { avatarCache[$0.id.toInt64()] == nil }.map { peer in
            peerAvatarImageSignal(account: context.account, peer: peer, side: AIFloatingBubbleView.avatarSize, font: .avatar(15), synchronousLoad: true) |> map { image, _ in (peer.id.toInt64(), image) }
        }
        guard !signals.isEmpty else {
            duckBubbleDisposable.set(nil)
            return
        }
        duckBubbleDisposable.set((combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak self] values in
            guard let self, self.duckBubbleKey == key else { return }
            for (peerId, image) in values {
                guard let image else { continue }
                self.avatarCache[peerId] = image
                self.duckSlot?.renderer.showImage(for: peerId)
            }
        }))
    }

    private func duckBubbleCenter(in slot: LoomView) -> CGPoint {
        let center = slot.point(NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), fromHost: host)
        return CGPoint(x: center.x, y: slot.bounds.maxY - center.y)
    }

    private var duckBubbleOpacity: Double? {
        duckSlot?.content.attachmentLayer(id: "chat")?.presentation().map { Double($0.opacity) }
    }

    private func startDuckBubble() {
        let stopped = duckBubbleTimer == nil
        if duckBubblePacer.wake() || stopped {
            scheduleDuckBubble(.full, resume: stopped, immediate: true)
        }
    }

    private func duckBubbleCalm(_ slot: LoomView, _ renderer: AIDuckChatBubbleRenderer) -> Bool {
        guard !viewportAnimating, panel == nil, closingPanel == nil, renderer.isCalm, let physics = renderer.physics else { return false }
        return slot.frame == fullSpace && physics.bounds == slot.bounds && physics.duckCenter == duckBubbleCenter(in: slot)
    }

    private func updateDuckBubblePace(ticked: Bool = false) {
        guard let (slot, renderer) = duckSlot else { return }
        let stopped = duckBubbleTimer == nil
        if let pace = duckBubblePacer.update(calm: duckBubbleCalm(slot, renderer), active: Platform.current.application.isActive, now: ProcessInfo.processInfo.systemUptime) {
            scheduleDuckBubble(pace, resume: stopped, immediate: stopped || (pace == .full && !ticked))
        } else if stopped, duckBubblePacer.pace != .paused {
            scheduleDuckBubble(duckBubblePacer.pace, resume: true, immediate: true)
        }
    }

    private func scheduleDuckBubble(_ pace: AIDuckBubblePace, resume: Bool, immediate: Bool) {
        stopDuckBubbleTimer()
        guard let interval = AIDuckBubblePace.interval(pace, displayRate: AIDuckBubblePace.displayRate(overlay?.displayRate)) else { return }
        if resume { duckBubbleTick = ProcessInfo.processInfo.systemUptime - interval }
        let timer = Foundation.Timer(fire: immediate ? Date() : Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] _ in self?.tickDuckBubble() }
        RunLoop.main.add(timer, forMode: .common)
        duckBubbleTimer = timer
    }

    private var duckVisible: Bool {
        overlay?.isExposed ?? false
    }

    private func tickDuckBubble() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - duckBubbleTick
        duckBubbleTick = now
        guard let (slot, renderer) = duckSlot else { return }
        renderer.isPaused = !duckVisible
        guard !renderer.isPaused else { return }
        if duckFlights.flying {
            if duckFlightLive {
                renderer.move(duckCenter: duckBubbleCenter(in: slot), bounds: slot.bounds)
                renderer.advancePhysics(elapsed)
            }
            renderer.advanceFlights(now)
            return
        }
        if host != nil, slot.frame != fullSpace { slot.frame = fullSpace }
        renderer.move(duckCenter: duckBubbleCenter(in: slot), bounds: slot.bounds)
        renderer.advance(elapsed)
        let z: CGFloat = closingPanel != nil ? 2 : (renderer.physics?.front == true ? 1 : -1)
        if slot.layer?.zPosition != z { slot.layer?.zPosition = z }
        updateDuckBubblePace(ticked: true)
    }

    private func releaseDuckBubble() {
        duckBubbleDisposable.set(nil)
        stopDuckBubbleTimer()
        duckSlot?.renderer.clearFlights()
        duckSlot?.content.removeFromSuperview()
        duckSlot = nil
        duckBubbleKey = nil
        duckHeader = nil
        if duckFlights.flying { duckFlights.cancel() }
    }

    private func hideDuckBubble(afterPop: Bool = false) {
        duckBubbleDisposable.set(nil)
        guard let slot = duckSlot?.content else { return }
        if !slot.handle("hideChat", [.double(duckBubbleOpacity ?? 1), .bool(afterPop)]) { releaseDuckBubble() }
    }

    private func finishHidingDuckBubble() {
        guard duckBubbleKey == nil else { return }
        let landed = duckFlights.flying
        releaseDuckBubble()
        if landed { updateDuckBubble() }
    }

    private func updateTaskLock() {
        let chats = AIAssistantChats.shared(context: context)
        if let lock = taskLock {
            guard !chats.isBusy(lock) else { return }
            taskLock = nil
            if pinnedConversation == lock {
                pinnedConversation = nil
                refreshHeaderIcon()
            }
        } else if pinnedConversation == nil, let contents, chats.has(contents), contents.isBusy {
            taskLock = contents.conversationId
            pinnedConversation = contents.conversationId
            refreshHeaderIcon()
        }
    }

    private func savePosition() {
        guard host != nil else { return }
        UserDefaults.settings.set(AIFloatingPlacement.saved(physics.target ?? physics.position, in: fullSpace, flipped: bubble.content?.superview?.isFlipped == true), forKey: AIFloatingAssistant.positionKey)
        if let overlay, let id = Platform.current.screens.screen(for: overlay.frame)?.displayID {
            UserDefaults.settings.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
        }
    }

    private func apply() {
        let size = AIFloatingBubbleView.size
        bubble.frame = NSRect(x: physics.position.x - size.width / 2, y: physics.position.y - size.height / 2, width: size.width, height: size.height)
        let shape = physics.deformation
        bubble.deform(shape)
        bubble.setDeforming(shape.along > 1.012)
        if let content = bubble.content, let superview = content.parentHost, superview.subhosts.last !== content, panel == nil, closingPanel == nil {
            superview.attachSlot(content, below: nil)
            bubble.attached()
        }
        updateFacing(settled: timer == nil && pressPoint == nil)
        updateDuckBubblePace()
    }

    private var facingApplied = false

    private func updateFacing(settled: Bool) {
        guard panel == nil, closingPanel == nil, plan == nil, !duckFlights.flying else { return }
        let space = fullSpace
        guard space.width > 0 else { return }
        let mirrored = AIDuckFacing.mirrored(x: physics.position.x, midX: space.midX, current: bubble.duckMirrored, settled: settled)
        bubble.setDuckMirrored(mirrored, animated: facingApplied)
        facingApplied = true
    }

    private func startTicking() {
        guard timer == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        let timer = PlatformTimer.runLoop(after: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(now - lastTick)
        lastTick = now
        let moving = physics.step(dt: dt)
        apply()
        if !moving {
            timer?.invalidate()
            timer = nil
            savePosition()
            updateFacing(settled: pressPoint == nil)
        }
    }

    private func point(_ event: PlatformInputEvent) -> NSPoint? {
        host.map { $0.point(event.locationInWindow, fromHost: nil) }
    }

    private func screenPoint(_ event: PlatformInputEvent) -> NSPoint {
        event.hostWindow?.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin ?? Platform.current.input.mouseLocation
    }

    static func placed(_ event: PlatformInputEvent, in window: PlatformWindow) -> PlatformInputEvent {
        guard [.mouseDown, .mouseDragged, .mouseUp].contains(event.kind), let quartz = event.displayLocation, let primary = Platform.current.screens.primary else { return event }
        let screen = AIFloatingClickPolicy.screenPoint(quartz: quartz, primaryHeight: primary.frame.maxY)
        guard let location = AIFloatingClickPolicy.movedLocation(stored: event.locationInWindow, screen: screen, frame: window.frame) else { return event }
        return event.moved(to: location, in: window) ?? event
    }

    private func armForClick(hovering: Bool) {
        guard let overlay, panel == nil, closingPanel == nil else { return }
        if hovering, !Platform.current.application.isActive {
            guard armedApp == nil, let frontmost = Platform.current.workspace.frontmostApplication, !frontmost.isCurrent else { return }
            armedApp = frontmost
            overlay._canBecomeKey = true
            overlay._canBecomeMain = true
        } else if !hovering, armedApp != nil, pressPoint == nil, !overlay.isKeyWindow {
            disarm()
        }
    }

    private func disarm() {
        armedApp = nil
        guard panel == nil, let overlay else { return }
        overlay._canBecomeKey = false
        overlay._canBecomeMain = false
    }

    private func handBack() {
        guard let app = armedApp, panel == nil, let overlay, overlay.isKeyWindow, !app.isTerminated else { return }
        disarm()
        overlay.resignKey()
        app.activate()
    }

    private func showBubbleMenu(_ event: PlatformInputEvent) {
        guard let content = bubble.content else { return }
        let data: [String: Value] = ["duck": .bool(AIFloatingBubbleView.usesDuck), "skin": .string(bubble.duckSkin.rawValue)]
        LoomMenuHost.show("ai.floating.menu", bundle: .module, data: data, event: event, for: content, account: context) { [weak self] id in
            if id == "hide" {
                AIFloatingAssistant.isShown = false
            } else if id.hasPrefix("skin:"), let skin = AIDuckSkin(rawValue: String(id.dropFirst(5))) {
                AIDuckSkin.current = skin
                self?.bubble.setDuckSkin(skin)
            }
        }
    }

    private func press(_ event: PlatformInputEvent) {
        #if DEBUG
        floatDebug("BUBBLEDBG press active=\(Platform.current.application.isActive) key=\(overlay?.isKeyWindow ?? false) panel=\(panel != nil) closing=\(closingPanel != nil) armed=\(armedApp != nil)")
        #endif
        guard let point = point(event) else { return }
        pressPoint = point
        moved = false
        grabOffset = .init(dx: physics.position.x - point.x, dy: physics.position.y - point.y)
        lastDrag = ProcessInfo.processInfo.systemUptime
        physics.beginDrag()
        startTicking()
    }

    private func drag(_ event: PlatformInputEvent) {
        guard let point = point(event), let start = pressPoint else { return }
        if !moved, hypot(point.x - start.x, point.y - start.y) < 4 { return }
        if !moved, panel != nil { close(animated: true, reason: "duck dragged") }
        moved = true
        let mouse = screenPoint(event)
        if panel == nil, closingPanel == nil, let screen = Platform.current.screens.screen(containing: mouse), AIFloatingPlacement.space(on: screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let current = fromScreen(mouse) ?? point
        let now = ProcessInfo.processInfo.systemUptime
        let center = CGPoint(x: current.x + grabOffset.dx, y: current.y + grabOffset.dy)
        physics.drag(to: center, dt: CGFloat(now - lastDrag))
        lastDrag = now
        dragPoint = center
        startTicking()
        startHovering()
        updateHover()
    }

    private func startHovering() {
        guard hoverTimer == nil else { return }
        let timer = PlatformTimer.runLoop(after: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.updateHover() }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func highlightPlace(_ target: HoverTarget) -> AIFloatingMessageHighlight.Place? {
        func overlayPlace(screenRect: NSRect, cornerRadius: CGFloat) -> AIFloatingMessageHighlight.Place? {
            let outset: CGFloat = 4
            guard let overlay, let host else { return nil }
            return .init(rect: overlay.convertFromScreen(screenRect.insetBy(dx: -outset, dy: -outset)), view: host, cornerRadius: cornerRadius + outset, bottom: true)
        }
        switch target {
        case let .message(value):
            return .init(value)
        case let .peer(value):
            return .init(value)
        case let .external(value):
            return overlayPlace(screenRect: value.frame, cornerRadius: value.cornerRadius)
        case let .window(value):
            guard overlay != nil, host != nil, let hovered = value.view.hostWindow, hovered !== window else { return .init(value) }
            let screenRect = value.contextTarget != nil && !value.rect.isEmpty ? hovered.convertToScreen(value.rect) : hovered.frame
            return overlayPlace(screenRect: screenRect, cornerRadius: value.cornerRadius)
        }
    }

    private func externalTarget(number: Int) -> HoverTarget? {
        if case let .external(current)? = hover?.target, current.number == number {
            return .external(current)
        }
        return AIFloatingExternalWindow.resolve(number: number).map(HoverTarget.external)
    }

    private func makeFloatingWindowTarget(from dropTarget: AssistantDropTarget, attachment explicit: AIAssistantAttachment? = nil) -> AIFloatingWindowTarget {
        if explicit == nil, let adapted = AIFloatingAssistant.contextTargetAdapter?(context, dropTarget) {
            return adapted
        }
        let key = dropTarget.id
        let hostView: PlatformHost = dropTarget.view ?? dropTarget.window?.contentHost ?? host ?? LoomHostView(frame: .zero)
        let rect = dropTarget.highlightRectInWindow.isEmpty ? hostView.rect(hostView.bounds, toHost: nil) : dropTarget.highlightRectInWindow
        return AIFloatingWindowTarget(
            key: key,
            peer: nil,
            title: dropTarget.title,
            place: dropTarget.zone.placeTitle,
            rect: rect,
            view: hostView,
            cornerRadius: dropTarget.cornerRadius,
            conversationKey: dropTarget.conversationKey ?? key,
            contextTarget: dropTarget,
            attach: { [weak self] contents in
                if let explicit {
                    contents.attachment = explicit
                } else {
                    contents.attachment = AIAssistantAttachment(
                        key: key,
                        title: dropTarget.title,
                        chipLabel: dropTarget.chipLabel,
                        symbol: dropTarget.symbol,
                        zone: dropTarget.zone,
                        context: dropTarget.contextSummary,
                        commands: [
                            AIAssistantAttachment.Command(text: "detach", description: L.aiFloating.assistantDetachFrom(dropTarget.chipLabel), run: { [weak self, weak contents] in
                                contents?.detach(key: key, note: nil)
                                self?.contextDropController.detach()
                            })
                        ],
                        onDetach: { [weak self] in
                            self?.contextDropController.undockKeepingContext()
                        }
                    )
                }
            }
        )
    }

    private func dropTarget(in window: PlatformWindow, at point: NSPoint) -> HoverTarget? {
        guard let target = AIFloatingAssistant.peerDropTarget?(window, point), let content = window.contentHost else {
            return nil
        }
        switch target.item {
        case let .peer(peer):
            return .peer(AIFloatingPeerTarget(peer: peer, rect: target.rect, view: content, cornerRadius: target.cornerRadius))
        case let .message(message, chat):
            return .message(AIFloatingMessageTarget(message: message, chat: chat, rect: target.rect, view: content, overlay: content, cornerRadius: target.cornerRadius, quote: AIFloatingMessageTarget.quote(message, chat: chat)))
        }
    }

    private func windowTarget(in window: PlatformWindow, at point: NSPoint) -> HoverTarget? {
        if let screenTarget = topModalScreenTarget(in: window, at: point) {
            return .window(makeFloatingWindowTarget(from: screenTarget))
        }
        for provider in AIFloatingAssistant.windowTargets {
            if let target = provider(context, window, point) {
                return .window(target)
            }
        }
        if let dropTarget = AssistantContextResolver.resolve(in: window, atWindowPoint: point) {
            return .window(makeFloatingWindowTarget(from: dropTarget))
        }
        return nil
    }

    private func topModalScreenTarget(in window: PlatformWindow, at point: NSPoint) -> AssistantDropTarget? {
        guard !AIFloatingAssistant.isLocked, let window = window as? AssistantWindow,
              let provider = LoomModals.controllers(in: window).last as? AssistantContextProviding else {
            return nil
        }
        return provider.assistantContextTarget(atWindowPoint: point)
    }

    private func keepsCurrentHover(_ current: HoverTarget, over target: HoverTarget?, in hovered: PlatformWindow, at point: NSPoint) -> Bool {
        guard current.window === hovered else { return false }
        let slack = AIFloatingAssistant.hoverSlack
        guard current.rect.insetBy(dx: -slack, dy: -slack).contains(point) else { return false }
        guard let target else { return true }
        return target.key == current.key || target.rect.contains(current.rect)
    }

    private func updateHover(allowsSlack: Bool = true) {
        guard let overlay, let dragPoint, let window, let screenPoint = toScreen(dragPoint) else {
            endHover()
            return
        }
        let application = Platform.current.application
        let number = application.windowNumber(at: screenPoint, below: overlay.windowNumber)
        guard let hovered = number == window.windowNumber ? window : application.window(number: number) else {
            advanceHover(externalTarget(number: number), at: screenPoint)
            return
        }
        let state = application.windowState(hovered)
        guard state.isOrderedIn, !state.isMinimized else {
            endHover()
            return
        }
        let windowPoint = hovered.convertFromScreen(CGRect(origin: screenPoint, size: .zero)).origin
        var target: HoverTarget?
        if hovered !== window {
            target = windowTarget(in: hovered, at: windowPoint)
        } else if LoomModals.has(in: window) {
            target = windowTarget(in: window, at: windowPoint)
        } else {
            target = AIFloatingAssistant.messageTarget?(context, windowPoint).map(HoverTarget.message) ?? dropTarget(in: window, at: windowPoint) ?? windowTarget(in: window, at: windowPoint)
        }
        if allowsSlack, target?.isRow != true, let current = hover?.target, target?.key != current.key || target?.window !== current.window, keepsCurrentHover(current, over: target, in: hovered, at: windowPoint) {
            target = current
        }
        advanceHover(target, at: screenPoint)
    }

    private func advanceHover(_ target: HoverTarget?, at point: NSPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let target else {
            endHover()
            return
        }
        guard let hover, hover.target.key == target.key, hover.target.window === target.window,
              let phase = hover.dwell.phase(at: point, now: now, allowsMovement: target.isRow) else {
            endHover()
            self.hover = (target, AIFloatingHoverDwell(origin: point, since: now))
            return
        }
        self.hover = (target, hover.dwell)
        if phase != .waiting, let place = highlightPlace(target) {
            if let highlight {
                highlight.follow(place)
            } else if let highlight = AIFloatingMessageHighlight(place, context: context) {
                self.highlight = highlight
                bubble.setEagerness(1)
                Platform.current.haptics.perform(.alignment, performanceTime: .now)
            }
        }
        if phase == .armed, bubble.eagerness < 2 {
            highlight?.arm()
            bubble.setEagerness(2)
            physics.jolt(.init(dx: 0, dy: 7))
            startTicking()
            Platform.current.haptics.perform(.levelChange, performanceTime: .now)
        }
    }

    private func endHover() {
        hover = nil
        highlight?.hide()
        highlight = nil
        bubble.setEagerness(0)
    }

    private func stopHovering() -> HoverTarget? {
        let armed = (hover?.target).flatMap { target in
            bubble.eagerness == 2 || (target.isRow && highlight != nil) ? target : nil
        }
        hoverTimer?.invalidate()
        hoverTimer = nil
        dragPoint = nil
        endHover()
        return armed
    }

    public func open(with target: AssistantDropTarget, attachment: AIAssistantAttachment? = nil) {
        if overlay == nil {
            updateVisibility()
        }
        if let targetWindow = target.window, let screen = Platform.current.screens.screen(for: targetWindow.frame), AIFloatingPlacement.space(on: screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let windowTarget = makeFloatingWindowTarget(from: target, attachment: attachment)
        attach(to: windowTarget)
    }

    private func syncPositionToDockedWindow(_ docked: LoomHostWindow) {
        guard let overlay, host != nil else { return }
        if let screen = Platform.current.screens.screen(for: docked.frame), AIFloatingPlacement.space(on: screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let localFrame = overlay.convertFromScreen(docked.frame)
        physics.target = AIFloatingContextDropController.dockedBubbleCenter(for: localFrame, in: fullSpace, bubbleSize: AIFloatingBubbleView.size, margin: AIFloatingPlacement.margin)
        startTicking()
        if panel != nil {
            layoutPanel()
        }
    }

    @discardableResult
    private func openChat(with peer: EngineRawPeer) -> AIAssistantChatContents {
        let chats = AIAssistantChats.shared(context: context)
        let conversation = chats.store.chatConversation(peer: peer.id.toInt64(), title: peer.displayTitle)
        let contents = chats.contents(conversation.id)
        contents.companion = peer
        if contents.place == nil {
            contents.place = L.aiFloating.assistantChat
        }
        present(contents)
        return contents
    }

    private func attach(to target: AIFloatingWindowTarget) {
        let chats = AIAssistantChats.shared(context: context)
        chats.settleLaunchChat()
        let contents: AIAssistantChatContents
        if let peer = target.peer {
            contents = chats.contents(chats.store.chatConversation(peer: peer.id.toInt64(), title: peer.displayTitle).id)
            contents.companion = peer
        } else if let key = target.conversationKey {
            contents = chats.contents(AIAssistantEmbeddedChat.conversation(key: key, title: target.title, chats: chats, place: .panel))
        } else {
            contents = generalContents()
        }
        contents.place = target.place
        if target.peer == nil, chats.store.conversation(contents.conversationId)?.title == AIAssistantConversations.defaultTitle {
            chats.rename(contents.conversationId, title: target.title)
        }
        if let ctxTarget = target.contextTarget {
            contextDropController.attachDirectly(ctxTarget)
            if let docked = ctxTarget.window {
                syncPositionToDockedWindow(docked)
            }
        }
        present(contents)
        target.attach(contents)
        focusInput()
    }

    private func present(_ target: AIAssistantChatContents) {
        if pinnedConversation != nil, taskLock == nil {
            if panel == nil {
                pinnedConversation = target.conversationId
                open()
            } else {
                pin(target.conversationId)
            }
            return
        }
        if panel == nil {
            transientTarget = target
            open()
            transientTarget = nil
        }
        if panel != nil, target !== contents {
            swap(to: target, forward: true)
        }
        refreshState()
    }

    private func ask(about target: AIFloatingMessageTarget) {
        guard let peer = target.chat ?? target.message.peers[target.message.id.peerId] else {
            if panel == nil {
                open()
            }
            guard panel != nil else {
                return
            }
            (contents ?? targetContents()).askAbout(target.quote, message: target.message)
            focusInput()
            return
        }
        let contents = openChat(with: peer)
        guard panel != nil else {
            return
        }
        contents.askAbout(target.quote, message: target.message)
        focusInput()
    }

    private func release(_ event: PlatformInputEvent) {
        guard let host, pressPoint != nil else { return }
        if moved, let point = fromScreen(screenPoint(event)) {
            dragPoint = CGPoint(x: point.x + grabOffset.dx, y: point.y + grabOffset.dy)
            updateHover(allowsSlack: false)
        }
        physics.release(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingPlacement.margin)
        startTicking()
        #if DEBUG
        floatDebug("BUBBLEDBG release moved=\(moved) panel=\(panel != nil) closing=\(closingPanel != nil) active=\(Platform.current.application.isActive)")
        #endif
        pressPoint = nil
        if let armed = stopHovering() {
            switch armed {
            case let .message(target):
                ask(about: target)
            case let .peer(target):
                let contents = openChat(with: target.peer)
                if panel != nil {
                    contents.quoteAttachment(kind: L.aiFloating.assistantChat, title: target.peer.displayTitle)
                    focusInput()
                }
            case let .window(target):
                attach(to: target)
            case let .external(target):
                let key = target.key
                attach(to: AIFloatingWindowTarget(key: key, peer: nil, title: target.appName, place: L.aiFloating.assistantMacApp, rect: target.frame, view: host, cornerRadius: target.cornerRadius, conversationKey: key, attach: { contents in
                    contents.attachment = AIAssistantAttachment(key: key, title: target.appName, context: {
                        return target.isRunning ? target.context : nil
                    }, commands: [
                        AIAssistantAttachment.Command(text: "detach", description: L.aiFloating.assistantStopWorkingWithApp, run: { [weak contents] in
                            contents?.detach(key: key, note: L.aiFloating.assistantDetachedFrom(target.appName))
                        })
                    ])
                    contents.quoteAttachment(kind: L.aiFloating.assistantMacApp, title: target.displayTitle)
                }))
            }
            return
        }
        if !moved {
            if panel == nil { open() } else { close(animated: true, reason: "duck clicked") }
        } else {
            contextDropController.undockKeepingContext()
            handBack()
        }
    }

    private func screensChanged() {
        guard let overlay else { return }
        if let space = AIFloatingPlacement.screen(in: Platform.current.screens, near: overlay.frame).map(AIFloatingPlacement.space(on:)), space != overlaySpace {
            setOverlaySpace(space, display: true)
        }
        guard host != nil else { return }
        physics.settle(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingPlacement.margin)
        startTicking()
        layoutPanel()
    }

    private func panelFrame(in bounds: NSRect) -> NSRect {
        let size = AIFloatingPanelResize.size(in: bounds, margin: AIFloatingPlacement.margin)
        return AIFloatingPlacement.panel(size, at: physics.target ?? physics.position, half: AIFloatingBubbleView.size.width / 2, in: bounds)
    }

    private func layoutPanel() {
        guard let panel, plan == nil, host != nil else { return }
        releasePanel()
        panel.frame = panelFrame(in: fullSpace)
    }

    private var bubbleRect: NSRect {
        let size = AIFloatingBubbleView.size
        let center = physics.target ?? physics.position
        return NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    static let panelMotion = LoomMotionPlan("ai.panel.motion", bundle: .module, tokens: ["morphFade"])
    private static let morphKeys = ["morph.position", "morph.bounds", "morph.cornerRadius", "morph.transform", "morph.opacity"]
    private static let duckMorphKeys = ["morph.duck.opacity", "morph.duck.transform"]

    private var duckMorphRect: NSRect {
        let center = NSPoint(x: bubbleRect.midX, y: bubbleRect.midY)
        let side = AIFloatingBubbleView.duckBodyRadius * 2
        return NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    private func removeDuckMorphAnimations() {
        for key in AIFloatingAssistant.duckMorphKeys { bubble.content?.layer?.removeAnimation(forKey: key) }
    }

    private final class HeaderAvatars {
        private weak var panel: AIFloatingPanelView?
        private let members: [Int64]

        init(panel: AIFloatingPanelView, members: [Int64]) {
            self.panel = panel
            self.members = members
            panel.content.layoutSubtreeIfNeeded()
        }

        private static func walk(_ view: PlatformHost, _ visit: (LoomView) -> Void) {
            if let loom = view as? LoomView { visit(loom) }
            for child in view.subhosts where !child.isHidden && child.alphaValue > 0 {
                walk(child, visit)
            }
        }

        func landing(_ index: Int, in target: PlatformHost) -> CGRect? {
            if index < members.count, let companion = headerElement(["companion:\(members[index])", "title|companion:\(members[index])"], leftmost: false, in: target) {
                return companion
            }
            if index > 0, let first = landing(0, in: target) {
                return first.insetBy(dx: first.width * 0.3, dy: first.height * 0.3)
            }
            return primaryFrame(in: target)
        }

        func primaryFrame(in target: PlatformHost) -> CGRect? {
            headerElement(["avatar.image"], leftmost: true, in: target)
        }

        private func headerElement(_ ids: [String], leftmost: Bool, in target: PlatformHost) -> CGRect? {
            guard let host = panel?.sheets, host.window != nil else { return nil }
            var best: CGRect?
            Self.walk(host) { loom in
                for id in ids {
                    guard let element = loom.element(id: id) else { continue }
                    let rect = loom.rect(of: element)
                    guard rect.width > 0, rect.height > 0 else { continue }
                    let inHost = loom.convert(rect, to: host)
                    let top = host.isFlipped ? inHost.minY : host.bounds.maxY - inHost.maxY
                    guard top < 96 else { continue }
                    if let current = best, leftmost ? inHost.minX >= current.minX : inHost.minX <= current.minX { continue }
                    best = inHost
                }
            }
            return best.map { host.rect($0, toHost: target) }
        }
    }

    private func duckBubbleMembers(_ key: [Int64], renderer: AIDuckChatBubbleRenderer) -> [Int64] {
        guard key.count > 3 else {
            renderer.setOverflow(0)
            return key
        }
        renderer.setOverflow(key.count - 2)
        return [key[0], key[1], AIDuckChatBubbleRenderer.overflowId]
    }

    private static var reducesMotion: Bool { Platform.current.accessibility.reduceMotion }

    private func headerCapsule(_ header: HeaderAvatars, count: Int, in view: PlatformHost) -> CGRect? {
        let frames = (0 ..< max(1, count)).compactMap { header.landing($0, in: view) }
        return frames.first.map { first in frames.dropFirst().reduce(first) { $0.union($1) } }
    }

    private func headerCorner(of panel: AIFloatingPanelView, in view: PlatformHost) -> CGRect? {
        let surface = panel.sheets
        guard surface.window != nil, surface.window === view.hostWindow, surface.bounds.width > 80, surface.bounds.height > 80 else { return nil }
        let side: CGFloat = 20
        let center = CGPoint(x: surface.bounds.maxX - 48, y: surface.isFlipped ? 32 : surface.bounds.maxY - 32)
        return surface.rect(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), toHost: view)
    }

    private func flyDuckBubble(into panel: AIFloatingPanelView) {
        guard let (slot, renderer) = duckSlot, duckBubbleKey != nil else { return }
        if AIFloatingAssistant.reducesMotion {
            duckBubbleKey = nil
            hideDuckBubble()
            return
        }
        let members = renderer.members
        let frames = renderer.avatarFrames()
        let header = HeaderAvatars(panel: panel, members: members)
        duckHeader = header
        let fallback = header.primaryFrame(in: slot) ?? headerCorner(of: panel, in: slot) ?? slot.rect(duckMorphRect.insetBy(dx: duckMorphRect.width * 0.3, dy: duckMorphRect.height * 0.3), fromHost: host)
        duckBubbleKey = nil
        let token = duckFlights.begin()
        duckFlightLive = false
        slot.layer?.zPosition = 2
        let now = ProcessInfo.processInfo.systemUptime
        let flightDuration = 0.42
        renderer.morphMembrane(opening: true, capsule: { [weak self, weak header, weak slot] in
            guard let self, let header, let slot else { return nil }
            return self.headerCapsule(header, count: members.count, in: slot)
        }, fallback: fallback, duration: flightDuration + Double(max(0, members.count - 1)) * 0.03, now: now)
        startDuckBubble()
        var pending = members.filter { frames[$0] != nil }.count
        let finish: () -> Void = { [weak self, weak renderer] in
            pending -= 1
            guard pending <= 0 else { return }
            guard let self, let renderer, self.duckFlights.active == token else { return }
            renderer.popMembrane()
            self.hideDuckBubble(afterPop: true)
        }
        for (index, id) in members.enumerated() {
            guard let from = frames[id] else { continue }
            renderer.fly(id, from: from, to: { [weak header, weak slot] in
                guard let header, let slot else { return nil }
                return header.landing(index, in: slot)
            }, fallback: fallback, duration: flightDuration, delay: Double(index) * 0.03, holds: true, now: now, completion: finish)
        }
        if pending == 0 {
            pending = 1
            finish()
        }
    }

    private func emergeDuckBubble(from panel: AIFloatingPanelView) {
        guard AIFloatingBubbleView.usesDuck, host != nil, !AIFloatingAssistant.reducesMotion else { return }
        releaseDuckBubble()
        let chats = AIAssistantChats.shared(context: context)
        guard let peerId = bubblePeerId(includingPanel: false) else { return }
        let agents = chats.chatAgentPeers(peerId)
        let key = [peerId] + agents.map { $0.id.toInt64() }
        let busy = chats.store.conversation(peer: peerId).map { chats.isBusy($0.id) } ?? false
        guard let (slot, renderer) = makeDuckBubble() else { return }
        let members = configureDuckBubble(slot, renderer, key: key, busy: busy)
        renderer.hideCore()
        slot.layer?.zPosition = 2
        duckBubbleKey = key
        let token = duckFlights.begin()
        duckFlightLive = true
        let header = HeaderAvatars(panel: panel, members: members)
        let landing = renderer.avatarFrames()
        let fallback = slot.rect(duckMorphRect, fromHost: host)
        let duration = 0.46
        let capsule = headerCapsule(header, count: members.count, in: slot) ?? fallback
        let now = ProcessInfo.processInfo.systemUptime
        renderer.morphMembrane(opening: false, capsule: { capsule }, fallback: capsule, duration: duration + Double(max(0, members.count - 1)) * AIDuckChatBubbleRenderer.closeStagger, now: now)
        startDuckBubble()
        var pending = members.filter { landing[$0] != nil }.count
        let finish: () -> Void = { [weak self] in
            pending -= 1
            guard pending <= 0 else { return }
            guard let self, self.duckFlights.active == token else { return }
            self.duckFlights.end(token)
            self.duckBubbleTick = ProcessInfo.processInfo.systemUptime
            self.startDuckBubble()
            self.updateDuckBubble()
        }
        for (index, id) in members.enumerated() {
            guard let to = landing[id] else { continue }
            let from = header.landing(index, in: slot) ?? fallback
            renderer.fly(id, from: from, to: { to }, fallback: to, duration: duration, delay: Double(index) * AIDuckChatBubbleRenderer.closeStagger, holds: false, now: now, completion: finish)
        }
        if pending == 0 {
            pending = 1
            finish()
        }
        loadDuckBubbleAvatars(key, agents: agents)
    }

    private func removeMorphAnimations(_ panel: AIFloatingPanelView) {
        for remove in [panel.content.layer?.removeAnimation(forKey:), panel.clip.removeAnimation(forKey:), panel.sheets.layer?.removeAnimation(forKey:)] as [((String) -> Void)?] {
            for key in AIFloatingAssistant.morphKeys { remove?(key) }
        }
        panel.content.handle("fly", [.null])
    }

    private func morph(_ panel: AIFloatingPanelView, opening: Bool) {
        let now = PlatformClock.now
        let duckMode = AIFloatingBubbleView.usesDuck
        let final = MorphState(rect: panel.frame, cornerRadius: panel.cornerRadius, openness: 1)
        let collapsedRect = duckMode ? duckMorphRect : bubbleRect
        let collapsed = MorphState(rect: collapsedRect, cornerRadius: collapsedRect.height / 2, openness: 0)
        if duckMode {
            if opening { flyDuckBubble(into: panel) } else { emergeDuckBubble(from: panel) }
        }
        var from = opening ? collapsed : final
        var velocity = MorphState.zero
        if let plan, now - planStart < plan.duration {
            from = plan.state(at: now - planStart)
            velocity = plan.velocity(at: now - planStart)
        }
        let plan = MorphPlan(from: from, to: opening ? final : collapsed, velocity: velocity, expanding: opening)
        generation += 1
        let generation = self.generation
        self.plan = plan
        planStart = now
        withoutLayerActions {
            panel.interruptResize()
            removeMorphAnimations(panel)
            panel.clipping = true
            bubble.content?.layer?.removeAnimation(forKey: "morph.opacity")
            removeDuckMorphAnimations()
            bubble.content?.alphaValue = duckMode ? 1 : 0
        }
        func point(_ p: CGPoint?) -> Value { [.double(Double(p?.x ?? 0)), .double(Double(p?.y ?? 0))] }
        func size(_ s: CGSize) -> Value { [.double(Double(s.width)), .double(Double(s.height))] }
        let times = plan.times
        let motion = Self.panelMotion("morph",
            .list(times.map { .list(plan.state(at: $0).values.map(Value.double)) }),
            .list(times.map { .double(plan.duration > 0 ? $0 / plan.duration : 0) }),
            .double(plan.duration), .double(now), .list(final.values.map(Value.double)),
            size(panel.content.bounds.size), point(panel.content.layer?.anchorPoint), point(panel.content.layer?.position),
            point(bubble.pivot), .bool(duckMode), .bool(opening))
        func play(_ name: String, _ layer: LoomHostLayer?, _ key: String = "morph") {
            guard let layer = layer?.appKitLayer, let track = motion[name] else { return }
            LoomHostedKeyframes.run(track, on: layer, key: key)
        }
        withoutLayerActions {
            play("panel", panel.content.layer)
            play("clip", panel.clip)
            play("host", panel.sheets.layer)
            panel.content.handle("fly", [motion["icon"] ?? .null])
            play("duck", bubble.content?.layer, "morph.duck")
            play("hide", panel.content.layer)
            play("show", bubble.content?.layer, "morph")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + plan.duration) { [weak self, weak panel] in
            guard let self, let panel, self.generation == generation else { return }
            self.morphFinished(panel, opening: opening)
        }
    }

    private func morphFinished(_ panel: AIFloatingPanelView, opening: Bool) {
        plan = nil
        if opening {
            withoutLayerActions {
                removeMorphAnimations(panel)
                panel.clipping = false
                if AIFloatingBubbleView.usesDuck {
                    bubble.content?.alphaValue = 0
                    removeDuckMorphAnimations()
                }
            }
            layoutPanel()
        } else {
            finishClose()
        }
    }

    private func finishClose() {
        guard let panel = closingPanel else { return }
        generation += 1
        plan = nil
        closingPanel = nil
        withoutLayerActions {
            panel.content.removeFromSuperview()
            removeMorphAnimations(panel)
        }
        chat?.viewDidDisappear(true)
        parkedPanel = panel
        contents?.setParked(true)
        withoutLayerActions {
            bubble.content?.alphaValue = 1
            bubble.content?.layer?.removeAnimation(forKey: "morph.opacity")
            removeDuckMorphAnimations()
        }
        apply()
        updateHints()
    }

    private func presentPanel(_ panel: AIFloatingPanelView, overlay: AssistantWindow, host: PlatformHost?, chat: LoomScreenHost?, embedding: PlatformHost? = nil) {
        self.panel = panel
        contents?.floatingWindow = overlay
        contents?.screenContext = { LocalAgentActionService.shared.screenContext() }
        chat?.viewWillAppear(true)
        if let embedding { panel.sheets.attachSlot(embedding, below: panel.sheets.subhosts.first) }
        if let host {
            host.attachSlot(panel.content, below: bubble.content ?? host.subhosts.first)
            if let content = bubble.content {
                host.attachSlot(content, below: nil)
                bubble.attached()
            }
            panel.content.layoutSubtreeIfNeeded()
        }
        chat?.viewDidAppear(true)
        focusInput()
        morph(panel, opening: true)
        installMonitor()
        if host != nil { updateHints() }
    }

    private func open() {
        defer { reportDuckForDictation() }
        guard !AIFloatingAssistant.isLocked, let host, let overlay, panel == nil else { return }
        registerFloating()
        defer {
            refreshHeaderIcon()
            offerSelection()
        }
        if !Platform.current.application.isActive {
            previousApp = Platform.current.workspace.frontmostApplication
        } else if let armedApp, !armedApp.isTerminated {
            previousApp = armedApp
        }
        armedApp = nil
        overlay._canBecomeKey = true
        overlay._canBecomeMain = true
        overlay.makeKey()
        overlay.makeMain()
        Platform.current.application.activateCooperatively()
        if let closing = closingPanel {
            closingPanel = nil
            presentPanel(closing, overlay: overlay, host: nil, chat: chat)
            return
        }
        let target = transientTarget ?? pinnedContents() ?? unreadParkedContents() ?? targetContents()
        if let parked = parkedPanel, let current = chat, let currentContents = contents, currentContents !== target {
            target.floatingWindow = overlay
            prepareChat(target, size: parked.frame.size)
            if spare?.contents === target, let incoming = spare?.chat {
                spare = nil
                current.view.removeFromSuperview()
                keepSpare(currentContents, current)
                chat = incoming
                contents = target
                parked.sheets.attachSlot(incoming.view, below: parked.sheets.subhosts.first)
            } else {
                target.floatingWindow = nil
                currentContents.setParked(false, viewed: false)
                parked.content.removeFromSuperview()
                parkedPanel = nil
                chat = nil
                contents = nil
            }
        }
        if let parked = parkedPanel, let chat {
            parkedPanel = nil
            self.panel = parked
            contents?.setParked(false)
            contents?.floatingWindow = overlay
            contents?.screenContext = { LocalAgentActionService.shared.screenContext() }
            parked.frame = panelFrame(in: fullSpace)
            presentPanel(parked, overlay: overlay, host: host, chat: chat)
            return
        }
        let final = panelFrame(in: fullSpace)
        guard let panel = AIFloatingPanelView(frame: final, context: context) else { return }
        let contents = target
        contents.floatingWindow = overlay
        contents.screenContext = { LocalAgentActionService.shared.screenContext() }
        guard let page = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64())), "assistant": true], native: ["contents": contents]) as? LoomScreenController else {
            contents.screenContext = nil
            contents.floatingWindow = nil
            return
        }
        let chat = LoomNavigationHost(page, context.window)
        self.contents = contents
        self.chat = chat
        panel.setAvatar(bubble.avatarImage)
        self.panel = panel
        chat.loadViewIfNeeded(NSRect(origin: .zero, size: final.size))
        chat.view.frame = NSRect(origin: .zero, size: final.size)
        presentPanel(panel, overlay: overlay, host: host, chat: chat, embedding: chat.view)
    }

    private func offerSelection() {
        guard panel != nil, let contents else {
            return
        }
        guard let selection = AIFloatingAssistant.selectedMessages?(context), AIAssistantChats.shared(context: context).store.conversation(contents.conversationId)?.peer == selection.peer.id.toInt64() else {
            contents.dropSelection()
            return
        }
        contents.askAboutSelection(peer: selection.peer, ids: selection.ids, clear: selection.clear)
    }

    private func switchConversation(_ id: Int32?) {
        taskLock = nil
        if pinnedConversation != nil {
            pinnedConversation = id
        }
        chosenConversation = id
        prefersGeneral = true
        guard panel != nil else {
            return
        }
        swap(to: pinnedContents() ?? targetContents(), forward: id != nil)
    }

    private var generalId: Int32 {
        let chats = AIAssistantChats.shared(context: context)
        chats.settleLaunchChat()
        if let chosen = chosenConversation, chats.store.conversation(chosen) != nil {
            return chosen
        }
        if let current = chats.store.conversation(chats.store.current), current.isDisposable {
            return current.id
        }
        return chats.freshChat(project: nil, in: .panel) ?? chats.fallbackChat
    }

    private func forget(_ id: Int32) {
        if taskLock == id { taskLock = nil }
        if chosenConversation == id { chosenConversation = nil }
        if pinnedConversation == id { pinnedConversation = nil }
    }

    private func generalContents() -> AIAssistantChatContents {
        let id = generalId
        if id == AIAssistantConversation.mainId {
            chosenConversation = nil
        }
        return AIAssistantChats.shared(context: context).contents(id)
    }

    private func chatContents(_ current: (peer: EngineRawPeer, title: String, place: String)) -> AIAssistantChatContents {
        let chats = AIAssistantChats.shared(context: context)
        let conversation = chats.store.chatConversation(peer: current.peer.id.toInt64(), title: current.title)
        let contents = chats.contents(conversation.id)
        contents.companion = current.peer
        contents.place = current.place
        return contents
    }

    private func pinnedContents() -> AIAssistantChatContents? {
        let chats = AIAssistantChats.shared(context: context)
        guard let pinned = pinnedConversation else {
            return nil
        }
        guard let conversation = chats.store.conversation(pinned) else {
            pinnedConversation = nil
            return nil
        }
        if let peer = conversation.peer, let current = AIFloatingAssistant.currentChat?(context), current.peer.id.toInt64() == peer {
            return chatContents(current)
        }
        return chats.contents(pinned)
    }

    private func switcherConversations() -> [AIAssistantConversation] {
        let store = AIAssistantChats.shared(context: context).store
        let shown = contents?.conversationId
        let list = (store.pinned + store.recents).filter { conversation in
            guard conversation.agent == nil else {
                return false
            }
            if conversation.unread > 0 {
                return true
            }
            if conversation.id == pinnedConversation || conversation.id == shown {
                return true
            }
            return !AIAssistantChats.shared(context: context).isBlank(conversation.id)
        }
        return list.filter { $0.unread > 0 } + list.filter { $0.unread == 0 }
    }

    private struct ChatMenu: LoomEncodableRecord {
        struct Chat: Encodable {
            let id: Int32?, title: String, avatar: String?, busy: Bool, unread: Int
        }
        let pinned: Int32?, current: Chat?, chats: [Chat]
    }

    private struct SwapReveal: LoomEncodableRecord {
        let x, y, width, height: Double, forward: Bool
    }

    private func chatMenuData() -> (data: Value, peers: [Int64], pick: (Value) -> Void) {
        let chats = AIAssistantChats.shared(context: context)
        var list = switcherConversations()
        var current: ChatMenu.Chat?
        var peers: [Int64] = []
        if pinnedConversation != nil, let chat = AIFloatingAssistant.currentChat?(context) {
            let peer = chat.peer.id.toInt64()
            let existing = chats.store.conversation(peer: peer)
            if existing == nil || existing?.id != contents?.conversationId {
                list.removeAll { $0.peer == peer }
                peers.append(peer)
                current = .init(id: nil, title: chat.title, avatar: AIChatAvatars.name(peer), busy: existing.map { chats.isBusy($0.id) } ?? false, unread: existing?.unread ?? 0)
            }
        }
        let rows = list.map { conversation -> ChatMenu.Chat in
            let shown = conversation.id == contents?.conversationId
            if let peer = conversation.peer { peers.append(peer) }
            return ChatMenu.Chat(id: conversation.id, title: conversation.title, avatar: conversation.peer.map(AIChatAvatars.name), busy: chats.isBusy(conversation.id), unread: shown ? 0 : conversation.unread)
        }
        let data = ChatMenu(pinned: pinnedConversation, current: current, chats: rows).loomValue
        return (data, peers, { [weak self] id in
            guard let self else { return }
            switch id.asString {
            case "auto":
                self.pin(nil)
            case "new":
                let chats = AIAssistantChats.shared(context: self.context)
                guard let created = chats.freshChat(project: nil, in: .panel) else { return chats.storeFull() }
                self.pin(created)
            case "temporary":
                let chats = AIAssistantChats.shared(context: self.context)
                guard let created = chats.makeTemporaryChat(in: .panel) else { return chats.storeFull() }
                self.pin(created)
                chats.changed()
            case "current":
                guard let current = AIFloatingAssistant.currentChat?(self.context) else { return }
                self.pin(self.chatContents(current).conversationId)
            default:
                guard let pair = id.asList, pair.count == 2, let conversation = pair[1].asInt else { return }
                self.pin(Int32(conversation))
            }
        })
    }

    private func refreshHeaderIcon() {
        chat?.applyAppearance(theme)
    }

    private func pin(_ id: Int32?) {
        taskLock = nil
        let previous = pinnedConversation
        pinnedConversation = id
        defer {
            if let previous, previous != id {
                AIAssistantChats.shared(context: context).leaveTemporaryChat(previous)
            }
        }
        if id == nil {
            prefersGeneral = false
        }
        guard panel != nil else {
            refreshState()
            return
        }
        let target = pinnedContents() ?? targetContents()
        if target === contents {
            refreshState()
            refreshHeaderIcon()
        } else {
            swap(to: target, forward: id != nil)
        }
    }

    private func targetContents() -> AIAssistantChatContents {
        guard !prefersGeneral, let current = AIFloatingAssistant.currentChat?(context) else {
            return generalContents()
        }
        return chatContents(current)
    }

    private func isChatContext(_ contents: AIAssistantChatContents) -> Bool {
        return AIAssistantChats.shared(context: context).store.conversation(contents.conversationId)?.peer != nil
    }

    private func unreadParkedContents() -> AIAssistantChatContents? {
        let chats = AIAssistantChats.shared(context: context)
        return [contents, spare?.contents].compactMap { $0 }.first { chats.has($0) && (chats.store.conversation($0.conversationId)?.unread ?? 0) > 0 }
    }

    private func updateHints() {
        for item in [contents, spare?.contents].compactMap({ $0 }) {
            item.switchHint = item === contents ? alternateTitle(for: item) : nil
        }
    }

    private func alternateTitle(for contents: AIAssistantChatContents) -> String? {
        guard panel != nil, self.contents === contents, let current = AIFloatingAssistant.currentChat?(context) else {
            return nil
        }
        if isChatContext(contents) {
            let store = AIAssistantChats.shared(context: context).store
            return store.conversation(chosenConversation ?? store.current).flatMap { $0.peer == nil && $0.agent == nil && !$0.isMain ? $0.title : nil } ?? AIAssistantConversations.defaultTitle
        }
        return current.title
    }

    private func toggleContext() {
        guard let contents, panel != nil else {
            return
        }
        let toGeneral = isChatContext(contents)
        if !toGeneral, AIFloatingAssistant.currentChat?(context) == nil {
            return
        }
        taskLock = nil
        pinnedConversation = nil
        prefersGeneral = toGeneral
        swap(to: targetContents(), forward: toGeneral)
    }

    private func prepareChat(_ target: AIAssistantChatContents, size: NSSize) {
        guard spare?.contents !== target, let page = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64())), "assistant": true], native: ["contents": target]) as? LoomScreenController else { return }
        let chat = LoomNavigationHost(page, context.window)
        target.setParked(true)
        let frame = NSRect(origin: .zero, size: size)
        chat.loadViewIfNeeded(frame)
        chat.view.frame = frame
        keepSpare(target, chat)
    }

    private func keepSpare(_ contents: AIAssistantChatContents, _ chat: LoomScreenHost) {
        if let spare, spare.contents !== contents {
            spare.contents.setParked(false, viewed: false)
            spare.contents.switchHint = nil
        }
        spare = (contents, chat)
    }

    private func swap(to target: AIAssistantChatContents, forward: Bool) {
        finishSwap?()
        guard let panel, let old = chat, let oldContents = contents, target !== oldContents else { return }
        target.floatingWindow = overlay
        prepareChat(target, size: panel.sheets.bounds.size)
        guard spare?.contents === target, let incoming = spare?.chat else {
            target.floatingWindow = nil
            return
        }
        spare = nil
        target.floatingWindow = overlay
        target.screenContext = { LocalAgentActionService.shared.screenContext() }
        incoming.view.frame = panel.sheets.bounds
        incoming.viewWillAppear(true)
        panel.sheets.addSubview(incoming.view, positioned: forward ? .above : .below, relativeTo: old.view)
        target.setParked(false)
        chat = incoming
        contents = target
        incoming.viewDidAppear(true)
        focusInput()

        let bounds = panel.sheets.bounds
        let front = forward ? incoming.view : old.view
        let back = forward ? old.view : incoming.view
        let clicked = overlay.map { front.point($0.pointerLocation, fromHost: nil) } ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let timeline = makeSwapTimeline()?.view
        let reveal = SwapReveal(x: Double(clicked.x), y: Double(clicked.y), width: Double(bounds.width), height: Double(bounds.height), forward: forward).loomValue
        var finished = false
        let finish = { [weak self, weak incoming, weak timeline] in
            guard !finished else { return }
            finished = true
            if let incoming {
                timeline?.stopMirroringKeyframes(onto: incoming.view)
            }
            if oldContents !== self?.contents {
                oldContents.screenContext = nil
                oldContents.floatingWindow = nil
            }
            timeline?.stopMirroringKeyframes(onto: old.view)
            old.viewWillDisappear(false)
            old.view.removeFromSuperview()
            old.viewDidDisappear(false)
            oldContents.setParked(true)
            self?.keepSpare(oldContents, old)
            self?.finishSwap = nil
            oldContents.switchHint = nil
            self?.refreshState()
            self?.refreshHeaderIcon()
        }
        finishSwap = finish
        updateHints()
        guard let timeline, timeline.handle("run", [reveal]) else { return finish() }
        timeline.mirrorKeyframes(of: "ai.swap.back", onto: back, holdsLastFrame: true)
        if !timeline.mirrorKeyframes(of: "ai.swap.front", onto: front, holdsLastFrame: true, completesWhenCut: true, completion: finish) { finish() }
    }

    private func makeSwapTimeline() -> LoomEmbeddedScreen? {
        if let swapTimeline {
            return swapTimeline
        }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI, let screen = LoomEmbeddedScreen(
            AIFloatingAssistant.swapSource,
            environment: environment,
            account: nil,
            frame: CGRect(x: 0, y: 0, width: 1, height: 1),
            automaticallyUpdatesAppearance: false,
            prefetchImages: false,
            rendersInitially: false
        ) else {
            return nil
        }
        swapTimeline = screen
        return screen
    }

    static let swapSource: LoomScreenSource = .bundled(id: "ai.floating.swap", bundle: .module)

    private func focusInput() {
        let inner = (chat as? LoomNavigationHost)?.controller ?? chat
        guard let responder = inner?.firstResponder() ?? chat?.firstResponder() else { return }
        overlay?.makeFirstResponder(responder)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel != nil, self.overlay?.focusTarget !== responder else { return }
            self.overlay?.makeFirstResponder(responder)
        }
    }

    public func hideForCapture() -> () -> Void {
        let views = [bubble.content, panel?.content, closingPanel?.content].compactMap { $0 }
        let previous = views.map(\.alphaValue)
        withoutLayerActions { views.forEach { $0.alphaValue = 0 } }
        Platform.current.compositor.flush()
        return { withoutLayerActions { zip(views, previous).forEach { $0.alphaValue = $1 } } }
    }

    public func toggle() {
        guard AIFloatingAssistant.isShown, bubble.isAttached else { return }
        if panel == nil { open() } else { close(animated: true, reason: "toggled") }
    }

    private static let navigationKeys: Set<UInt16> = [115, 116, 119, 121, 123, 124]

    private func modalWindow(for window: AssistantWindow) -> AssistantWindow {
        guard panel != nil, let overlay, overlay.isVisible, window === self.window, overlay.isKeyWindow || Platform.current.application.keyWindow === overlay else { return window }
        return overlay
    }

    private var isOpening: Bool { panel != nil && plan != nil }

    private func installMonitor() {
        removeMonitor()
        LoomModalView.windowRedirect = { [weak self] window in
            (window as? AssistantWindow).flatMap { sameKind(self?.modalWindow(for: $0), as: window) } ?? window
        }
        LoomModalView.parentViewRedirect = { [weak self] window in
            guard let self, let panel = self.panel, panel.isAttached, window === self.overlay else { return nil }
            return panel.sheets
        }
        outsideMonitor = Platform.current.input.monitorGlobal([.mouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, self.panel != nil, let overlay = self.overlay else {
                return
            }
            let point = Platform.current.input.mouseLocation
            let modal = overlay.hasSheet || LoomModals.has(in: overlay)
            _ = self.apply(self.decide(.otherApp, at: point, hitsPanel: false, modal: modal), source: .otherApp, event: event, point: point)
        }
        moveMonitor = Platform.current.input.monitorLocal([.mouseMoved]) { [weak self] event in
            self?.shieldPassThrough()
            return event
        }
        globalMoveMonitor = Platform.current.input.monitorGlobal([.mouseMoved]) { [weak self] _ in
            self?.shieldPassThrough()
        }
        monitor = Platform.current.input.monitorLocal([.mouseDown, .mouseDragged, .mouseUp, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, let overlay = self.overlay else {
                return event
            }
            if let window = self.window, event.hostWindow === window {
                if self.forwardingPress, event.kind == .mouseDragged || event.kind == .mouseUp {
                    self.forward(event, from: window, panel: panel)
                    return nil
                }
                guard event.kind == .mouseDown else {
                    return event
                }
                let point = window.convertPoint(toScreen: event.locationInWindow)
                let modal = window.hasSheet || LoomModals.has(in: window) || Platform.current.application.hasModalWindow
                return self.apply(self.decide(.mainWindow, at: point, hitsPanel: false, modal: modal), source: .mainWindow, event: event, point: point)
            }
            guard event.hostWindow === overlay else {
                return event
            }
            let event = AIFloatingAssistant.placed(event, in: overlay)
            if event.kind == .mouseDragged || event.kind == .mouseUp {
                if self.resizePress != nil {
                    return self.handleResize(event, panel: panel)
                }
                return self.handleHeaderDrag(event, panel: panel)
            }
            if event.kind == .mouseDown {
                if self.beginResize(event, panel: panel) {
                    return nil
                }
                self.beginHeaderPress(event, panel: panel)
            }
            if event.kind == .keyDown, event.keyPress == 53 {
                if overlay.hasSheet || LoomModals.has(in: overlay) {
                    return event
                }
                let inner = (self.chat as? LoomNavigationHost)?.controller ?? self.chat
                switch inner?.escapeKeyAction() {
                case .invoked:
                    return nil
                case .invokeNext:
                    return event
                default:
                    self.close(animated: true, reason: "escape")
                    return nil
                }
            }
            if event.kind == .keyDown, let key = event.keyPress, AIFloatingAssistant.navigationKeys.contains(key), !overlay.hasSheet, !LoomModals.has(in: overlay), overlay.hasFocus(in: panel.content), overlay.keyDownInFirstResponder(event) {
                return nil
            }
            if event.kind == .mouseDown, let host = self.host {
                let local = host.point(event.locationInWindow, fromHost: nil)
                let inside = overlay.host(at: event.locationInWindow)?.isWithin(panel.content) ?? false
                let point = overlay.convertPoint(toScreen: event.locationInWindow)
                let modal = overlay.hasSheet || LoomModals.has(in: overlay)
                return self.apply(self.decide(.overlay, at: point, hitsPanel: inside || self.isOverlayAbove(panel, at: local), modal: modal), source: .overlay, event: event, point: point)
            }
            return event
        }
    }

    private func reportDuckForDictation() {
        guard let overlay, overlay.isVisible, let screen = overlay.displayFrame, bubble.isAttached, let rect = bubbleScreenRect else {
            AIDuckDictationReporter.shared.update(self, nil)
            return
        }
        let beak = bubble.duckBeak
        let open = panel != nil || closingPanel != nil || plan != nil
        AIDuckDictationReporter.shared.update(self, AIDuckDictationReporter.State(shown: true, open: open, mouth: CGPoint(x: rect.midX + beak.dx, y: rect.midY + beak.dy), screen: screen, tint: AIFloatingBubbleView.usesDuck ? bubble.duckTint : []))
    }

    static func deliverDuckCue(_ cue: AIDuckDictationReporter.Cue) {
        for assistant in instances.allObjects where assistant.bubble.isAttached && assistant.panel == nil {
            switch cue.kind {
            case "words":
                assistant.bubble.duckSpeak(cue.count, every: cue.every, after: cue.delay)
            case "smile":
                assistant.bubble.duckSmile(after: cue.delay)
            default:
                break
            }
        }
    }

    private var bubbleScreenRect: NSRect? {
        guard let overlay, let host, bubble.content?.window === overlay else {
            return nil
        }
        return overlay.convertToScreen(host.rect(bubble.frame, toHost: nil))
    }

    private func screenRect(of panel: AIFloatingPanelView) -> NSRect? {
        guard let overlay, let host, panel.content.window === overlay else {
            return nil
        }
        return overlay.convertToScreen(host.rect(panel.frame, toHost: nil))
    }

    private func shieldRects() -> [NSRect] {
        guard let overlay, let host else {
            return []
        }
        var rects = [bubble.frame]
        if isOpening, let panel {
            rects.append(panel.frame.union(bubbleRect))
        }
        return rects.map { overlay.convertToScreen(host.rect($0, toHost: nil)) }
    }

    private func windowsAbove() -> [PlatformWindow] {
        guard let overlay else {
            return []
        }
        return Platform.current.application.windows(above: overlay).filter { $0 !== window }
    }

    private func popupRects() -> [NSRect] {
        return windowsAbove().flatMap { $0.openMenuFrames }
    }

    private func decide(_ source: AIFloatingClickPolicy.Source, at point: NSPoint, hitsPanel: Bool, modal: Bool) -> AIFloatingClickPolicy.Decision {
        let context = AIFloatingClickPolicy.Context(source: source, point: point, panel: panel.flatMap(screenRect(of:)), shields: shieldRects(), popups: popupRects(), hitsPanel: hitsPanel, opening: isOpening, modal: modal)
        return AIFloatingClickPolicy.decide(context)
    }

    private func apply(_ decision: AIFloatingClickPolicy.Decision, source: AIFloatingClickPolicy.Source, event: PlatformInputEvent, point: NSPoint) -> PlatformInputEvent? {
        switch decision {
        case .pass:
            return event
        case let .keep(redispatch):
            Logger.shared.log("AIAssistant", "floating kept open: a click inside the panel reached the \(source.rawValue), redispatch \(redispatch) \(clickState(at: point))")
            overlay?.ignoresMouseEvents = false
            if redispatch {
                self.redispatch(event, at: point, follow: source == .mainWindow)
            }
            return nil
        case .dismissPopups:
            Logger.shared.log("AIAssistant", "floating kept open: a click in the \(source.rawValue) dismissed its menu \(clickState(at: point))")
            LoomMenuPresenter.closeAll()
            return nil
        case let .close(swallow):
            close(animated: true, reason: "click in the \(source.rawValue)", at: point)
            if swallow {
                swallowRestOfPress()
                return nil
            }
            return event
        }
    }

    private func clickState(at point: NSPoint) -> String {
        func text(_ rect: NSRect?) -> String {
            return rect.map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height)))" } ?? "none"
        }
        let hit = overlay.flatMap { $0.host(at: $0.convertPoint(fromScreen: point)) }.map { String(describing: type(of: $0)) } ?? "nil"
        let target = panel ?? closingPanel
        return "point=(\(Int(point.x)),\(Int(point.y))) panel=\(text(target.flatMap(screenRect(of:)))) bubble=\(text(bubbleScreenRect)) ignores=\(overlay?.ignoresMouseEvents ?? true) hit=\(hit) opening=\(isOpening) active=\(Platform.current.application.isActive) key=\(overlay?.isKeyWindow ?? false) popups=\(popupRects().count) above=\(windowsAbove().map { NSStringFromClass(type(of: $0 as AnyObject)) })"
    }

    private func shieldPassThrough() {
        guard let overlay, overlay.ignoresMouseEvents, let host, let panel, !AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: ProcessInfo.processInfo.systemUptime) else {
            return
        }
        let local = host.point(overlay.convertPoint(fromScreen: Platform.current.input.mouseLocation), fromHost: nil)
        if panelShield(panel).contains(where: { $0.contains(local) }) {
            overlay.ignoresMouseEvents = false
        }
    }

    private func routeScroll(_ event: PlatformInputEvent) -> Bool {
        guard let overlay, let host else {
            return false
        }
        let local = host.point(event.locationInWindow, fromHost: nil)
        let slack = AIFloatingClickPolicy.slack
        let overPanel = panel.map { $0.frame.insetBy(dx: -slack, dy: -slack).contains(local) } ?? false
        let pressing = pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil
        let point = overlay.convertPoint(toScreen: event.locationInWindow)
        let below = Platform.current.application.receiver(at: point, below: overlay)
        switch AIFloatingScrollPolicy.route(overPanel: overPanel, pressing: pressing, ownWindowBelow: below != nil) {
        case .keep:
            return false
        case .forward:
            holdScrollPass()
            below?.deliverScroll(event, at: point)
            return true
        case .passThrough:
            holdScrollPass()
            return true
        }
    }

    private func holdScrollPass() {
        scrollPassUntil = ProcessInfo.processInfo.systemUptime + AIFloatingScrollPolicy.hold
        overlay?.ignoresMouseEvents = true
        guard scrollMonitor == nil else {
            return
        }
        scrollMonitor = Platform.current.input.monitorLocal([.scroll]) { [weak self] event in
            self?.extendScrollPass()
            return event
        }
        globalScrollMonitor = Platform.current.input.monitorGlobal([.scroll]) { [weak self] _ in
            self?.extendScrollPass()
        }
    }

    private func extendScrollPass() {
        scrollPassUntil = AIFloatingScrollPolicy.extended(until: scrollPassUntil, now: ProcessInfo.processInfo.systemUptime)
    }

    private func endScrollPass() {
        scrollPassUntil = nil
        Self.removeEventMonitor(&scrollMonitor)
        Self.removeEventMonitor(&globalScrollMonitor)
    }

    private func panelShield(_ panel: AIFloatingPanelView) -> [NSRect] {
        let slack = AIFloatingClickPolicy.slack
        var rects = [panel.frame.insetBy(dx: -slack, dy: -slack), bubble.frame]
        if isOpening { rects.append(panel.frame.union(bubbleRect)) }
        return rects
    }

    private func redispatch(_ event: PlatformInputEvent, at point: NSPoint, follow: Bool) {
        guard let overlay, let panel else { return }
        if !Platform.current.application.isActive { Platform.current.application.activateCooperatively() }
        if !overlay.isKeyWindow { overlay.makeKey() }
        let up: PlatformEventKind = event.kind == .rightMouseDown ? .rightMouseUp : event.kind == .otherMouseDown ? .otherMouseUp : .mouseUp
        let make = { (kind: PlatformEventKind) -> PlatformInputEvent? in
            event.replayed(as: kind, at: overlay.convertPoint(fromScreen: point), in: overlay)
        }
        forwardingPress = follow
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel, let down = make(event.kind) else {
                self?.forwardingPress = false
                return
            }
            if down.kind == .mouseDown { self.beginHeaderPress(down, panel: panel) }
            overlay.sendEvent(down)
            if !follow, let release = make(up) { overlay.sendEvent(release) }
        }
    }

    private func forward(_ event: PlatformInputEvent, from window: AssistantWindow, panel: AIFloatingPanelView) {
        guard let overlay else {
            forwardingPress = false
            return
        }
        if event.kind == .mouseUp { forwardingPress = false }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel else { return }
            guard let copy = event.moved(to: overlay.convertPoint(fromScreen: point), in: overlay) else { return }
            guard self.handleHeaderDrag(copy, panel: panel) != nil else { return }
            overlay.sendEvent(copy)
        }
    }

    private func swallowRestOfPress() {
        Self.removeEventMonitor(&swallowMonitor)
        swallowMonitor = Platform.current.input.monitorLocal([.mouseDragged, .mouseUp]) { [weak self] event in
            guard let self, event.hostWindow === self.window || (event.hostWindow != nil && event.hostWindow === self.overlay) else { return event }
            if event.kind == .mouseUp { Self.removeEventMonitor(&self.swallowMonitor) }
            return nil
        }
    }

    private func beginHeaderPress(_ event: PlatformInputEvent, panel: AIFloatingPanelView) {
        headerPress = nil
        draggingPanel = false
        guard plan == nil, let host, let point = point(event), panel.frame.contains(point), !isOverlayAbove(panel, at: point) else { return }
        let header = host.isFlipped ? NSRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width, height: AIFloatingAssistant.headerHeight) : NSRect(x: panel.frame.minX, y: panel.frame.maxY - AIFloatingAssistant.headerHeight, width: panel.frame.width, height: AIFloatingAssistant.headerHeight)
        guard header.contains(point) else { return }
        let center = physics.target ?? physics.position
        headerPress = (point, panel.frame, center.x > panel.frame.midX, center.y > panel.frame.midY)
    }

    private func handleHeaderDrag(_ event: PlatformInputEvent, panel: AIFloatingPanelView) -> PlatformInputEvent? {
        guard let press = headerPress, host != nil, let point = point(event) else { return event }
        let bounds = fullSpace
        if event.kind == .mouseUp {
            headerPress = nil
            guard draggingPanel else { return event }
            draggingPanel = false
            settlePanel(panel, in: bounds)
            return nil
        }
        if !draggingPanel, hypot(point.x - press.point.x, point.y - press.point.y) < 4 { return event }
        draggingPanel = true
        let frame = AIFloatingPlacement.contained(press.frame.offsetBy(dx: point.x - press.point.x, dy: point.y - press.point.y), in: bounds)
        placePanel(panel, in: frame, right: press.right, top: press.top)
        return nil
    }

    private func beginResize(_ event: PlatformInputEvent, panel: AIFloatingPanelView) -> Bool {
        resizePress = nil
        guard plan == nil, let host, let point = point(event), !isOverlayAbove(panel, at: point) else { return false }
        guard let cursor = panel.grab(at: point, slack: AIFloatingClickPolicy.slack, flipped: host.isFlipped) else { return false }
        headerPress = nil
        draggingPanel = false
        let center = physics.target ?? physics.position
        resizePress = (cursor, center.x > panel.frame.midX, center.y > panel.frame.midY)
        Platform.current.cursor.set(cursor)
        return true
    }

    private func handleResize(_ event: PlatformInputEvent, panel: AIFloatingPanelView) -> PlatformInputEvent? {
        guard let press = resizePress, host != nil, let point = point(event) else {
            interruptResize()
            return event
        }
        if event.kind == .mouseUp {
            finishResize(panel)
            return nil
        }
        guard let frame = panel.drag(to: point, bounds: fullSpace, margin: AIFloatingPlacement.margin) else {
            interruptResize()
            return nil
        }
        placePanel(panel, in: frame, right: press.right, top: press.top)
        Platform.current.cursor.set(press.cursor)
        return nil
    }

    private func releasePanel() {
        headerPress = nil
        if draggingPanel { draggingPanel = false }
        guard resizePress != nil else { return }
        panel.map { AIFloatingPanelResize.store($0.frame.size) }
        interruptResize()
    }

    private func interruptResize() {
        resizePress = nil
        panel?.interruptResize()
    }

    private func placePanel(_ panel: AIFloatingPanelView, in frame: NSRect, right: Bool, top: Bool) {
        panel.frame = frame
        let half = AIFloatingBubbleView.size.width / 2
        let center = CGPoint(x: right ? frame.maxX - half : frame.minX + half, y: top ? frame.maxY - half : frame.minY + half)
        physics = AIFloatingPhysics(position: center)
        apply()
    }

    private func finishResize(_ panel: AIFloatingPanelView?) {
        interruptResize()
        guard let panel, host != nil else { return }
        AIFloatingPanelResize.store(panel.frame.size)
        settlePanel(panel, in: fullSpace)
    }

    private func settlePanel(_ panel: AIFloatingPanelView, in bounds: @autoclosure () -> NSRect) {
        physics.target = nil
        physics.velocity = .zero
        savePosition()
        panel.settle(in: panelFrame(in: bounds()))
    }

    private func isOverlayAbove(_ panel: AIFloatingPanelView, at point: NSPoint) -> Bool {
        guard let hosts = host?.subhosts, let index = hosts.firstIndex(where: { $0 === panel.content }), let hit = overlay?.host(at: point) else { return false }
        return hosts[(index + 1)...].contains { $0 !== bubble.content && hit.isWithin($0) }
    }

    private func removeMonitor() {
        Self.removeEventMonitor(&monitor)
        Self.removeEventMonitor(&outsideMonitor)
        Self.removeEventMonitor(&moveMonitor)
        Self.removeEventMonitor(&globalMoveMonitor)
        forwardingPress = false
    }

    private func close(animated: Bool, reason: String, at point: NSPoint? = nil) {
        defer { reportDuckForDictation() }
        if panel != nil {
            Logger.shared.log("AIAssistant", "floating close: \(reason) \(clickState(at: point ?? Platform.current.input.mouseLocation))")
        }
        removeMonitor()
        interruptResize()
        guard let panel else {
            if !animated { finishClose() }
            return
        }
        if let overlay {
            for case let sheet as ModalPresentable in LoomModals.controllers(in: overlay) where sheet.view.isDescendant(of: panel.sheets) {
                sheet.close(animationType: .common)
            }
        }
        self.panel = nil
        closingPanel = panel
        contents?.screenContext = nil
        contents?.floatingWindow = nil
        chat?.viewWillDisappear(animated)
        if let overlay {
            if overlay.hasFocus(in: panel.content) {
                overlay.makeFirstResponder(nil)
            }
            overlay._canBecomeKey = false
            overlay._canBecomeMain = false
            let previous = previousApp
            previousApp = nil
            let host = window.flatMap { $0.isVisible && ($0 as? MainCapableWindow)?.isMiniaturized != true ? $0 : nil }
            if overlay.isMainWindow, let host { (host as? MainCapableWindow)?.makeMain() }
            if overlay.isKeyWindow, let previous, !previous.isTerminated, !previous.isCurrent {
                overlay.resignKey()
                previous.activate()
            } else if overlay.isKeyWindow, let host {
                (host as? MainCapableWindow)?.makeKey()
            }
        }
        if animated { morph(panel, opening: false) } else { finishClose() }
    }
}

private func sameKind<T>(_ value: AnyObject?, as sample: T?) -> T? {
    value as? T
}
