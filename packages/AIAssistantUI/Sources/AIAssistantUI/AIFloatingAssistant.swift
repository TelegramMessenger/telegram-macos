import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import LocalAgent
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUtils
import ChatModeTypes
import InputDataUI
import LoomCore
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

func withoutActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

func peerAvatarImageSignal(account: Account, peer: Peer, side: CGFloat, font: NSFont, synchronousLoad: Bool) -> Signal<(CGImage?, Bool), NoError> {
    peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil), displayDimensions: NSMakeSize(side * System.backingScale, side * System.backingScale), font: font, genCap: true, synchronousLoad: synchronousLoad)
}

func peerAvatarImageSignal(account: Account, peerId: Int64, side: CGFloat, font: NSFont, synchronousLoad: Bool) -> Signal<(CGImage?, Bool), NoError> {
    account.postbox.transaction { $0.getPeer(PeerId(peerId)) } |> mapToSignal { peer in
        guard let peer else { return .single((nil, false)) }
        return peerAvatarImageSignal(account: account, peer: peer, side: side, font: font, synchronousLoad: synchronousLoad)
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

    var window: NSWindow? {
        switch self {
        case let .message(target): return target.view.window
        case let .peer(target): return target.view.window
        case let .window(target): return target.view.window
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
        case peer(Peer)
        case message(Message, chat: Peer)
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
    public static var makeChat: ((any AccountContextProtocol, AIAssistantChatContents) -> LoomScreenHost?)?
    public static var currentChat: ((any AccountContextProtocol) -> (peer: Peer, title: String, place: String)?)?
    public static var messageTarget: ((any AccountContextProtocol, NSPoint) -> AIFloatingMessageTarget?)?
    public static var peerDropTarget: ((NSWindow, NSPoint) -> AIFloatingPeerDropMatch?)?
    public static var navigationChanges: ((any AccountContextProtocol) -> Signal<Void, NoError>)?
    public static var selectedMessages: ((any AccountContextProtocol) -> (peer: Peer, ids: [MessageId], clear: () -> Void)?)?
    public static var windowTargets: [(any AccountContextProtocol, NSWindow, NSPoint) -> AIFloatingWindowTarget?] = []
    public static var contextTargetAdapter: ((any AccountContextProtocol, AssistantDropTarget) -> AIFloatingWindowTarget?)?
    private static let hoverSlack: CGFloat = 16

    private static let shownKey = "ai_floating_assistant_shown"
    private static let positionKey = "ai_floating_assistant_position"
    private static let screenKey = "ai_floating_assistant_screen"
    private static let margin: CGFloat = 16

    public static var isShown: Bool {
        get { UserDefaults.standard.object(forKey: shownKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: shownKey)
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

    public static func messageShortcuts(context: any AccountContextProtocol, peer: Peer, quote: AIAssistantRecord.Quote) -> [ChatCustomActionChip] {
        let shortcuts = AIAssistantChats.shared(context: context).shortcuts
        let scope = AIShortcutStore.scope(peer: peer.id.toInt64(), conversation: 0)
        let chips = shortcuts.store.chips(in: scope, hasChat: true).filter { $0.kind == .pinned }.prefix(AIAssistantShortcuts.messageChipLimit).map { chip in
            shortcuts.messageChip(chip, scope: scope, run: { shortcut in
                runShortcut(shortcut, context: context, peer: peer, quote: quote)
            })
        }
        return chips + [shortcuts.addChip(contents: nil)]
    }

    private static func runShortcut(_ shortcut: AIShortcut, context: any AccountContextProtocol, peer: Peer, quote: AIAssistantRecord.Quote) {
        let chats = AIAssistantChats.shared(context: context)
        let contents: AIAssistantChatContents
        if floats, !isLocked, let assistant = instances.allObjects.first(where: { $0.context.account.peerId == context.account.peerId && $0.overlay != nil }) {
            contents = assistant.openChat(with: peer)
        } else {
            contents = chats.contents(chats.store.chatConversation(peer: peer.id.toInt64(), title: peer.displayTitle).id)
            contents.companion = peer
            AIAssistantChats.open?(context, contents, true)
        }
        chats.shortcuts.run(shortcut, contents: contents, focus: quote)
    }

    static func liveChanged() {
        instances.allObjects.forEach { $0.refreshState() }
    }

    private let context: any AccountContextProtocol
    private weak var window: Window?
    private var overlay: Window?
    private var passThroughTimer: Foundation.Timer?
    private var viewSubscriptions: [Disposable] = []
    private var refreshSubscriptions: [Disposable] = []
    private let bubble = AIFloatingBubbleView()
    private var physics = AIFloatingPhysics(position: .zero)
    private var timer: Foundation.Timer? {
        didSet { viewportStateChanged() }
    }
    private var selectionTimer: Foundation.Timer?
    private var lastTick: CFTimeInterval = 0
    private var lastDrag: CFTimeInterval = 0
    private var pressPoint: NSPoint? {
        didSet { viewportStateChanged() }
    }
    private var grabOffset = CGVector.zero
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
    private var headerPress: (point: NSPoint, frame: NSRect, right: Bool, top: Bool)? {
        didSet { viewportStateChanged() }
    }
    private var draggingPanel = false {
        didSet { viewportStateChanged() }
    }
    private var resizePress: (point: NSPoint, frame: NSRect, edges: AIFloatingResizeEdges, right: Bool, top: Bool)? {
        didSet { viewportStateChanged() }
    }
    private var releasedSince: CFTimeInterval?
    private static let headerHeight: CGFloat = 56
    private var chat: LoomScreenHost?
    private var plan: AIFloatingMorphPlan? {
        didSet { viewportStateChanged() }
    }
    private var planStart: CFTimeInterval = 0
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
    private var avatarCache: [Int64: CGImage] = [:]
    private var duckBubble: AIDuckChatBubbleView?
    private var duckBubbleTimer: Foundation.Timer?
    private var duckBubbleTick: CFTimeInterval = 0
    private var duckBubblePacer = AIDuckBubblePacer()
    private var activationObservers: [NSObjectProtocol] = []
    private var duckBubbleKey: [Int64]?
    private var duckFlights = AIDuckFlightState() {
        didSet { viewportStateChanged() }
    }
    private var overlaySpace: NSRect = .zero
    private var viewportRect: NSRect?
    private var compactSince: CFTimeInterval?
    private var lastGazePoint: NSPoint?
    private var duckFlightLive = false
    private var duckHeader: HeaderAvatars?
    private let duckBubbleDisposable = MetaDisposable()
    private var shortcutMonitor: PlatformObservation?
    private var swallowMonitor: PlatformObservation?
    private var moveMonitor: PlatformObservation?
    private var globalMoveMonitor: PlatformObservation?
    private var forwardingPress = false
    private var scrollPassUntil: CFTimeInterval?
    private var scrollMonitor: PlatformObservation?
    private var globalScrollMonitor: PlatformObservation?
    private static let shortcutKeyCode: UInt16 = 38
    private let contextDropController = AIFloatingContextDropController()

    public init(context: any AccountContextProtocol, window: Window) {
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
            guard let self, let host = self.host, let window = host.window, self.bubble.isAttached else {
                return
            }
            let point = host.convert(NSMakePoint(self.bubble.frame.midX, self.bubble.frame.midY), to: nil)
            if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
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
            let frame = overlay.convertToScreen(host.convert(self.bubble.frame, to: nil))
            let mouse = Platform.current.input.mouseLocation
            let vector = CGVector(dx: mouse.x - frame.midX, dy: mouse.y - frame.midY)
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
            self?.overlay?.appearance = theme.appearance
            self?.bubble.apply(theme: theme)
        })
        updateVisibility()
        shortcutMonitor = Platform.current.input.monitorLocal(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window || (event.window != nil && event.window === self.overlay), event.keyCode == AIFloatingAssistant.shortcutKeyCode, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, self.window.map({ !LoomModals.has(in: $0) }) ?? true else {
                return event
            }
            self.toggle()
            return nil
        }
        let unreadObservation = (AIAssistantChats.shared(context: context).changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshState()
        })
        let peerObservation = (context.globalPeerHandler.get() |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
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
        activationObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] notification in
            self?.occlusionChanged(notification.object as? NSWindow)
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
        duckBubble?.removeFromSuperview()
        activationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        removeMonitor()
        Self.removeEventMonitor(&shortcutMonitor)
        Self.removeEventMonitor(&swallowMonitor)
        bubble.content?.removeFromSuperview()
        panel?.content.removeFromSuperview()
        closingPanel?.content.removeFromSuperview()
        parkedPanel?.content.removeFromSuperview()
        (overlay as? AIFloatingOverlayWindow)?.closeRequest = nil
        overlay?.orderOut(nil)
        overlay?.close()
    }

    private var host: NSView? { overlay?.contentView }
    private var fullSpace: NSRect { NSRect(origin: .zero, size: overlaySpace.size) }

    private var viewportAnimating: Bool {
        timer != nil || pressPoint != nil || hoverTimer != nil || hover != nil || closingPanel != nil || headerPress != nil || draggingPanel || resizePress != nil || plan != nil || duckFlights.flying
    }

    private func viewportStateChanged() {
        updateDuckBubblePace()
        guard viewportAnimating else { return }
        compactSince = nil
        applyViewport(fullSpace)
    }

    private func updateViewport(now: CFTimeInterval) {
        guard overlay != nil, host != nil, !overlaySpace.isEmpty else { return }
        guard !viewportAnimating else {
            compactSince = nil
            applyViewport(fullSpace)
            return
        }
        updateFacing(settled: true)
        guard let since = compactSince else {
            compactSince = now
            return
        }
        guard now - since >= AIFloatingViewport.settle else { return }
        let state = AIFloatingViewport.State(space: fullSpace, bubbleCenter: NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), soap: duckBubble != nil, panel: panel?.frame, animating: false)
        applyViewport(AIFloatingViewport.rect(state))
    }

    private func applyViewport(_ rect: NSRect) {
        guard let overlay, let host, !overlaySpace.isEmpty, !rect.isEmpty, viewportRect != rect else { return }
        viewportRect = rect
        withoutActions {
            overlay.setFrame(AIFloatingViewport.screenFrame(rect, space: overlaySpace, flipped: host.isFlipped), display: false)
            host.setBoundsOrigin(rect.origin)
        }
    }

    private func accessibilityPasses(at screenPoint: NSPoint) -> Bool {
        guard let host, let local = fromScreen(screenPoint) else { return true }
        if bubble.frame.contains(local) { return false }
        if let panel = panel ?? closingPanel, panel.frame.contains(local) { return false }
        if let duckBubble, duckBubble.renderer.contains(duckBubble.convert(local, from: host)) { return false }
        return true
    }

    private func setOverlaySpace(_ frame: NSRect, display: Bool) {
        overlaySpace = frame
        compactSince = nil
        viewportRect = NSRect(origin: .zero, size: frame.size)
        withoutActions {
            overlay?.setFrame(frame, display: display)
            host?.setBoundsOrigin(.zero)
        }
    }

    private func restoredScreen() -> PlatformScreen? {
        let screens = Platform.current.screens
        let stored = UserDefaults.standard.object(forKey: AIFloatingAssistant.screenKey) as? NSNumber
        return screens.screen(displayID: stored?.uint32Value) ?? window.flatMap { screens.screen(for: $0.frame) } ?? screens.main ?? screens.primary
    }

    static func overlayFrame(_ screen: PlatformScreen) -> NSRect {
        let frame = screen.frame
        return NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: screen.visibleFrame.maxY - frame.minY)
    }

    private func makeOverlay(on screen: PlatformScreen) -> Window {
        let rect = AIFloatingAssistant.overlayFrame(screen)
        let overlay = AIFloatingOverlayWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        overlay.closeRequest = { [weak self] in self?.close(animated: true, reason: "window close request") }
        overlay.passesAccessibility = { [weak self] point in self?.accessibilityPasses(at: point) ?? true }
        overlay.scrollRoute = { [weak self] event in self?.routeScroll(event) ?? false }
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay.isReleasedWhenClosed = false
        overlay.hidesOnDeactivate = false
        overlay.canHide = false
        overlay.isMovable = false
        overlay.isExcludedFromWindowsMenu = true
        overlay.title = AIAssistantChatContents.title
        overlay._canBecomeKey = false
        overlay._canBecomeMain = false
        overlay.ignoresMouseEvents = true
        overlay.appearance = theme.appearance
        overlay.contentView?.wantsLayer = true
        overlay.setFrame(rect, display: false)
        overlaySpace = rect
        viewportRect = NSRect(origin: .zero, size: rect.size)
        compactSince = nil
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
            host.addSubview(content)
            bubble.attached()
            physics = AIFloatingPhysics(position: restoredPosition(in: fullSpace))
            apply()
            overlay.orderFrontRegardless()
            startPassThrough()
            updateSelectionTimer()
        } else {
            close(animated: false, reason: "assistant hidden")
            duckBubbleKey = nil
            hideDuckBubble()
            bubble.setDuckPaused(true)
            bubble.content?.removeFromSuperview()
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            updateSelectionTimer()
            overlay?.orderOut(nil)
            AIDuckDictationReporter.shared.update(self, nil)
        }
    }

    private func occlusionChanged(_ changed: NSWindow?) {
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
        let windowVisible = window.map { $0.occlusionState.contains(.visible) } ?? true
        guard bubble.isAttached, Platform.current.application.isActive, !Platform.current.application.isHidden, windowVisible else {
            selectionTimer?.invalidate()
            selectionTimer = nil
            return
        }
        guard selectionTimer == nil else { return }
        let timer = Foundation.Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.refreshSelection() }
        RunLoop.main.add(timer, forMode: .common)
        selectionTimer = timer
        refreshSelection()
    }

    private func startPassThrough() {
        if #available(macOS 12.0, *), let screen = overlay?.screen {
            bubble.setDuckDisplayRate(Double(max(60, screen.maximumFramesPerSecond)))
        }
        guard passThroughTimer == nil else { return }
        let timer = Foundation.Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.updatePassThrough() }
        RunLoop.main.add(timer, forMode: .common)
        passThroughTimer = timer
        updatePassThrough()
    }

    private func updatePassThrough() {
        guard let overlay, let host else { return }
        updateViewport(now: CACurrentMediaTime())
        reportDuckForDictation()
        if pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil {
            let now = CACurrentMediaTime()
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
        let hit = host.hitTest(point)
        var ignores = hit == nil || hit === host
        if ignores, let panel {
            let local = host.convert(point, from: nil)
            if panelShield(panel).contains(where: { $0.contains(local) }) { ignores = false }
        }
        if AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: CACurrentMediaTime()) {
            ignores = true
        } else if scrollPassUntil != nil {
            endScrollPass()
        }
        if overlay.ignoresMouseEvents != ignores { overlay.ignoresMouseEvents = ignores }
        armForClick(hovering: !ignores)
        bubble.setDuckPaused(!duckVisible || (panel != nil && plan == nil))
        updateDuckBubblePace()
        let local = host.convert(point, from: nil)
        let center = NSPoint(x: bubble.frame.midX, y: bubble.frame.midY)
        let vector = CGVector(dx: local.x - center.x, dy: local.y - center.y)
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
                physics.release(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingAssistant.margin)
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
        return overlay.convertPoint(toScreen: host.convert(point, to: nil))
    }

    private func fromScreen(_ point: NSPoint) -> NSPoint? {
        guard let overlay, let host else { return nil }
        return host.convert(overlay.convertPoint(fromScreen: point), from: nil)
    }

    private func moveOverlay(to screen: PlatformScreen) {
        let frame = AIFloatingAssistant.overlayFrame(screen)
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
            UserDefaults.standard.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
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

    private func applyBubbleAvatar(_ image: CGImage?) {
        bubble.setAvatar(image)
        if let peer = shownBubblePeer, duckBubbleKey?.first == peer {
            duckBubble?.renderer.setImage(image, for: peer)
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
        [contents, spare?.contents].compactMap { $0?.conversationId }.forEach { ids.insert($0) }
        let state = chats.conversationState(ids: ids)
        updateHints()
        let live = AIAssistantLiveTranscript.isAnyLive
        bubble.setLive(live && !state.busy)
        bubble.setDuck(usingTools: chats.isUsingTools(ids: ids), online: AIAssistantService.shared.currentConnection.isOnline)
        bubble.setBusy((state.busy || live) && panel == nil)
        updateDuckBubble()
        bubble.setUnread(state.unread)
    }

    private func makeDuckBubbleView() -> AIDuckChatBubbleView {
        let view = AIDuckChatBubbleView(frame: fullSpace)
        view.onPress = { [weak self] event in self?.press(event) }
        view.onDrag = { [weak self] event in self?.drag(event) }
        view.onRelease = { [weak self] event in self?.release(event) }
        view.passesThrough = { [weak self] in self?.panel != nil }
        return view
    }

    @discardableResult
    private func configureDuckBubble(_ view: AIDuckChatBubbleView, host: NSView, key: [Int64], busy: Bool) -> [Int64] {
        for id in key {
            if let image = avatarCache[id] { view.renderer.setImage(image, for: id) }
        }
        let members = duckBubbleMembers(key, renderer: view.renderer)
        view.renderer.configure(members: members, duckCenter: duckBubbleCenter(in: view), duckRadius: AIFloatingBubbleView.duckBodyRadius, bounds: view.bounds, busy: busy)
        view.renderer.setContentsScale(host.window?.backingScaleFactor ?? 2)
        return members
    }

    private func stopDuckBubbleTimer() {
        duckBubbleTimer?.invalidate()
        duckBubbleTimer = nil
    }

    private func updateDuckBubble() {
        guard AIFloatingBubbleView.usesDuck, let host, !duckFlights.flying else { return }
        let chats = AIAssistantChats.shared(context: context)
        let closed = panel == nil && bubble.isAttached
        let peerId = closed ? bubblePeerId(includingPanel: false) : nil
        let agents = peerId.map { chats.chatAgentPeers($0) } ?? []
        let key = peerId.map { [$0] + agents.map { $0.id.toInt64() } }
        let busy = peerId.flatMap { chats.store.conversation(peer: $0) }.map { chats.isBusy($0.id) } ?? false
        duckBubble?.renderer.setBusy(busy)
        updateDuckBubblePace()
        guard key != duckBubbleKey else { return }
        duckBubbleKey = key
        guard let key else {
            hideDuckBubble()
            return
        }
        let view: AIDuckChatBubbleView
        let fresh: Bool
        if let current = duckBubble {
            view = current
            fresh = (current.layer?.opacity ?? 0) == 0
        } else {
            view = makeDuckBubbleView()
            duckBubble = view
            fresh = true
        }
        if view.superview !== host { host.addSubview(view, positioned: .below, relativeTo: bubble.content) }
        if view.frame != fullSpace { view.frame = fullSpace }
        view.layer?.removeAnimation(forKey: "duck.hide")
        configureDuckBubble(view, host: host, key: key, busy: busy)
        if fresh {
            view.appear()
        }
        loadDuckBubbleAvatars(key, agents: agents)
        startDuckBubble()
    }

    private func loadDuckBubbleAvatars(_ key: [Int64], agents: [Peer]) {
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
                if let image { self.avatarCache[peerId] = image }
                self.duckBubble?.renderer.setImage(image, for: peerId)
            }
        }))
    }

    private func duckBubbleCenter(in view: NSView) -> CGPoint {
        host.map { view.convert(NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), from: $0) } ?? .zero
    }

    private func startDuckBubble() {
        let stopped = duckBubbleTimer == nil
        if duckBubblePacer.wake() || stopped {
            scheduleDuckBubble(.full, resume: stopped, immediate: true)
        }
    }

    private func duckBubbleCalm(_ view: AIDuckChatBubbleView) -> Bool {
        guard !viewportAnimating, panel == nil, closingPanel == nil, view.renderer.isCalm, let physics = view.renderer.physics else { return false }
        return view.frame == fullSpace && physics.bounds == view.bounds && physics.duckCenter == duckBubbleCenter(in: view)
    }

    private func updateDuckBubblePace(ticked: Bool = false) {
        guard let view = duckBubble else { return }
        let stopped = duckBubbleTimer == nil
        if let pace = duckBubblePacer.update(calm: duckBubbleCalm(view), active: Platform.current.application.isActive, now: CACurrentMediaTime()) {
            scheduleDuckBubble(pace, resume: stopped, immediate: stopped || (pace == .full && !ticked))
        } else if stopped, duckBubblePacer.pace != .paused {
            scheduleDuckBubble(duckBubblePacer.pace, resume: true, immediate: true)
        }
    }

    private func scheduleDuckBubble(_ pace: AIDuckBubblePace, resume: Bool, immediate: Bool) {
        stopDuckBubbleTimer()
        var fps: Int?
        if #available(macOS 12.0, *), let screen = overlay?.screen { fps = screen.maximumFramesPerSecond }
        guard let interval = AIDuckBubblePace.interval(pace, displayRate: AIDuckBubblePace.displayRate(fps)) else { return }
        if resume { duckBubbleTick = CACurrentMediaTime() - interval }
        let timer = Foundation.Timer(fire: immediate ? Date() : Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] _ in self?.tickDuckBubble() }
        RunLoop.main.add(timer, forMode: .common)
        duckBubbleTimer = timer
    }

    private var duckVisible: Bool {
        overlay.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
    }

    private func tickDuckBubble() {
        let now = CACurrentMediaTime()
        let elapsed = now - duckBubbleTick
        duckBubbleTick = now
        guard let view = duckBubble else { return }
        let visible = duckVisible
        if view.isPaused == visible { view.isPaused = !visible }
        guard visible else { return }
        if duckFlights.flying {
            if duckFlightLive {
                view.renderer.move(duckCenter: duckBubbleCenter(in: view), bounds: view.bounds)
                view.renderer.advancePhysics(elapsed)
            }
            view.renderer.advanceFlights(now)
            return
        }
        if host != nil, view.frame != fullSpace { view.frame = fullSpace }
        view.renderer.move(duckCenter: duckBubbleCenter(in: view), bounds: view.bounds)
        view.advance(elapsed)
        let z: CGFloat = closingPanel != nil ? 2 : (view.front ? 1 : -1)
        if view.layer?.zPosition != z { view.layer?.zPosition = z }
        updateDuckBubblePace(ticked: true)
    }

    private func hideDuckBubble() {
        duckBubbleDisposable.set(nil)
        guard let view = duckBubble, let layer = view.layer, layer.opacity > 0 else {
            stopDuckBubbleTimer()
            duckBubble?.removeFromSuperview()
            duckBubble = nil
            return
        }
        view.disappear()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self, weak view] in
            guard let self, self.duckBubbleKey == nil, let view, self.duckBubble === view else { return }
            self.stopDuckBubbleTimer()
            view.removeFromSuperview()
            self.duckBubble = nil
        }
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
        } else if pinnedConversation == nil, let id = contents?.conversationId, chats.isBusy(id) {
            taskLock = id
            pinnedConversation = id
            refreshHeaderIcon()
        }
    }

    private func restoredPosition(in bounds: NSRect) -> CGPoint {
        let size = AIFloatingBubbleView.size
        let margin = AIFloatingAssistant.margin
        let stored = UserDefaults.standard.array(forKey: AIFloatingAssistant.positionKey) as? [Double]
        let fromRight = stored.map { CGFloat($0[0]) } ?? (margin + size.width / 2 + 8)
        let fromBottom = stored.map { CGFloat($0[1]) } ?? (margin + size.height / 2 + 64)
        let y = bubble.content?.superview?.isFlipped == true ? bounds.maxY - fromBottom : bounds.minY + fromBottom
        return AIFloatingPhysics.clamp(CGPoint(x: bounds.maxX - fromRight, y: y), in: bounds, size: size, margin: margin)
    }

    private func savePosition() {
        guard host != nil else { return }
        let bounds = fullSpace
        let point = physics.target ?? physics.position
        let fromBottom = bubble.content?.superview?.isFlipped == true ? bounds.maxY - point.y : point.y - bounds.minY
        UserDefaults.standard.set([Double(bounds.maxX - point.x), Double(fromBottom)], forKey: AIFloatingAssistant.positionKey)
        if let overlay, let id = Platform.current.screens.screen(for: overlay.frame)?.displayID {
            UserDefaults.standard.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
        }
    }

    private func apply() {
        let size = AIFloatingBubbleView.size
        bubble.frame = NSRect(x: physics.position.x - size.width / 2, y: physics.position.y - size.height / 2, width: size.width, height: size.height)
        bubble.deform(physics.transform(size:))
        bubble.setDeforming(physics.deformation.along > 1.012)
        if let content = bubble.content, let superview = content.superview, superview.subviews.last !== content, panel == nil, closingPanel == nil {
            superview.addSubview(content)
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
        lastTick = CACurrentMediaTime()
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = CACurrentMediaTime()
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

    private func point(_ event: NSEvent) -> NSPoint? {
        host.map { $0.convert(event.locationInWindow, from: nil) }
    }

    private func screenPoint(_ event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? Platform.current.input.mouseLocation
    }

    static func placed(_ event: NSEvent, in window: NSWindow) -> NSEvent {
        guard [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type), let quartz = event.cgEvent?.location, let primary = Platform.current.screens.primary else { return event }
        let screen = AIFloatingClickPolicy.screenPoint(quartz: quartz, primaryHeight: primary.frame.maxY)
        guard let location = AIFloatingClickPolicy.movedLocation(stored: event.locationInWindow, screen: screen, frame: window.frame) else { return event }
        return NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) ?? event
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

    private func showBubbleMenu(_ event: NSEvent) {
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

    private func press(_ event: NSEvent) {
        #if DEBUG
        floatDebug("BUBBLEDBG press active=\(Platform.current.application.isActive) key=\(overlay?.isKeyWindow ?? false) panel=\(panel != nil) closing=\(closingPanel != nil) armed=\(armedApp != nil)")
        #endif
        guard let point = point(event) else { return }
        pressPoint = point
        moved = false
        grabOffset = CGVector(dx: physics.position.x - point.x, dy: physics.position.y - point.y)
        lastDrag = CACurrentMediaTime()
        physics.beginDrag()
        startTicking()
    }

    private func drag(_ event: NSEvent) {
        guard let point = point(event), let start = pressPoint else { return }
        if !moved, hypot(point.x - start.x, point.y - start.y) < 4 { return }
        if !moved, panel != nil { close(animated: true, reason: "duck dragged") }
        moved = true
        let mouse = screenPoint(event)
        if panel == nil, closingPanel == nil, let screen = Platform.current.screens.screen(containing: mouse), AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let current = fromScreen(mouse) ?? point
        let now = CACurrentMediaTime()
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
        let timer = Foundation.Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.updateHover() }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func showHighlight(_ target: HoverTarget) -> AIFloatingMessageHighlight? {
        let outset: CGFloat = 4
        func overlayHighlight(screenRect: NSRect, cornerRadius: CGFloat) -> AIFloatingMessageHighlight? {
            guard let overlay, let host else { return nil }
            return AIFloatingMessageHighlight(rect: overlay.convertFromScreen(screenRect.insetBy(dx: -outset, dy: -outset)), view: host, cornerRadius: cornerRadius + outset, bottom: true, context: context)
        }
        switch target {
        case let .message(value):
            return AIFloatingMessageHighlight(target: value, context: context)
        case let .peer(value):
            return AIFloatingMessageHighlight(target: value, context: context)
        case let .external(value):
            return overlayHighlight(screenRect: value.frame, cornerRadius: value.cornerRadius)
        case let .window(value):
            guard overlay != nil, host != nil, let hovered = value.view.window, hovered !== window else {
                return AIFloatingMessageHighlight(target: value, context: context)
            }
            let screenRect = value.contextTarget != nil && !value.rect.isEmpty ? hovered.convertToScreen(value.rect) : hovered.frame
            return overlayHighlight(screenRect: screenRect, cornerRadius: value.cornerRadius)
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
        let hostView = dropTarget.view ?? dropTarget.window?.contentView ?? host ?? NSView()
        let rect = dropTarget.highlightRectInWindow.isEmpty ? hostView.convert(hostView.bounds, to: nil) : dropTarget.highlightRectInWindow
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

    private func dropTarget(in window: NSWindow, at point: NSPoint) -> HoverTarget? {
        guard let target = AIFloatingAssistant.peerDropTarget?(window, point), let content = window.contentView else {
            return nil
        }
        switch target.item {
        case let .peer(peer):
            return .peer(AIFloatingPeerTarget(peer: peer, rect: target.rect, view: content, cornerRadius: target.cornerRadius))
        case let .message(message, chat):
            return .message(AIFloatingMessageTarget(message: message, chat: chat, rect: target.rect, view: content, overlay: content, cornerRadius: target.cornerRadius, quote: AIFloatingMessageTarget.quote(message, chat: chat)))
        }
    }

    private func windowTarget(in window: NSWindow, at point: NSPoint) -> HoverTarget? {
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

    private func topModalScreenTarget(in window: NSWindow, at point: NSPoint) -> AssistantDropTarget? {
        guard !AIFloatingAssistant.isLocked, let window = window as? Window,
              let provider = LoomModals.controllers(in: window).last as? AssistantContextProviding else {
            return nil
        }
        return provider.assistantContextTarget(atWindowPoint: point)
    }

    private func keepsCurrentHover(_ current: HoverTarget, over target: HoverTarget?, in hovered: NSWindow, at point: NSPoint) -> Bool {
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
        let number = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: overlay.windowNumber)
        let ours = number == window.windowNumber ? window : NSApp.window(withWindowNumber: number)
        if ours == nil {
            advanceHover(externalTarget(number: number), at: screenPoint)
            return
        }
        guard let hovered = ours, hovered.isVisible, !hovered.isMiniaturized else {
            endHover()
            return
        }
        let windowPoint = hovered.convertPoint(fromScreen: screenPoint)
        var target: HoverTarget?
        if hovered !== window {
            target = windowTarget(in: hovered, at: windowPoint)
        } else if LoomModals.has(in: window) {
            target = windowTarget(in: window, at: windowPoint)
        } else {
            target = AIFloatingAssistant.messageTarget?(context, windowPoint).map(HoverTarget.message) ?? dropTarget(in: window, at: windowPoint) ?? windowTarget(in: window, at: windowPoint)
        }
        if allowsSlack, target?.isRow != true, let current = hover?.target, keepsCurrentHover(current, over: target, in: hovered, at: windowPoint) {
            target = current
        }
        advanceHover(target, at: screenPoint)
    }

    private func advanceHover(_ target: HoverTarget?, at point: NSPoint) {
        let now = CACurrentMediaTime()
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
        if phase != .waiting, highlight == nil, let highlight = showHighlight(target) {
            self.highlight = highlight
            bubble.setEagerness(1)
            Platform.current.haptics.perform(.alignment, performanceTime: .now)
        }
        if phase == .armed, bubble.eagerness < 2 {
            highlight?.arm()
            bubble.setEagerness(2)
            physics.jolt(CGVector(dx: 0, dy: 7))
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
        if let targetWindow = target.window, let screen = Platform.current.screens.screen(for: targetWindow.frame), AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let windowTarget = makeFloatingWindowTarget(from: target, attachment: attachment)
        attach(to: windowTarget)
    }

    private func syncPositionToDockedWindow(_ docked: NSWindow) {
        guard let overlay, host != nil else { return }
        if let screen = Platform.current.screens.screen(for: docked.frame), AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let localFrame = overlay.convertFromScreen(docked.frame)
        let center = AIFloatingContextDropController.dockedBubbleCenter(
            for: localFrame,
            in: fullSpace,
            bubbleSize: AIFloatingBubbleView.size,
            margin: AIFloatingAssistant.margin
        )
        physics.target = center
        startTicking()
        if panel != nil {
            layoutPanel()
        }
    }

    @discardableResult
    private func openChat(with peer: Peer) -> AIAssistantChatContents {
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
        } else if let key = target.conversationKey.map({ "ai_floating_conversation_" + $0 }) {
            let stored = UserDefaults.standard.object(forKey: key) as? Int
            let id = stored.map(Int32.init).flatMap { chats.store.conversation($0)?.id } ?? chats.freshChat(project: nil)
            UserDefaults.standard.set(Int(id), forKey: key)
            contents = chats.contents(id)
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

    private func release(_ event: NSEvent) {
        guard let host, pressPoint != nil else { return }
        if moved, let point = fromScreen(screenPoint(event)) {
            dragPoint = CGPoint(x: point.x + grabOffset.dx, y: point.y + grabOffset.dy)
            updateHover(allowsSlack: false)
        }
        physics.release(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingAssistant.margin)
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
        let screens = Platform.current.screens
        let screen = screens.screen(for: overlay.frame) ?? screens.main ?? screens.primary
        if let screen, AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            setOverlaySpace(AIFloatingAssistant.overlayFrame(screen), display: true)
        }
        guard host != nil else { return }
        physics.settle(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingAssistant.margin)
        startTicking()
        layoutPanel()
    }

    private func panelFrame(in bounds: NSRect) -> NSRect {
        let margin = AIFloatingAssistant.margin
        let size = AIFloatingPanelResize.fitted(AIFloatingPanelResize.storedSize, in: bounds, margin: margin)
        let center = physics.target ?? physics.position
        let half = AIFloatingBubbleView.size.width / 2
        var x = center.x > bounds.midX ? center.x + half - size.width : center.x - half
        var y = center.y > bounds.midY ? center.y + half - size.height : center.y - half
        x = min(max(x, bounds.minX + margin), bounds.maxX - margin - size.width)
        y = min(max(y, bounds.minY + margin), bounds.maxY - margin - size.height)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func layoutPanel() {
        guard let panel, plan == nil, host != nil else { return }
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

        private static func walk(_ view: NSView, _ visit: (LoomView) -> Void) {
            if let loom = view as? LoomView { visit(loom) }
            for child in view.subviews where !child.isHidden && child.alphaValue > 0 {
                walk(child, visit)
            }
        }

        func landing(_ index: Int, in target: NSView) -> CGRect? {
            if index < members.count, let companion = headerElement(["companion:\(members[index])", "title|companion:\(members[index])"], leftmost: false, in: target) {
                return companion
            }
            if index > 0, let first = landing(0, in: target) {
                return first.insetBy(dx: first.width * 0.3, dy: first.height * 0.3)
            }
            return primaryFrame(in: target)
        }

        func primaryFrame(in target: NSView) -> CGRect? {
            headerElement(["avatar.image"], leftmost: true, in: target)
        }

        private func headerElement(_ ids: [String], leftmost: Bool, in target: NSView) -> CGRect? {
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
            return best.map { host.convert($0, to: target) }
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

    private func headerCapsule(_ header: HeaderAvatars, count: Int, in view: NSView) -> CGRect? {
        let frames = (0 ..< max(1, count)).compactMap { header.landing($0, in: view) }
        return frames.first.map { first in frames.dropFirst().reduce(first) { $0.union($1) } }
    }

    private func headerCorner(of panel: AIFloatingPanelView, in view: NSView) -> CGRect? {
        let surface = panel.sheets
        guard surface.window != nil, surface.window === view.window, surface.bounds.width > 80, surface.bounds.height > 80 else { return nil }
        let side: CGFloat = 20
        let center = CGPoint(x: surface.bounds.maxX - 48, y: surface.isFlipped ? 32 : surface.bounds.maxY - 32)
        return surface.convert(CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side), to: view)
    }

    private func flyDuckBubble(into panel: AIFloatingPanelView) {
        guard let view = duckBubble, duckBubbleKey != nil, (view.layer?.opacity ?? 0) > 0 else { return }
        if AIFloatingAssistant.reducesMotion {
            duckBubbleKey = nil
            hideDuckBubble()
            return
        }
        let members = view.renderer.members
        let frames = view.renderer.avatarFrames()
        let header = HeaderAvatars(panel: panel, members: members)
        let fallback = header.primaryFrame(in: view) ?? headerCorner(of: panel, in: view) ?? view.convert(duckMorphRect.insetBy(dx: duckMorphRect.width * 0.3, dy: duckMorphRect.height * 0.3), from: host)
        duckBubbleKey = nil
        let token = duckFlights.begin()
        duckFlightLive = false
        view.layer?.zPosition = 2
        let now = CACurrentMediaTime()
        let flightDuration = 0.42
        view.renderer.morphMembrane(opening: true, capsule: { [weak self, weak header, weak view] in
            guard let self, let header, let view else { return nil }
            return self.headerCapsule(header, count: members.count, in: view)
        }, fallback: fallback, duration: flightDuration + Double(max(0, members.count - 1)) * 0.03, now: now)
        startDuckBubble()
        var pending = members.filter { frames[$0] != nil }.count
        let finish: () -> Void = { [weak self, weak view] in
            pending -= 1
            guard pending <= 0 else { return }
            guard let self, let view else { return }
            view.renderer.popMembrane()
            view.disappear(after: 0.12)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self, weak view] in
                guard let self else { return }
                self.duckFlights.end(token)
                self.duckHeader = nil
                view?.renderer.clearFlights()
                if let view, self.duckBubble === view, self.duckBubbleKey == nil {
                    view.removeFromSuperview()
                    self.duckBubble = nil
                    self.stopDuckBubbleTimer()
                }
                self.updateDuckBubble()
            }
        }
        for (index, id) in members.enumerated() {
            guard let from = frames[id] else { continue }
            view.renderer.fly(id, from: from, to: { [weak header, weak view] in
                guard let header, let view else { return nil }
                return header.landing(index, in: view)
            }, fallback: fallback, duration: flightDuration, delay: Double(index) * 0.03, holds: true, now: now, completion: finish)
        }
        if pending == 0 {
            pending = 1
            finish()
        }
        duckHeader = header
    }

    private func emergeDuckBubble(from panel: AIFloatingPanelView) {
        guard AIFloatingBubbleView.usesDuck, let host, !AIFloatingAssistant.reducesMotion else { return }
        if duckFlights.flying {
            duckFlights.cancel()
            duckBubble?.renderer.clearFlights()
            duckHeader = nil
        }
        let chats = AIAssistantChats.shared(context: context)
        guard let peerId = bubblePeerId(includingPanel: false) else { return }
        let agents = chats.chatAgentPeers(peerId)
        let key = [peerId] + agents.map { $0.id.toInt64() }
        let busy = chats.store.conversation(peer: peerId).map { chats.isBusy($0.id) } ?? false
        duckBubble?.removeFromSuperview()
        let view = makeDuckBubbleView()
        duckBubble = view
        host.addSubview(view, positioned: .below, relativeTo: bubble.content)
        view.layoutSubtreeIfNeeded()
        let members = configureDuckBubble(view, host: host, key: key, busy: busy)
        view.renderer.hideCore()
        view.layer?.zPosition = 2
        duckBubbleKey = key
        let token = duckFlights.begin()
        duckFlightLive = true
        let header = HeaderAvatars(panel: panel, members: members)
        let landing = view.renderer.avatarFrames()
        let fallback = view.convert(duckMorphRect, from: host)
        let duration = 0.46
        let capsule = headerCapsule(header, count: members.count, in: view) ?? fallback
        let now = CACurrentMediaTime()
        view.renderer.morphMembrane(opening: false, capsule: { capsule }, fallback: capsule, duration: duration + Double(max(0, members.count - 1)) * AIDuckChatBubbleRenderer.closeStagger, now: now)
        startDuckBubble()
        var pending = members.filter { landing[$0] != nil }.count
        let finish: () -> Void = { [weak self] in
            pending -= 1
            guard pending <= 0 else { return }
            guard let self else { return }
            self.duckFlights.end(token)
            self.duckBubbleTick = CACurrentMediaTime()
            self.startDuckBubble()
            self.updateDuckBubble()
        }
        for (index, id) in members.enumerated() {
            guard let to = landing[id] else { continue }
            let from = header.landing(index, in: view) ?? fallback
            view.renderer.fly(id, from: from, to: { to }, fallback: to, duration: duration, delay: Double(index) * AIDuckChatBubbleRenderer.closeStagger, holds: false, now: now, completion: finish)
        }
        if pending == 0 {
            pending = 1
            finish()
        }
        loadDuckBubbleAvatars(key, agents: agents)
    }

    private func removeMorphAnimations(_ panel: AIFloatingPanelView) {
        for layer in [panel.content.layer, panel.clip, panel.sheets.layer, panel.icon] {
            for key in AIFloatingAssistant.morphKeys { layer?.removeAnimation(forKey: key) }
        }
    }

    private func morph(_ panel: AIFloatingPanelView, opening: Bool) {
        let now = CACurrentMediaTime()
        let duckMode = AIFloatingBubbleView.usesDuck
        let final = AIFloatingMorphState(rect: panel.frame, cornerRadius: AIFloatingPanelView.cornerRadius, openness: 1)
        let collapsedRect = duckMode ? duckMorphRect : bubbleRect
        let collapsed = AIFloatingMorphState(rect: collapsedRect, cornerRadius: collapsedRect.height / 2, openness: 0)
        if duckMode {
            if opening { flyDuckBubble(into: panel) } else { emergeDuckBubble(from: panel) }
        }
        var from = opening ? collapsed : final
        var velocity = Array(repeating: 0.0, count: 6)
        if let plan, now - planStart < plan.duration {
            from = plan.state(at: now - planStart)
            velocity = plan.velocity(at: now - planStart)
        }
        let plan = AIFloatingMorphPlan(from: from, to: opening ? final : collapsed, velocity: velocity, expanding: opening)
        generation += 1
        let generation = self.generation
        self.plan = plan
        planStart = now
        withoutActions {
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
        func play(_ name: String, _ layer: CALayer?, _ key: String = "morph") {
            guard let layer, let track = motion[name] else { return }
            LoomHostedKeyframes.run(track, on: layer, key: key)
        }
        withoutActions {
            play("panel", panel.content.layer)
            play("clip", panel.clip)
            play("host", panel.sheets.layer)
            play("icon", panel.icon)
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
            withoutActions {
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
        withoutActions {
            panel.content.removeFromSuperview()
            removeMorphAnimations(panel)
        }
        chat?.viewDidDisappear(true)
        parkedPanel = panel
        contents?.setParked(true)
        withoutActions {
            bubble.content?.alphaValue = 1
            bubble.content?.layer?.removeAnimation(forKey: "morph.opacity")
            removeDuckMorphAnimations()
        }
        apply()
        updateHints()
    }

    private func presentPanel(_ panel: AIFloatingPanelView, overlay: Window, host: NSView?, chat: LoomScreenHost?, embedding: NSView? = nil) {
        self.panel = panel
        contents?.floatingWindow = overlay
        contents?.screenContext = { LocalAgentActionService.shared.screenContext() }
        chat?.viewWillAppear(true)
        if let embedding { panel.sheets.addSubview(embedding, positioned: .below, relativeTo: nil) }
        if let host {
            host.addSubview(panel.content, positioned: .below, relativeTo: bubble.content)
            if let content = bubble.content {
                host.addSubview(content)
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
            if let incoming = takeChat(for: target, size: parked.frame.size) {
                current.view.removeFromSuperview()
                keepSpare(currentContents, current)
                chat = incoming
                contents = target
                parked.sheets.addSubview(incoming.view, positioned: .below, relativeTo: nil)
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
        guard let make = AIFloatingAssistant.makeChat, let panel = AIFloatingPanelView(frame: final, context: context) else { return }
        let contents = target
        contents.floatingWindow = overlay
        contents.screenContext = { LocalAgentActionService.shared.screenContext() }
        guard let chat = make(context, contents) else {
            contents.screenContext = nil
            contents.floatingWindow = nil
            return
        }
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
        return chats.freshChat(project: nil)
    }

    private func generalContents() -> AIAssistantChatContents {
        let id = generalId
        if id == AIAssistantConversation.mainId {
            chosenConversation = nil
        }
        return AIAssistantChats.shared(context: context).contents(id)
    }

    private func chatContents(_ current: (peer: Peer, title: String, place: String)) -> AIAssistantChatContents {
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

    private func chatMenuData() -> (data: Value, peers: [Int64], pick: (Value) -> Void) {
        let chats = AIAssistantChats.shared(context: context)
        var list = switcherConversations()
        var current: Value = .null
        var peers: [Int64] = []
        if pinnedConversation != nil, let chat = AIFloatingAssistant.currentChat?(context) {
            let peer = chat.peer.id.toInt64()
            let existing = chats.store.conversation(peer: peer)
            if existing == nil || existing?.id != contents?.conversationId {
                list.removeAll { $0.peer == peer }
                peers.append(peer)
                current = .record(["title": .string(chat.title), "avatar": .string(AIChatAvatars.name(peer)), "busy": .bool(existing.map { chats.isBusy($0.id) } ?? false), "unread": .int(existing?.unread ?? 0)])
            }
        }
        let rows: [Value] = list.map { conversation in
            let shown = conversation.id == contents?.conversationId
            if let peer = conversation.peer { peers.append(peer) }
            return .record([
                "id": .int(Int(conversation.id)),
                "title": .string(conversation.title),
                "avatar": conversation.peer.map { .string(AIChatAvatars.name($0)) } ?? .null,
                "busy": .bool(chats.isBusy(conversation.id)),
                "unread": .int(shown ? 0 : conversation.unread),
            ])
        }
        let data: Value = .record(["pinned": pinnedConversation.map { .int(Int($0)) } ?? .null, "current": current, "chats": .list(rows)])
        return (data, peers, { [weak self] id in
            guard let self else { return }
            switch id.asString {
            case "auto":
                self.pin(nil)
            case "new":
                self.pin(AIAssistantChats.shared(context: self.context).freshChat(project: nil))
            case "temporary":
                let chats = AIAssistantChats.shared(context: self.context)
                guard let created = chats.makeTemporaryChat() else {
                    chats.storeFull()
                    return
                }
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
        chat?.updateLocalizationAndTheme(theme: theme)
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
        let store = AIAssistantChats.shared(context: context).store
        return [contents, spare?.contents].compactMap { $0 }.first { (store.conversation($0.conversationId)?.unread ?? 0) > 0 }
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

    private func takeChat(for target: AIAssistantChatContents, size: NSSize) -> LoomScreenHost? {
        if let spare, spare.contents === target {
            self.spare = nil
            return spare.chat
        }
        guard let make = AIFloatingAssistant.makeChat, let chat = make(context, target) else {
            return nil
        }
        target.setParked(true)
        chat.loadViewIfNeeded(NSRect(origin: .zero, size: size))
        chat.view.frame = NSRect(origin: .zero, size: size)
        return chat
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
        guard let incoming = takeChat(for: target, size: panel.sheets.bounds.size) else {
            target.floatingWindow = nil
            return
        }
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
        let clicked = overlay.map { front.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let timeline = makeSwapTimeline()?.view
        let reveal: Value = .record(["x": .double(Double(clicked.x)), "y": .double(Double(clicked.y)), "width": .double(Double(bounds.width)), "height": .double(Double(bounds.height)), "forward": .bool(forward)])
        var duration: Double = 0
        if let timeline, timeline.handle("run", [reveal]) {
            timeline.mirrorKeyframes(of: "ai.swap.front", onto: front, holdsLastFrame: true)
            timeline.mirrorKeyframes(of: "ai.swap.back", onto: back, holdsLastFrame: true)
            duration = timeline.element(id: "ai.swap.front")?.style.keyframes?.duration ?? 0
        }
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
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { finish() }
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
            guard let self, self.panel != nil, self.overlay?.firstResponder !== responder else { return }
            self.overlay?.makeFirstResponder(responder)
        }
    }

    public func hideForCapture() -> () -> Void {
        let views: [NSView] = [bubble.content, panel?.content, closingPanel?.content].compactMap { $0 }
        let previous = views.map(\.alphaValue)
        withoutActions { views.forEach { $0.alphaValue = 0 } }
        CATransaction.flush()
        return { withoutActions { zip(views, previous).forEach { $0.alphaValue = $1 } } }
    }

    public func toggle() {
        guard AIFloatingAssistant.isShown, bubble.isAttached else { return }
        if panel == nil { open() } else { close(animated: true, reason: "toggled") }
    }

    private static let navigationKeys: Set<UInt16> = [115, 116, 119, 121, 123, 124]

    private func modalWindow(for window: Window) -> Window {
        guard panel != nil, let overlay, overlay.isVisible, window === self.window, overlay.isKeyWindow || NSApp.keyWindow === overlay else { return window }
        return overlay
    }

    private var isOpening: Bool { panel != nil && plan != nil }

    private func installMonitor() {
        removeMonitor()
        LoomModalView.windowRedirect = { [weak self] window in
            (window as? Window).flatMap { self?.modalWindow(for: $0) } ?? window
        }
        LoomModalView.parentViewRedirect = { [weak self] window in
            return AIFloatingSheetHost.parent(for: window, overlay: self?.overlay, panel: self?.panel)
        }
        outsideMonitor = Platform.current.input.monitorGlobal(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, self.panel != nil, let overlay = self.overlay else {
                return
            }
            let point = Platform.current.input.mouseLocation
            let modal = !overlay.sheets.isEmpty || LoomModals.has(in: overlay)
            _ = self.apply(self.decide(.otherApp, at: point, hitsPanel: false, modal: modal), source: .otherApp, event: event, point: point)
        }
        moveMonitor = Platform.current.input.monitorLocal(matching: [.mouseMoved]) { [weak self] event in
            self?.shieldPassThrough()
            return event
        }
        globalMoveMonitor = Platform.current.input.monitorGlobal(matching: [.mouseMoved]) { [weak self] _ in
            self?.shieldPassThrough()
        }
        monitor = Platform.current.input.monitorLocal(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, let overlay = self.overlay else {
                return event
            }
            if let window = self.window, event.window === window {
                if self.forwardingPress, event.type == .leftMouseDragged || event.type == .leftMouseUp {
                    self.forward(event, from: window, panel: panel)
                    return nil
                }
                guard event.type == .leftMouseDown else {
                    return event
                }
                let point = window.convertPoint(toScreen: event.locationInWindow)
                let modal = !window.sheets.isEmpty || LoomModals.has(in: window) || NSApp.modalWindow != nil
                return self.apply(self.decide(.mainWindow, at: point, hitsPanel: false, modal: modal), source: .mainWindow, event: event, point: point)
            }
            guard event.window === overlay else {
                return event
            }
            let event = AIFloatingAssistant.placed(event, in: overlay)
            if event.type == .leftMouseDragged || event.type == .leftMouseUp {
                if self.resizePress != nil {
                    return self.handleResize(event, panel: panel)
                }
                return self.handleHeaderDrag(event, panel: panel)
            }
            if event.type == .leftMouseDown {
                if self.beginResize(event, panel: panel) {
                    return nil
                }
                self.beginHeaderPress(event, panel: panel)
            }
            if event.type == .keyDown, event.keyCode == 53 {
                if !overlay.sheets.isEmpty || LoomModals.has(in: overlay) {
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
            if event.type == .keyDown, AIFloatingAssistant.navigationKeys.contains(event.keyCode), overlay.sheets.isEmpty, !LoomModals.has(in: overlay), let responder = overlay.firstResponder, (responder as? NSView)?.isDescendant(of: panel.content) ?? false {
                responder.keyDown(with: event)
                return nil
            }
            if event.type == .leftMouseDown, let host = self.host {
                let local = host.convert(event.locationInWindow, from: nil)
                let inside = overlay.contentView?.superview?.hitTest(event.locationInWindow)?.isDescendant(of: panel.content) ?? false
                let point = overlay.convertPoint(toScreen: event.locationInWindow)
                let modal = !overlay.sheets.isEmpty || LoomModals.has(in: overlay)
                return self.apply(self.decide(.overlay, at: point, hitsPanel: inside || self.isOverlayAbove(panel, at: local), modal: modal), source: .overlay, event: event, point: point)
            }
            return event
        }
    }

    private func reportDuckForDictation() {
        guard let overlay, overlay.isVisible, let screen = overlay.screen, bubble.isAttached, let rect = bubbleScreenRect else {
            AIDuckDictationReporter.shared.update(self, nil)
            return
        }
        let beak = bubble.duckBeak
        let open = panel != nil || closingPanel != nil || plan != nil
        AIDuckDictationReporter.shared.update(self, AIDuckDictationReporter.State(shown: true, open: open, mouth: CGPoint(x: rect.midX + beak.dx, y: rect.midY + beak.dy), screen: screen.frame, tint: AIFloatingBubbleView.usesDuck ? bubble.duckTint : []))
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
        return overlay.convertToScreen(host.convert(bubble.frame, to: nil))
    }

    private func screenRect(of panel: AIFloatingPanelView) -> NSRect? {
        guard let overlay, let host, panel.content.window === overlay else {
            return nil
        }
        return overlay.convertToScreen(host.convert(panel.frame, to: nil))
    }

    private func shieldRects() -> [NSRect] {
        guard let overlay, let host else {
            return []
        }
        var rects = [bubble.frame]
        if isOpening, let panel {
            rects.append(panel.frame.union(bubbleRect))
        }
        return rects.map { overlay.convertToScreen(host.convert($0, to: nil)) }
    }

    private func windowsAbove() -> [NSWindow] {
        guard let overlay else {
            return []
        }
        return NSApp.windows.filter { $0 !== overlay && $0 !== window && $0.isVisible && $0.level.rawValue > overlay.level.rawValue }
    }

    private static func menuRects(in window: NSWindow) -> [NSRect] {
        guard let content = window.contentView else {
            return []
        }
        return content.subviews.compactMap { view in
            guard view.subviews.first?.identifier == LoomMenuPanel.identifier else {
                return nil
            }
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }
    }

    private func popupRects() -> [NSRect] {
        return windowsAbove().flatMap(AIFloatingAssistant.menuRects(in:))
    }

    private func decide(_ source: AIFloatingClickPolicy.Source, at point: NSPoint, hitsPanel: Bool, modal: Bool) -> AIFloatingClickPolicy.Decision {
        let context = AIFloatingClickPolicy.Context(source: source, point: point, panel: panel.flatMap(screenRect(of:)), shields: shieldRects(), popups: popupRects(), hitsPanel: hitsPanel, opening: isOpening, modal: modal)
        return AIFloatingClickPolicy.decide(context)
    }

    private func apply(_ decision: AIFloatingClickPolicy.Decision, source: AIFloatingClickPolicy.Source, event: NSEvent, point: NSPoint) -> NSEvent? {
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
        let hit = overlay.flatMap { overlay in host?.hitTest(overlay.convertPoint(fromScreen: point)) }.map { String(describing: type(of: $0)) } ?? "nil"
        let target = panel ?? closingPanel
        return "point=(\(Int(point.x)),\(Int(point.y))) panel=\(text(target.flatMap(screenRect(of:)))) bubble=\(text(bubbleScreenRect)) ignores=\(overlay?.ignoresMouseEvents ?? true) hit=\(hit) opening=\(isOpening) active=\(Platform.current.application.isActive) key=\(overlay?.isKeyWindow ?? false) popups=\(popupRects().count) above=\(windowsAbove().map { NSStringFromClass(type(of: $0)) })"
    }

    private func shieldPassThrough() {
        guard let overlay, overlay.ignoresMouseEvents, let host, let panel, !AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: CACurrentMediaTime()) else {
            return
        }
        let local = host.convert(overlay.convertPoint(fromScreen: Platform.current.input.mouseLocation), from: nil)
        if panelShield(panel).contains(where: { $0.contains(local) }) {
            overlay.ignoresMouseEvents = false
        }
    }

    private func routeScroll(_ event: NSEvent) -> Bool {
        guard let overlay, let host else {
            return false
        }
        let local = host.convert(event.locationInWindow, from: nil)
        let slack = AIFloatingClickPolicy.slack
        let overPanel = panel.map { $0.frame.insetBy(dx: -slack, dy: -slack).contains(local) } ?? false
        let pressing = pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil
        let point = overlay.convertPoint(toScreen: event.locationInWindow)
        let below = AIFloatingAssistant.window(below: overlay, at: point)
        switch AIFloatingScrollPolicy.route(overPanel: overPanel, pressing: pressing, ownWindowBelow: below != nil) {
        case .keep:
            return false
        case .forward:
            holdScrollPass()
            if let below {
                AIFloatingAssistant.deliverScroll(event, to: below, at: point)
            }
            return true
        case .passThrough:
            holdScrollPass()
            return true
        }
    }

    private func holdScrollPass() {
        scrollPassUntil = CACurrentMediaTime() + AIFloatingScrollPolicy.hold
        overlay?.ignoresMouseEvents = true
        guard scrollMonitor == nil else {
            return
        }
        scrollMonitor = Platform.current.input.monitorLocal(matching: .scrollWheel) { [weak self] event in
            self?.extendScrollPass()
            return event
        }
        globalScrollMonitor = Platform.current.input.monitorGlobal(matching: .scrollWheel) { [weak self] _ in
            self?.extendScrollPass()
        }
    }

    private func extendScrollPass() {
        scrollPassUntil = AIFloatingScrollPolicy.extended(until: scrollPassUntil, now: CACurrentMediaTime())
    }

    private func endScrollPass() {
        scrollPassUntil = nil
        Self.removeEventMonitor(&scrollMonitor)
        Self.removeEventMonitor(&globalScrollMonitor)
    }

    static func window(below overlay: NSWindow, at point: NSPoint) -> NSWindow? {
        var number = overlay.windowNumber
        for _ in 0 ..< 8 {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
            guard number > 0, let window = NSApp.window(withWindowNumber: number) else { return nil }
            if window !== overlay, window.isVisible, !window.ignoresMouseEvents { return window }
        }
        return nil
    }

    static func deliverScroll(_ event: NSEvent, to window: NSWindow, at point: NSPoint) {
        if let copy = event.cgEvent?.copy() {
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
            if let forwarded = NSEvent(cgEvent: copy), forwarded.window === window {
                window.sendEvent(forwarded)
                return
            }
        }
        let local = window.convertPoint(fromScreen: point)
        let target = window.contentView?.superview?.hitTest(local) ?? window.contentView?.hitTest(local)
        target?.scrollWheel(with: event)
    }

    private func panelShield(_ panel: AIFloatingPanelView) -> [NSRect] {
        let slack = AIFloatingClickPolicy.slack
        var rects = [panel.frame.insetBy(dx: -slack, dy: -slack), bubble.frame]
        if isOpening { rects.append(panel.frame.union(bubbleRect)) }
        return rects
    }

    private func redispatch(_ event: NSEvent, at point: NSPoint, follow: Bool) {
        guard let overlay, let panel else { return }
        if !Platform.current.application.isActive { Platform.current.application.activateCooperatively() }
        if !overlay.isKeyWindow { overlay.makeKey() }
        let location = overlay.convertPoint(fromScreen: point)
        let up: NSEvent.EventType = event.type == .rightMouseDown ? .rightMouseUp : event.type == .otherMouseDown ? .otherMouseUp : .leftMouseUp
        let make = { (type: NSEvent.EventType) -> NSEvent? in
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: event.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: max(1, event.clickCount), pressure: 1)
        }
        guard let down = make(event.type) else { return }
        forwardingPress = follow
        let release = follow ? nil : make(up)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel else {
                self?.forwardingPress = false
                return
            }
            if down.type == .leftMouseDown { self.beginHeaderPress(down, panel: panel) }
            overlay.sendEvent(down)
            if let release { overlay.sendEvent(release) }
        }
    }

    private func forward(_ event: NSEvent, from window: NSWindow, panel: AIFloatingPanelView) {
        guard let overlay else {
            forwardingPress = false
            return
        }
        if event.type == .leftMouseUp { forwardingPress = false }
        let location = overlay.convertPoint(fromScreen: window.convertPoint(toScreen: event.locationInWindow))
        guard let copy = NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: overlay.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel, self.handleHeaderDrag(copy, panel: panel) != nil else { return }
            overlay.sendEvent(copy)
        }
    }

    private func swallowRestOfPress() {
        Self.removeEventMonitor(&swallowMonitor)
        swallowMonitor = Platform.current.input.monitorLocal(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === self.window || (event.window != nil && event.window === self.overlay) else { return event }
            if event.type == .leftMouseUp { Self.removeEventMonitor(&self.swallowMonitor) }
            return nil
        }
    }

    private func beginHeaderPress(_ event: NSEvent, panel: AIFloatingPanelView) {
        headerPress = nil
        draggingPanel = false
        guard plan == nil, let host, let point = point(event), panel.frame.contains(point), !isOverlayAbove(panel, at: point) else { return }
        let header = host.isFlipped ? NSRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width, height: AIFloatingAssistant.headerHeight) : NSRect(x: panel.frame.minX, y: panel.frame.maxY - AIFloatingAssistant.headerHeight, width: panel.frame.width, height: AIFloatingAssistant.headerHeight)
        guard header.contains(point) else { return }
        let center = physics.target ?? physics.position
        headerPress = (point, panel.frame, center.x > panel.frame.midX, center.y > panel.frame.midY)
    }

    private func handleHeaderDrag(_ event: NSEvent, panel: AIFloatingPanelView) -> NSEvent? {
        guard let press = headerPress, host != nil, let point = point(event) else { return event }
        let bounds = fullSpace
        if event.type == .leftMouseUp {
            headerPress = nil
            guard draggingPanel else { return event }
            draggingPanel = false
            settlePanel(panel, in: bounds)
            return nil
        }
        if !draggingPanel, hypot(point.x - press.point.x, point.y - press.point.y) < 4 { return event }
        draggingPanel = true
        let margin = AIFloatingAssistant.margin
        var frame = press.frame.offsetBy(dx: point.x - press.point.x, dy: point.y - press.point.y)
        frame.origin.x = min(max(frame.minX, bounds.minX + margin), bounds.maxX - margin - frame.width)
        frame.origin.y = min(max(frame.minY, bounds.minY + margin), bounds.maxY - margin - frame.height)
        placePanel(panel, in: frame, right: press.right, top: press.top)
        return nil
    }

    private func beginResize(_ event: NSEvent, panel: AIFloatingPanelView) -> Bool {
        resizePress = nil
        guard plan == nil, let host, let point = point(event), !isOverlayAbove(panel, at: point) else { return false }
        let edges = AIFloatingPanelResize.edges(at: point, in: panel.frame, flipped: host.isFlipped)
        guard !edges.isEmpty else { return false }
        headerPress = nil
        draggingPanel = false
        let center = physics.target ?? physics.position
        resizePress = (point, panel.frame, edges, center.x > panel.frame.midX, center.y > panel.frame.midY)
        Platform.current.cursor.set(AIFloatingPanelResize.cursor(for: edges))
        return true
    }

    private func handleResize(_ event: NSEvent, panel: AIFloatingPanelView) -> NSEvent? {
        guard let press = resizePress, let host, let point = point(event) else {
            resizePress = nil
            return event
        }
        if event.type == .leftMouseUp {
            finishResize(panel)
            return nil
        }
        let delta = CGVector(dx: point.x - press.point.x, dy: point.y - press.point.y)
        let frame = AIFloatingPanelResize.resized(press.frame, edges: press.edges, by: delta, flipped: host.isFlipped, bounds: fullSpace, margin: AIFloatingAssistant.margin)
        placePanel(panel, in: frame, right: press.right, top: press.top)
        Platform.current.cursor.set(AIFloatingPanelResize.cursor(for: press.edges))
        return nil
    }

    private func placePanel(_ panel: AIFloatingPanelView, in frame: NSRect, right: Bool, top: Bool) {
        panel.frame = frame
        let half = AIFloatingBubbleView.size.width / 2
        let center = CGPoint(x: right ? frame.maxX - half : frame.minX + half, y: top ? frame.maxY - half : frame.minY + half)
        physics = AIFloatingPhysics(position: center)
        apply()
    }

    private func finishResize(_ panel: AIFloatingPanelView?) {
        resizePress = nil
        guard let panel, host != nil else { return }
        AIFloatingPanelResize.storedSize = panel.frame.size
        settlePanel(panel, in: fullSpace)
        panel.sheets.window?.invalidateCursorRects(for: panel.sheets)
    }

    private func settlePanel(_ panel: AIFloatingPanelView, in bounds: @autoclosure () -> NSRect) {
        physics.target = nil
        physics.velocity = .zero
        savePosition()
        let settled = panelFrame(in: bounds())
        guard settled != panel.frame, let layer = panel.content.layer else { return }
        func frame(_ layer: CALayer) -> Value { [.double(Double(layer.position.x)), .double(Double(layer.position.y)), .double(Double(layer.bounds.width)), .double(Double(layer.bounds.height))] }
        let from = frame(layer)
        panel.frame = settled
        if let track = Self.panelMotion("settle", from, frame(layer))["settle"] {
            LoomHostedKeyframes.run(track, on: layer, key: "settle")
        }
    }

    private func isOverlayAbove(_ panel: AIFloatingPanelView, at point: NSPoint) -> Bool {
        guard let host, let index = host.subviews.firstIndex(of: panel.content), let hit = host.hitTest(point) else { return false }
        return host.subviews[(index + 1)...].contains { $0 !== bubble.content && hit.isDescendant(of: $0) }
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
        resizePress = nil
        guard let panel else {
            if !animated { finishClose() }
            return
        }
        if let overlay { panel.sheets.closeSheets(in: overlay) }
        self.panel = nil
        closingPanel = panel
        contents?.screenContext = nil
        contents?.floatingWindow = nil
        chat?.viewWillDisappear(animated)
        if let overlay {
            if overlay.firstResponder.map({ ($0 as? NSView)?.isDescendant(of: panel.content) ?? false }) ?? false {
                overlay.makeFirstResponder(nil)
            }
            overlay._canBecomeKey = false
            overlay._canBecomeMain = false
            let previous = previousApp
            previousApp = nil
            let host = window.flatMap { $0.isVisible && !$0.isMiniaturized ? $0 : nil }
            if overlay.isMainWindow, let host { host.makeMain() }
            if overlay.isKeyWindow, let previous, !previous.isTerminated, !previous.isCurrent {
                overlay.resignKey()
                previous.activate()
            } else if overlay.isKeyWindow, let host {
                host.makeKey()
            }
        }
        if animated { morph(panel, opening: false) } else { finishClose() }
    }
}
