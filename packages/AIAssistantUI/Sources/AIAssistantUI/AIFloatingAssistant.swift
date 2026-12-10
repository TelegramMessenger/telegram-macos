import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import LocalAgent
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUtils
import Localization
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI

#if DEBUG || LOOM_BENCH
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

public struct AIFloatingBusyIndicator {
    public let view: NSView
    public let finish: (_ mark: CGImage?, _ markSize: NSSize, _ completion: @escaping () -> Void) -> Void

    public init(view: NSView, finish: @escaping (_ mark: CGImage?, _ markSize: NSSize, _ completion: @escaping () -> Void) -> Void) {
        self.view = view
        self.finish = finish
    }
}

private enum HoverTarget {
    case message(AIFloatingMessageTarget)
    case peer(AIFloatingPeerTarget)
    case window(AIFloatingWindowTarget)
    case external(AIFloatingExternalWindow)

    var key: AnyHashable {
        switch self {
        case let .message(target):
            return AnyHashable(target.message.id)
        case let .peer(target):
            return AnyHashable(target.peer.id)
        case let .window(target):
            return AnyHashable("window:" + target.key)
        case let .external(target):
            return AnyHashable("external:\(target.number)")
        }
    }

    var rect: NSRect {
        switch self {
        case let .message(target):
            return target.rect
        case let .peer(target):
            return target.rect
        case let .window(target):
            return target.rect
        case let .external(target):
            return target.frame
        }
    }

    var window: NSWindow? {
        switch self {
        case let .message(target):
            return target.view.window
        case let .peer(target):
            return target.view.window
        case let .window(target):
            return target.view.window
        case .external:
            return nil
        }
    }

    var isRow: Bool {
        switch self {
        case .message, .peer:
            return true
        case .window, .external:
            return false
        }
    }

    func makeHighlight() -> AIFloatingMessageHighlight? {
        switch self {
        case let .message(target):
            return AIFloatingMessageHighlight(target: target)
        case let .peer(target):
            return AIFloatingMessageHighlight(target: target)
        case let .window(target):
            return AIFloatingMessageHighlight(target: target)
        case .external:
            return nil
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
    public static var makeChat: ((any AccountContextProtocol, AIAssistantChatContents) -> ViewController?)?
    public static var currentChat: ((any AccountContextProtocol) -> (peer: Peer, title: String, place: String)?)?
    public static var messageTarget: ((any AccountContextProtocol, NSPoint) -> AIFloatingMessageTarget?)?
    public static var peerDropTarget: ((NSWindow, NSPoint) -> AIFloatingPeerDropMatch?)?
    public static var navigationChanges: ((any AccountContextProtocol) -> Signal<Void, NoError>)?
    public static var selectedMessages: ((any AccountContextProtocol) -> (peer: Peer, ids: [MessageId], clear: () -> Void)?)?
    public static var windowTargets: [(any AccountContextProtocol, NSWindow, NSPoint) -> AIFloatingWindowTarget?] = []
    public static var contextTargetAdapter: ((any AccountContextProtocol, AssistantDropTarget) -> AIFloatingWindowTarget?)?
    public static var makeBusyIndicator: ((NSRect, CGImage?, NSColor) -> AIFloatingBusyIndicator?)?
    private static let hoverSlack: CGFloat = 16

    private static let shownKey = "ai_floating_assistant_shown"
    private static let positionKey = "ai_floating_assistant_position"
    private static let screenKey = "ai_floating_assistant_screen"
    private static let margin: CGFloat = 16

    public static var isShown: Bool {
        get {
            return UserDefaults.standard.object(forKey: shownKey) as? Bool ?? true
        }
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
            guard available != isAvailable else {
                return
            }
            isAvailable = available
            instances.allObjects.forEach { $0.updateVisibility() }
            NotificationCenter.default.post(name: visibilityChanged, object: nil)
        })

    private static let duckModel: Disposable = (DictatorInstaller.shared.state
        |> map { state in state.app.map { "\($0.url.path)#\($0.build)" } }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { _ in
            let app = DictatorInstaller.shared.value.app?.url
            guard instances.allObjects.contains(where: { $0.bubble.superview != nil }), !AIDuckRigStore.shared.isSettled(for: app) else {
                return
            }
            AIDuckRigStore.shared.prepare(app: app) {
                instances.allObjects.filter { $0.bubble.superview != nil }.forEach { $0.bubble.applyDuckMode() }
            }
        })

    static var floats: Bool {
        return isShown && isAvailable
    }

    public static var isLocked = false {
        didSet {
            guard oldValue != isLocked else {
                return
            }
            instances.allObjects.forEach { $0.updateVisibility() }
        }
    }

    private static let instances = NSHashTable<AIFloatingAssistant>.weakObjects()

    public static func closeAll() {
        instances.allObjects.forEach { $0.close(animated: true, reason: "close all") }
    }

    @discardableResult
    public static func open(for context: any AccountContextProtocol, with target: AssistantDropTarget, attachment: AIAssistantAttachment? = nil) -> Bool {
        guard !isLocked else { return false }
        guard let assistant = instances.allObjects.first(where: { $0.context.account.peerId == context.account.peerId }) ?? instances.allObjects.first else {
            return false
        }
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
    private var themeDisposable: Disposable?
    private let bubble = AIFloatingBubbleView(frame: NSRect(origin: .zero, size: AIFloatingBubbleView.size))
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
    private var chat: ViewController?
    private var plan: AIFloatingMorphPlan? {
        didSet { viewportStateChanged() }
    }
    private var planStart: CFTimeInterval = 0
    private var generation = 0
    private var contents: AIAssistantChatContents? {
        didSet { scheduleRefresh() }
    }
    private var monitor: Any?
    private var outsideMonitor: Any?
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
    private var previousApp: NSRunningApplication?
    private var armedApp: NSRunningApplication?
    private var spare: (contents: AIAssistantChatContents, chat: ViewController)? {
        didSet { scheduleRefresh() }
    }
    private var finishSwap: (() -> Void)?
    private var resizeObserver: NSObjectProtocol?
    private var unreadDisposable: Disposable?
    private var refreshScheduled = false
    private var connectionDisposable: Disposable?
    private var navigationDisposable: Disposable?
    private var usingToolsDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var avatarCache: [Int64: CGImage] = [:]
    private var bubbleAvatar: CGImage?
    private var lastUnread = -1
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
    private var shortcutMonitor: Any?
    private var swallowMonitor: Any?
    private var moveMonitor: Any?
    private var globalMoveMonitor: Any?
    private var forwardingPress = false
    private var scrollPassUntil: CFTimeInterval?
    private var scrollMonitor: Any?
    private var globalScrollMonitor: Any?
    private static let shortcutKeyCode: UInt16 = 38
    public let contextDropController = AIFloatingContextDropController()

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
            guard let self, let window = self.bubble.window else {
                return
            }
            let point = self.bubble.convert(NSMakePoint(self.bubble.bounds.midX, self.bubble.bounds.midY), to: nil)
            if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                self.showBubbleMenu(event)
            }
        }
        bubble.setDuckCursor { [weak self] in
            guard let self, NSApp.isActive, let overlay = self.overlay, self.panel == nil, self.closingPanel == nil, self.pressPoint == nil else {
                return nil
            }
            let frame = overlay.convertToScreen(self.bubble.convert(self.bubble.bounds, to: nil))
            let mouse = NSEvent.mouseLocation
            let vector = CGVector(dx: mouse.x - frame.midX, dy: mouse.y - frame.midY)
            return hypot(vector.dx, vector.dy) < 900 ? vector : nil
        }
        resizeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        activationObservers = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateDuckBubblePace()
            }
        }
        themeDisposable = (themeSignal |> deliverOnMainQueue).start(next: { [weak self] theme in
            self?.overlay?.appearance = theme.appearance
            self?.bubble.apply(theme: theme)
        })
        updateVisibility()
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window || (event.window != nil && event.window === self.overlay), event.keyCode == AIFloatingAssistant.shortcutKeyCode, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, self.window.map({ !hasModals($0) }) ?? true else {
                return event
            }
            self.toggle()
            return nil
        }
        unreadDisposable = (AIAssistantChats.shared(context: context).changes |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshState()
        })
        peerDisposable = (context.globalPeerHandler.get() |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshState()
            DispatchQueue.main.async {
                self?.refreshState()
            }
        })
        connectionDisposable = (AIAssistantService.shared.connection |> map { $0.isOnline } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshState()
        })
        usingToolsDisposable = (AIAssistantChats.shared(context: context).usingToolsChanges |> deliverOnMainQueue).start(next: { [weak self] in
            self?.refreshState()
        })
        if let navigationChanges = AIFloatingAssistant.navigationChanges?(context) {
            navigationDisposable = (navigationChanges |> deliverOnMainQueue).start(next: { [weak self] in
                self?.refreshState()
            })
        }
        activationObservers.append(NotificationCenter.default.addObserver(forName: AIDuckRigStore.drawingChanged, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRefresh()
        })
        bubble.onAttach = { [weak self] in
            self?.scheduleRefresh()
        }
        activationObservers += [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSApplication.didHideNotification, NSApplication.didUnhideNotification].map { name in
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
        guard !refreshScheduled else {
            return
        }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.refreshScheduled = false
            self.refreshState()
        }
    }

    private func refreshSelection() {
        let count = AIFloatingAssistant.selectedMessages?(context)?.ids.count ?? 0
        if count != bubble.selectedCount {
            bubble.setSelected(count, animated: !bubble.isHidden && bubble.window != nil)
        }
    }

    private func registerFloating() {
        AIAssistantChats.shared(context: context).floating = (isShowing: { [weak self] contents in
            return self?.panel != nil && self?.contents === contents
        }, show: { [weak self] id in
            self?.switchConversation(id)
        }, toggle: { [weak self] in
            self?.toggleContext()
        }, menu: { [weak self] in
            return self?.chatMenuItems() ?? []
        }, isAuto: { [weak self] in
            return self?.pinnedConversation == nil
        })
    }

    deinit {
        AIDuckDictationReporter.shared.update(self, nil)
        unreadDisposable?.dispose()
        peerDisposable?.dispose()
        themeDisposable?.dispose()
        passThroughTimer?.invalidate()
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
        }
        connectionDisposable?.dispose()
        navigationDisposable?.dispose()
        usingToolsDisposable?.dispose()
        selectionTimer?.invalidate()
        timer?.invalidate()
        hoverTimer?.invalidate()
        duckBubbleTimer?.invalidate()
        duckBubbleDisposable.dispose()
        duckBubble?.removeFromSuperview()
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        activationObservers.forEach { NotificationCenter.default.removeObserver($0) }
        removeMonitor()
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
        }
        if let swallowMonitor {
            NSEvent.removeMonitor(swallowMonitor)
        }
        bubble.removeFromSuperview()
        panel?.removeFromSuperview()
        closingPanel?.removeFromSuperview()
        parkedPanel?.removeFromSuperview()
        (overlay as? AIFloatingOverlayWindow)?.closeRequest = nil
        overlay?.orderOut(nil)
        overlay?.close()
    }

    private var host: NSView? {
        return overlay?.contentView
    }

    private var fullSpace: NSRect {
        return NSRect(origin: .zero, size: overlaySpace.size)
    }

    private var viewportAnimating: Bool {
        return timer != nil || pressPoint != nil || hoverTimer != nil || hover != nil || closingPanel != nil || headerPress != nil || draggingPanel || resizePress != nil || plan != nil || duckFlights.flying
    }

    private func viewportStateChanged() {
        updateDuckBubblePace()
        guard viewportAnimating else {
            return
        }
        compactSince = nil
        applyViewport(fullSpace)
    }

    private func updateViewport(now: CFTimeInterval) {
        guard overlay != nil, host != nil, !overlaySpace.isEmpty else {
            return
        }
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
        guard now - since >= AIFloatingViewport.settle else {
            return
        }
        let state = AIFloatingViewport.State(space: fullSpace, bubbleCenter: NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), soap: duckBubble != nil, panel: panel?.frame, animating: false)
        applyViewport(AIFloatingViewport.rect(state))
    }

    private func applyViewport(_ rect: NSRect) {
        guard let overlay, let host, !overlaySpace.isEmpty, !rect.isEmpty, viewportRect != rect else {
            return
        }
        viewportRect = rect
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.setFrame(AIFloatingViewport.screenFrame(rect, space: overlaySpace, flipped: host.isFlipped), display: false)
        host.setBoundsOrigin(rect.origin)
        CATransaction.commit()
    }

    private func accessibilityPasses(at screenPoint: NSPoint) -> Bool {
        guard let host, let local = fromScreen(screenPoint) else {
            return true
        }
        if bubble.frame.contains(local) {
            return false
        }
        if let panel = panel ?? closingPanel, panel.frame.contains(local) {
            return false
        }
        if let duckBubble, duckBubble.renderer.contains(duckBubble.convert(local, from: host)) {
            return false
        }
        return true
    }

    private func setOverlaySpace(_ frame: NSRect, display: Bool) {
        overlaySpace = frame
        compactSince = nil
        viewportRect = NSRect(origin: .zero, size: frame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay?.setFrame(frame, display: display)
        host?.setBoundsOrigin(.zero)
        CATransaction.commit()
    }

    private static func displayId(_ screen: NSScreen) -> UInt32? {
        return (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func restoredScreen() -> NSScreen? {
        let stored = UserDefaults.standard.object(forKey: AIFloatingAssistant.screenKey) as? NSNumber
        return NSScreen.screens.first { stored != nil && AIFloatingAssistant.displayId($0) == stored?.uint32Value } ?? window?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    static func overlayFrame(_ screen: NSScreen) -> NSRect {
        let frame = screen.frame
        let visible = screen.visibleFrame
        return NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: visible.maxY - frame.minY)
    }

    private func makeOverlay(on screen: NSScreen) -> Window {
        let overlay = AIFloatingOverlayWindow(contentRect: AIFloatingAssistant.overlayFrame(screen), styleMask: [.borderless], backing: .buffered, defer: false)
        overlay.closeRequest = { [weak self] in
            self?.close(animated: true, reason: "window close request")
        }
        overlay.passesAccessibility = { [weak self] point in
            return self?.accessibilityPasses(at: point) ?? true
        }
        overlay.scrollRoute = { [weak self] event in
            return self?.routeScroll(event) ?? false
        }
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
        overlay.setFrame(AIFloatingAssistant.overlayFrame(screen), display: false)
        overlaySpace = AIFloatingAssistant.overlayFrame(screen)
        viewportRect = NSRect(origin: .zero, size: overlaySpace.size)
        compactSince = nil
        return overlay
    }

    public func updateVisibility() {
        if AIFloatingAssistant.floats, !AIFloatingAssistant.isLocked {
            guard bubble.superview == nil, let screen = restoredScreen() else {
                return
            }
            let app = DictatorInstaller.shared.value.app?.url
            guard AIDuckRigStore.shared.isSettled(for: app) else {
                AIDuckRigStore.shared.prepare(app: app) { [weak self] in
                    self?.updateVisibility()
                }
                return
            }
            bubble.applyDuckMode()
            let overlay = self.overlay ?? makeOverlay(on: screen)
            self.overlay = overlay
            guard let host else {
                return
            }
            host.addSubview(bubble)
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
            bubble.removeFromSuperview()
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            updateSelectionTimer()
            overlay?.orderOut(nil)
            AIDuckDictationReporter.shared.update(self, nil)
        }
    }

    private func occlusionChanged(_ changed: NSWindow?) {
        guard let changed else {
            return
        }
        if changed === overlay {
            updatePassThroughTimer()
        } else if changed === window {
            updateSelectionTimer()
        }
    }

    private func updatePassThroughTimer() {
        guard bubble.superview != nil, duckVisible else {
            passThroughTimer?.invalidate()
            passThroughTimer = nil
            return
        }
        startPassThrough()
    }

    private func updateSelectionTimer() {
        let windowVisible = window.map { $0.occlusionState.contains(.visible) } ?? true
        guard bubble.superview != nil, NSApp.isActive, !NSApp.isHidden, windowVisible else {
            selectionTimer?.invalidate()
            selectionTimer = nil
            return
        }
        guard selectionTimer == nil else {
            return
        }
        let timer = Foundation.Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.refreshSelection()
        }
        RunLoop.main.add(timer, forMode: .common)
        selectionTimer = timer
        refreshSelection()
    }

    private func startPassThrough() {
        if #available(macOS 12.0, *), let screen = overlay?.screen {
            bubble.setDuckDisplayRate(Double(max(60, screen.maximumFramesPerSecond)))
        }
        guard passThroughTimer == nil else {
            return
        }
        let timer = Foundation.Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.updatePassThrough()
        }
        RunLoop.main.add(timer, forMode: .common)
        passThroughTimer = timer
        updatePassThrough()
    }

    private func updatePassThrough() {
        guard let overlay, let host else {
            return
        }
        updateViewport(now: CACurrentMediaTime())
        reportDuckForDictation()
        if pressPoint != nil || headerPress != nil || draggingPanel || resizePress != nil {
            let now = CACurrentMediaTime()
            if NSEvent.pressedMouseButtons & 1 != 0 {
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
        if forwardingPress, NSEvent.pressedMouseButtons & 1 == 0 {
            forwardingPress = false
        }
        let point = overlay.convertPoint(fromScreen: NSEvent.mouseLocation)
        let hit = host.hitTest(point)
        var ignores = hit == nil || hit === host
        if ignores, let panel {
            let local = host.convert(point, from: nil)
            if panelShield(panel).contains(where: { $0.contains(local) }) {
                ignores = false
            }
        }
        if AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: CACurrentMediaTime()) {
            ignores = true
        } else if scrollPassUntil != nil {
            endScrollPass()
        }
        if overlay.ignoresMouseEvents != ignores {
            overlay.ignoresMouseEvents = ignores
        }
        armForClick(hovering: !ignores)
        bubble.setDuckPaused(!duckVisible || (panel != nil && plan == nil))
        updateDuckBubblePace()
        let local = host.convert(point, from: nil)
        let center = NSPoint(x: bubble.frame.midX, y: bubble.frame.midY)
        let vector = CGVector(dx: local.x - center.x, dy: local.y - center.y)
        let near = NSApp.isActive && panel == nil && closingPanel == nil && hypot(vector.dx, vector.dy) < 900
        bubble.duckLook(toward: near ? vector : nil, moved: lastGazePoint.map { hypot($0.x - local.x, $0.y - local.y) > 0.5 } ?? true)
        lastGazePoint = local
    }

    private func endStuckPress() {
        #if DEBUG || LOOM_BENCH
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
        if resizePress != nil {
            finishResize(panel)
        }
        pressPoint = nil
        headerPress = nil
        draggingPanel = false
    }

    private func toScreen(_ point: NSPoint) -> NSPoint? {
        guard let overlay, let host else {
            return nil
        }
        return overlay.convertPoint(toScreen: host.convert(point, to: nil))
    }

    private func fromScreen(_ point: NSPoint) -> NSPoint? {
        guard let overlay, let host else {
            return nil
        }
        return host.convert(overlay.convertPoint(fromScreen: point), from: nil)
    }

    private func moveOverlay(to screen: NSScreen) {
        guard overlay != nil, overlaySpace != AIFloatingAssistant.overlayFrame(screen) else {
            return
        }
        let position = toScreen(physics.position)
        let target = physics.target.flatMap { toScreen($0) }
        let press = pressPoint.flatMap { toScreen($0) }
        let drag = dragPoint.flatMap { toScreen($0) }
        setOverlaySpace(AIFloatingAssistant.overlayFrame(screen), display: true)
        if let position = position.flatMap({ fromScreen($0) }) {
            physics.position = position
        }
        physics.target = target.flatMap { fromScreen($0) }
        pressPoint = press.flatMap { fromScreen($0) }
        dragPoint = drag.flatMap { fromScreen($0) }
        if let id = AIFloatingAssistant.displayId(screen) {
            UserDefaults.standard.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
        }
        apply()
    }

    public func setUnread(_ count: Int) {
        bubble.setUnread(count)
    }

    private func bubblePeerId() -> Int64? {
        let chats = AIAssistantChats.shared(context: context)
        if let pinned = pinnedConversation {
            return chats.store.conversation(pinned)?.peer
        }
        if let contents, panel != nil, !isChatContext(contents) {
            return chats.store.conversation(contents.conversationId)?.peer
        }
        guard !prefersGeneral else {
            return nil
        }
        return AIFloatingAssistant.currentChat?(context)?.peer.id.toInt64()
    }

    private func updateBubbleAvatar() {
        let peerId = bubblePeerId()
        guard peerId != shownBubblePeer else {
            return
        }
        shownBubblePeer = peerId
        guard let peerId else {
            bubbleAvatarDisposable.set(nil)
            applyBubbleAvatar(nil)
            return
        }
        if let cached = avatarCache[peerId] {
            applyBubbleAvatar(cached)
        }
        let account = context.account
        let side = AIFloatingBubbleView.avatarSize
        let signal = account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(PeerId(peerId))
        } |> mapToSignal { peer -> Signal<(CGImage?, Bool), NoError> in
            guard let peer else {
                return .single((nil, false))
            }
            return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(side * System.backingScale, side * System.backingScale), font: .avatar(15), genCap: true, synchronousLoad: true)
        } |> deliverOnMainQueue
        bubbleAvatarDisposable.set(signal.start(next: { [weak self] image, _ in
            guard let self, self.shownBubblePeer == peerId else {
                return
            }
            if let image {
                self.avatarCache[peerId] = image
            }
            self.applyBubbleAvatar(image)
        }))
    }

    private func applyBubbleAvatar(_ image: CGImage?) {
        bubbleAvatar = image
        bubble.setAvatar(image)
        if let peer = shownBubblePeer, duckBubbleKey?.first == peer {
            duckBubble?.renderer.setImage(image, for: peer)
        }
        for item in [panel, parkedPanel, closingPanel].compactMap({ $0 }) {
            item.setAvatar(image)
        }
    }

    private func refreshState() {
        guard bubble.superview != nil else {
            return
        }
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
        updateAvatarBadges()
        let live = AIAssistantLiveTranscript.isAnyLive
        bubble.setLive(live && !state.busy)
        bubble.setDuck(usingTools: chats.isUsingTools(ids: ids), online: AIAssistantService.shared.currentConnection.isOnline)
        bubble.setBusy((state.busy || live) && panel == nil)
        updateDuckBubble()
        if state.unread != lastUnread {
            lastUnread = state.unread
            bubble.setUnread(state.unread)
        }
    }

    private func bubblePeerIdWhenClosed() -> Int64? {
        let chats = AIAssistantChats.shared(context: context)
        if let pinned = pinnedConversation {
            return chats.store.conversation(pinned)?.peer
        }
        guard !prefersGeneral else {
            return nil
        }
        return AIFloatingAssistant.currentChat?(context)?.peer.id.toInt64()
    }

    private func updateDuckBubble() {
        guard AIFloatingBubbleView.usesDuck, let host, !duckFlights.flying else {
            return
        }
        let chats = AIAssistantChats.shared(context: context)
        let closed = panel == nil && bubble.superview != nil
        let peerId = closed ? (closingPanel == nil ? bubblePeerId() : bubblePeerIdWhenClosed()) : nil
        let agents = peerId.map { chats.chatAgentPeers($0) } ?? []
        let key = peerId.map { [$0] + agents.map { $0.id.toInt64() } }
        let busy = peerId.flatMap { chats.store.conversation(peer: $0) }.map { chats.isBusy($0.id) } ?? false
        duckBubble?.renderer.setBusy(busy)
        updateDuckBubblePace()
        guard key != duckBubbleKey else {
            return
        }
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
            view = AIDuckChatBubbleView(frame: fullSpace)
            view.onPress = { [weak self] event in self?.press(event) }
            view.onDrag = { [weak self] event in self?.drag(event) }
            view.onRelease = { [weak self] event in self?.release(event) }
            view.passesThrough = { [weak self] in self?.panel != nil }
            duckBubble = view
            fresh = true
        }
        if view.superview !== host {
            host.addSubview(view, positioned: .below, relativeTo: bubble)
        }
        if view.frame != fullSpace {
            view.frame = fullSpace
        }
        view.layer?.removeAnimation(forKey: "duck.hide")
        for id in key {
            if let image = avatarCache[id] {
                view.renderer.setImage(image, for: id)
            }
        }
        view.renderer.configure(members: duckBubbleMembers(key, renderer: view.renderer), duckCenter: duckBubbleCenter(in: view), duckRadius: AIFloatingBubbleView.duckBodyRadius, bounds: view.bounds, busy: busy)
        view.renderer.setContentsScale(host.window?.backingScaleFactor ?? 2)
        if fresh {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = view.layer?.presentation()?.opacity ?? 0
            fade.toValue = 1
            fade.duration = 0.25
            view.layer?.opacity = 1
            view.layer?.add(fade, forKey: "duck.show")
        }
        loadDuckBubbleAvatars(key, agents: agents)
        startDuckBubble()
    }

    private func loadDuckBubbleAvatars(_ key: [Int64], agents: [Peer]) {
        let account = context.account
        let side = AIFloatingBubbleView.avatarSize
        let signals = agents.filter { avatarCache[$0.id.toInt64()] == nil }.map { peer in
            return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(side * System.backingScale, side * System.backingScale), font: .avatar(15), genCap: true, synchronousLoad: true) |> map { image, _ in (peer.id.toInt64(), image) }
        }
        guard !signals.isEmpty else {
            duckBubbleDisposable.set(nil)
            return
        }
        duckBubbleDisposable.set((combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak self] values in
            guard let self, self.duckBubbleKey == key else {
                return
            }
            for (peerId, image) in values {
                if let image {
                    self.avatarCache[peerId] = image
                }
                self.duckBubble?.renderer.setImage(image, for: peerId)
            }
        }))
    }

    private func duckBubbleCenter(in view: NSView) -> CGPoint {
        guard let host else {
            return .zero
        }
        return view.convert(NSPoint(x: bubble.frame.midX, y: bubble.frame.midY), from: host)
    }

    private func startDuckBubble() {
        let stopped = duckBubbleTimer == nil
        if duckBubblePacer.wake() || stopped {
            scheduleDuckBubble(.full, resume: stopped, immediate: true)
        }
    }

    private func duckBubbleCalm(_ view: AIDuckChatBubbleView) -> Bool {
        guard !viewportAnimating, panel == nil, closingPanel == nil, view.renderer.isCalm, let physics = view.renderer.physics else {
            return false
        }
        return view.frame == fullSpace && physics.bounds == view.bounds && physics.duckCenter == duckBubbleCenter(in: view)
    }

    private func updateDuckBubblePace(ticked: Bool = false) {
        guard let view = duckBubble else {
            return
        }
        let stopped = duckBubbleTimer == nil
        if let pace = duckBubblePacer.update(calm: duckBubbleCalm(view), active: NSApp.isActive, now: CACurrentMediaTime()) {
            scheduleDuckBubble(pace, resume: stopped, immediate: stopped || (pace == .full && !ticked))
        } else if stopped, duckBubblePacer.pace != .paused {
            scheduleDuckBubble(duckBubblePacer.pace, resume: true, immediate: true)
        }
    }

    private func scheduleDuckBubble(_ pace: AIDuckBubblePace, resume: Bool, immediate: Bool) {
        duckBubbleTimer?.invalidate()
        duckBubbleTimer = nil
        var fps: Int?
        if #available(macOS 12.0, *), let screen = overlay?.screen {
            fps = screen.maximumFramesPerSecond
        }
        guard let interval = AIDuckBubblePace.interval(pace, displayRate: AIDuckBubblePace.displayRate(fps)) else {
            return
        }
        if resume {
            duckBubbleTick = CACurrentMediaTime() - interval
        }
        let timer = Foundation.Timer(fire: immediate ? Date() : Date(timeIntervalSinceNow: interval), interval: interval, repeats: true) { [weak self] _ in
            self?.tickDuckBubble()
        }
        RunLoop.main.add(timer, forMode: .common)
        duckBubbleTimer = timer
    }

    private var duckVisible: Bool {
        guard let overlay else {
            return false
        }
        return overlay.isVisible && overlay.occlusionState.contains(.visible)
    }

    private func tickDuckBubble() {
        let now = CACurrentMediaTime()
        let elapsed = now - duckBubbleTick
        duckBubbleTick = now
        guard let view = duckBubble else {
            return
        }
        let visible = duckVisible
        if view.isPaused == visible {
            view.isPaused = !visible
        }
        guard visible else {
            return
        }
        if duckFlights.flying {
            if duckFlightLive {
                view.renderer.move(duckCenter: duckBubbleCenter(in: view), bounds: view.bounds)
                view.renderer.advancePhysics(elapsed)
            }
            view.renderer.advanceFlights(now)
            return
        }
        if host != nil, view.frame != fullSpace {
            view.frame = fullSpace
        }
        view.renderer.move(duckCenter: duckBubbleCenter(in: view), bounds: view.bounds)
        view.advance(elapsed)
        let z: CGFloat = closingPanel != nil ? 2 : (view.front ? 1 : -1)
        if view.layer?.zPosition != z {
            view.layer?.zPosition = z
        }
        updateDuckBubblePace(ticked: true)
    }

    private func hideDuckBubble() {
        duckBubbleDisposable.set(nil)
        guard let view = duckBubble, let layer = view.layer, layer.opacity > 0 else {
            duckBubbleTimer?.invalidate()
            duckBubbleTimer = nil
            duckBubble?.removeFromSuperview()
            duckBubble = nil
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? 1
        fade.toValue = 0
        fade.duration = 0.2
        layer.opacity = 0
        layer.add(fade, forKey: "duck.hide")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self, weak view] in
            guard let self, self.duckBubbleKey == nil, let view, self.duckBubble === view else {
                return
            }
            self.duckBubbleTimer?.invalidate()
            self.duckBubbleTimer = nil
            view.removeFromSuperview()
            self.duckBubble = nil
        }
    }

    private func updateTaskLock() {
        let chats = AIAssistantChats.shared(context: context)
        if let lock = taskLock {
            guard !chats.isBusy(lock) else {
                return
            }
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
        let y = bubble.superview?.isFlipped == true ? bounds.maxY - fromBottom : bounds.minY + fromBottom
        return AIFloatingPhysics.clamp(CGPoint(x: bounds.maxX - fromRight, y: y), in: bounds, size: size, margin: margin)
    }

    private func savePosition() {
        guard host != nil else {
            return
        }
        let bounds = fullSpace
        let point = physics.target ?? physics.position
        let fromBottom = bubble.superview?.isFlipped == true ? bounds.maxY - point.y : point.y - bounds.minY
        UserDefaults.standard.set([Double(bounds.maxX - point.x), Double(fromBottom)], forKey: AIFloatingAssistant.positionKey)
        if let screen = overlay?.screen, let id = AIFloatingAssistant.displayId(screen) {
            UserDefaults.standard.set(NSNumber(value: id), forKey: AIFloatingAssistant.screenKey)
        }
    }

    private func apply() {
        let size = AIFloatingBubbleView.size
        bubble.frame = NSRect(x: physics.position.x - size.width / 2, y: physics.position.y - size.height / 2, width: size.width, height: size.height)
        bubble.body.layer?.transform = CATransform3DMakeAffineTransform(physics.transform(size: size))
        bubble.setDeforming(physics.deformation.along > 1.012)
        if let superview = bubble.superview, superview.subviews.last !== bubble, panel == nil, closingPanel == nil {
            superview.addSubview(bubble)
        }
        updateFacing(settled: timer == nil && pressPoint == nil)
        updateDuckBubblePace()
    }

    private var facingApplied = false

    private func updateFacing(settled: Bool) {
        guard panel == nil, closingPanel == nil, plan == nil, !duckFlights.flying else {
            return
        }
        let space = fullSpace
        guard space.width > 0 else {
            return
        }
        let mirrored = AIDuckFacing.mirrored(x: physics.position.x, midX: space.midX, current: bubble.duckMirrored, settled: settled)
        bubble.setDuckMirrored(mirrored, animated: facingApplied)
        facingApplied = true
    }

    private func startTicking() {
        guard timer == nil else {
            return
        }
        lastTick = CACurrentMediaTime()
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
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
        return host.map { $0.convert(event.locationInWindow, from: nil) }
    }

    private func screenPoint(_ event: NSEvent) -> NSPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }

    static func placed(_ event: NSEvent, in window: NSWindow) -> NSEvent {
        guard [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type), let quartz = event.cgEvent?.location, let primary = NSScreen.screens.first else {
            return event
        }
        let screen = AIFloatingClickPolicy.screenPoint(quartz: quartz, primaryHeight: primary.frame.maxY)
        guard let location = AIFloatingClickPolicy.movedLocation(stored: event.locationInWindow, screen: screen, frame: window.frame) else {
            return event
        }
        return NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) ?? event
    }

    private func armForClick(hovering: Bool) {
        guard let overlay, panel == nil, closingPanel == nil else {
            return
        }
        if hovering, !NSApp.isActive {
            guard armedApp == nil, let frontmost = NSWorkspace.shared.frontmostApplication, frontmost != NSRunningApplication.current else {
                return
            }
            armedApp = frontmost
            overlay._canBecomeKey = true
            overlay._canBecomeMain = true
        } else if !hovering, armedApp != nil, pressPoint == nil, !overlay.isKeyWindow {
            disarm()
        }
    }

    private func disarm() {
        armedApp = nil
        guard panel == nil, let overlay else {
            return
        }
        overlay._canBecomeKey = false
        overlay._canBecomeMain = false
    }

    private func handBack() {
        guard let app = armedApp, panel == nil, let overlay, overlay.isKeyWindow, !app.isTerminated else {
            return
        }
        disarm()
        overlay.resignKey()
        if #available(macOS 14.0, *) {
            app.activate(from: NSRunningApplication.current, options: [])
        } else {
            app.activate(options: [])
        }
    }

    private func showBubbleMenu(_ event: NSEvent) {
        let menu = ContextMenu()
        if AIFloatingBubbleView.usesDuck {
            let skins = ContextMenuItem(L.aiFloating.assistantSkin, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_change_colors"))
            let submenu = ContextMenu()
            for skin in AIDuckSkin.allCases {
                submenu.addItem(ContextMenuItem(skin.title, handler: { [weak self] in
                    AIDuckSkin.current = skin
                    self?.bubble.setDuckSkin(skin)
                }, state: skin == bubble.duckSkin ? .on : nil))
            }
            skins.submenu = submenu
            menu.addItem(skins)
        }
        menu.addItem(ContextMenuItem(L.aiFloating.assistantHideFloatingAssistant, handler: {
            AIFloatingAssistant.isShown = false
        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_eye_slash")))
        AppMenu.show(menu: menu, event: event, for: bubble)
    }

    private func press(_ event: NSEvent) {
        #if DEBUG || LOOM_BENCH
        floatDebug("BUBBLEDBG press active=\(NSApp.isActive) key=\(overlay?.isKeyWindow ?? false) panel=\(panel != nil) closing=\(closingPanel != nil) armed=\(armedApp != nil)")
        #endif
        guard let point = point(event) else {
            return
        }
        pressPoint = point
        moved = false
        grabOffset = CGVector(dx: physics.position.x - point.x, dy: physics.position.y - point.y)
        lastDrag = CACurrentMediaTime()
        physics.beginDrag()
        startTicking()
    }

    private func drag(_ event: NSEvent) {
        guard let point = point(event), let start = pressPoint else {
            return
        }
        if !moved, hypot(point.x - start.x, point.y - start.y) < 4 {
            return
        }
        if !moved, panel != nil {
            close(animated: true, reason: "duck dragged")
        }
        moved = true
        let mouse = screenPoint(event)
        if panel == nil, closingPanel == nil, let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }), AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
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
        guard hoverTimer == nil else {
            return
        }
        let timer = Foundation.Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.updateHover()
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func makeHighlight(_ target: HoverTarget) -> AIFloatingMessageHighlight? {
        let outset: CGFloat = 4
        if case let .external(value) = target {
            guard let overlay, let host else {
                return nil
            }
            let rect = overlay.convertFromScreen(value.frame.insetBy(dx: -outset, dy: -outset))
            return AIFloatingMessageHighlight(rect: rect, view: host, cornerRadius: value.cornerRadius + outset, behind: nil, makeShape: nil, overlay: host, bottom: true)
        }
        guard case let .window(value) = target, let overlay, let host, let hovered = value.view.window, hovered !== window else {
            return target.makeHighlight()
        }
        let screenRect: NSRect
        if value.contextTarget != nil, !value.rect.isEmpty {
            screenRect = hovered.convertToScreen(value.rect).insetBy(dx: -outset, dy: -outset)
        } else {
            screenRect = hovered.frame.insetBy(dx: -outset, dy: -outset)
        }
        let rect = overlay.convertFromScreen(screenRect)
        return AIFloatingMessageHighlight(rect: rect, view: host, cornerRadius: value.cornerRadius + outset, behind: nil, makeShape: nil, overlay: host, bottom: true)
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
            return .message(AIFloatingMessageTarget(message: message, chat: chat, rect: target.rect, view: content, overlay: content, cornerRadius: target.cornerRadius, behind: nil, makeShape: nil, quote: AIFloatingMessageTarget.quote(message, chat: chat)))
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
              let provider = activeModalControllers(for: window).last as? AssistantContextProviding else {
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
        } else if hasModals(window) {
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
        if phase != .waiting, highlight == nil, let highlight = makeHighlight(target) {
            highlight.show()
            self.highlight = highlight
            bubble.setEagerness(1)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if phase == .armed, bubble.eagerness < 2 {
            highlight?.arm()
            bubble.setEagerness(2)
            physics.jolt(CGVector(dx: 0, dy: 7))
            startTicking()
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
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
        if let targetWindow = target.window, let screen = targetWindow.screen, AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            moveOverlay(to: screen)
        }
        let windowTarget = makeFloatingWindowTarget(from: target, attachment: attachment)
        attach(to: windowTarget)
    }

    private func syncPositionToDockedWindow(_ docked: NSWindow) {
        guard let overlay, host != nil else { return }
        if let screen = docked.screen, AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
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

    private func attach(toApp target: AIFloatingExternalWindow) {
        let key = target.key
        attach(to: AIFloatingWindowTarget(key: key, peer: nil, title: target.appName, place: L.aiFloating.assistantMacApp, rect: target.frame, view: host ?? NSView(), cornerRadius: target.cornerRadius, conversationKey: key, attach: { contents in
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
        guard host != nil, pressPoint != nil else {
            return
        }
        if moved, let point = fromScreen(screenPoint(event)) {
            dragPoint = CGPoint(x: point.x + grabOffset.dx, y: point.y + grabOffset.dy)
            updateHover(allowsSlack: false)
        }
        physics.release(in: fullSpace, size: AIFloatingBubbleView.size, margin: AIFloatingAssistant.margin)
        startTicking()
        #if DEBUG || LOOM_BENCH
        floatDebug("BUBBLEDBG release moved=\(moved) panel=\(panel != nil) closing=\(closingPanel != nil) active=\(NSApp.isActive)")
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
                attach(toApp: target)
            }
            return
        }
        if !moved {
            if panel == nil {
                open()
            } else {
                close(animated: true, reason: "duck clicked")
            }
        } else {
            contextDropController.undockKeepingContext()
            handBack()
        }
    }

    private func screensChanged() {
        guard let overlay else {
            return
        }
        let screen = NSScreen.screens.first { AIFloatingAssistant.displayId($0) == overlay.screen.flatMap(AIFloatingAssistant.displayId) } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen, AIFloatingAssistant.overlayFrame(screen) != overlaySpace {
            setOverlaySpace(AIFloatingAssistant.overlayFrame(screen), display: true)
        }
        guard host != nil else {
            return
        }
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
        guard let panel, plan == nil, host != nil else {
            return
        }
        panel.frame = panelFrame(in: fullSpace)
    }

    private var bubbleRect: NSRect {
        let size = AIFloatingBubbleView.size
        let center = physics.target ?? physics.position
        return NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private static let morphKeys = ["morph.position", "morph.bounds", "morph.cornerRadius", "morph.transform", "morph.opacity"]
    private static let duckMorphKeys = ["morph.duck.opacity", "morph.duck.transform"]

    private var duckMorphRect: NSRect {
        let center = NSPoint(x: bubbleRect.midX, y: bubbleRect.midY)
        let side = AIFloatingBubbleView.duckBodyRadius * 2
        return NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    private func removeDuckMorphAnimations() {
        for key in AIFloatingAssistant.duckMorphKeys {
            bubble.content.layer?.removeAnimation(forKey: key)
        }
    }

    private final class HeaderAvatars {
        weak var panel: AIFloatingPanelView?
        var views: [NSView] = []
        private var loomViews: [LoomView] = []
        private let members: [Int64]
        private var concealing = false
        private var concealed: [NSView] = []

        init(panel: AIFloatingPanelView, members: [Int64]) {
            self.panel = panel
            self.members = members
            refresh(layout: true)
        }

        func refresh(layout: Bool) {
            guard let panel else {
                views = []
                return
            }
            if layout {
                panel.layoutSubtreeIfNeeded()
            }
            func find(_ view: NSView) -> NSView? {
                if String(describing: type(of: view)) == "ChatHeaderBubblesView" {
                    return view
                }
                for subview in view.subviews {
                    if let found = find(subview) {
                        return found
                    }
                }
                return nil
            }
            guard let header = find(panel.host) else {
                views = []
                loomViews = []
                return
            }
            if layout {
                header.layoutSubtreeIfNeeded()
            }
            var avatars: [NSView] = []
            func collect(_ view: NSView) {
                for subview in view.subviews where !subview.isHidden {
                    if String(describing: type(of: subview)) == "AvatarControl" {
                        avatars.append(subview)
                    } else {
                        collect(subview)
                    }
                }
            }
            collect(header)
            views = Array(avatars.dropFirst())
            var looms: [LoomView] = []
            func collectLoom(_ view: NSView) {
                if let loom = view as? LoomView {
                    looms.append(loom)
                }
                for subview in view.subviews where !subview.isHidden {
                    collectLoom(subview)
                }
            }
            collectLoom(header)
            loomViews = looms
            if concealing {
                hide(views)
            }
        }

        private func hide(_ list: [NSView]) {
            for view in list where !concealed.contains(where: { $0 === view }) {
                view.alphaValue = 0
                concealed.append(view)
            }
        }

        func conceal() {
            concealing = true
            hide(views)
        }

        func reveal() {
            concealing = false
            for view in concealed {
                view.alphaValue = 1
            }
            concealed = []
        }

        private func loomFrame(_ index: Int, in target: NSView) -> CGRect? {
            guard index < members.count else {
                return nil
            }
            let name = "companion:\(members[index])"
            for loom in loomViews where loom.window != nil {
                for id in [name, "title|" + name] {
                    if let element = loom.element(id: id) {
                        let rect = loom.rect(of: element)
                        guard rect.width > 0, rect.height > 0 else {
                            continue
                        }
                        return loom.convert(rect, to: target)
                    }
                }
            }
            guard index > 0, let first = loomFrame(0, in: target) else {
                return primaryFrame(in: target)
            }
            return first.insetBy(dx: first.width * 0.3, dy: first.height * 0.3)
        }

        func landing(_ index: Int, in target: NSView) -> CGRect? {
            if index < members.count, let companion = headerElement(["companion:\(members[index])", "title|companion:\(members[index])"], leftmost: false, in: target) {
                return companion
            }
            if index > 0, let first = landing(0, in: target) {
                return first.insetBy(dx: first.width * 0.3, dy: first.height * 0.3)
            }
            return primaryFrame(in: target) ?? frame(index, in: target)
        }

        func primaryFrame(in target: NSView) -> CGRect? {
            return headerElement(["avatar.image"], leftmost: true, in: target)
        }

        private func headerElement(_ ids: [String], leftmost: Bool, in target: NSView) -> CGRect? {
            guard let host = panel?.host, host.window != nil else {
                return nil
            }
            var best: CGRect?
            func search(_ view: NSView) {
                if let loom = view as? LoomView {
                    for id in ids {
                        guard let element = loom.element(id: id) else {
                            continue
                        }
                        let rect = loom.rect(of: element)
                        guard rect.width > 0, rect.height > 0 else {
                            continue
                        }
                        let inHost = loom.convert(rect, to: host)
                        let top = host.isFlipped ? inHost.minY : host.bounds.maxY - inHost.maxY
                        guard top < 96 else {
                            continue
                        }
                        if let current = best, leftmost ? inHost.minX >= current.minX : inHost.minX <= current.minX {
                            continue
                        }
                        best = inHost
                    }
                }
                for subview in view.subviews where !subview.isHidden && subview.alphaValue > 0 {
                    search(subview)
                }
            }
            search(host)
            return best.map { host.convert($0, to: target) }
        }

        func frame(_ index: Int, in target: NSView) -> CGRect? {
            if (views.isEmpty && loomViews.isEmpty) || (!views.isEmpty && views.count <= index) || views.contains(where: { $0.window == nil }) || loomViews.contains(where: { $0.window == nil }) {
                refresh(layout: false)
            }
            if views.isEmpty {
                return loomFrame(index, in: target)
            }
            let view = index < views.count ? views[index] : views[0]
            guard view.window != nil else {
                return nil
            }
            var rect = view.convert(view.bounds, to: target)
            if let layer = view.layer, let presentation = layer.presentation() {
                rect.origin.x += presentation.position.x - layer.position.x
            }
            if index >= views.count {
                rect = rect.insetBy(dx: rect.width * 0.3, dy: rect.height * 0.3)
            }
            return rect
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

    private static var reducesMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func headerCapsule(_ header: HeaderAvatars, count: Int, in view: NSView) -> CGRect? {
        let frames = (0 ..< max(1, count)).compactMap { header.landing($0, in: view) }
        guard let first = frames.first else {
            return nil
        }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    private func headerCorner(of panel: AIFloatingPanelView, in view: NSView) -> CGRect? {
        let surface = panel.host
        guard surface.window != nil, surface.window === view.window, surface.bounds.width > 80, surface.bounds.height > 80 else {
            return nil
        }
        let side: CGFloat = 20
        let center = CGPoint(x: surface.bounds.maxX - 48, y: surface.isFlipped ? 32 : surface.bounds.maxY - 32)
        let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        return surface.convert(rect, to: view)
    }

    private func flyDuckBubble(into panel: AIFloatingPanelView) {
        guard let view = duckBubble, duckBubbleKey != nil, (view.layer?.opacity ?? 0) > 0 else {
            return
        }
        if AIFloatingAssistant.reducesMotion {
            duckBubbleKey = nil
            hideDuckBubble()
            return
        }
        let members = view.renderer.members
        let frames = view.renderer.avatarFrames()
        duckHeader?.reveal()
        let header = HeaderAvatars(panel: panel, members: members)
        header.conceal()
        let fallback = header.primaryFrame(in: view) ?? headerCorner(of: panel, in: view) ?? view.convert(duckMorphRect.insetBy(dx: duckMorphRect.width * 0.3, dy: duckMorphRect.height * 0.3), from: host)
        duckBubbleKey = nil
        let token = duckFlights.begin()
        duckFlightLive = false
        view.layer?.zPosition = 2
        let now = CACurrentMediaTime()
        let flightDuration = 0.42
        view.renderer.morphMembrane(opening: true, capsule: { [weak self, weak header, weak view] in
            guard let self, let header, let view else {
                return nil
            }
            return self.headerCapsule(header, count: members.count, in: view)
        }, fallback: fallback, duration: flightDuration + Double(max(0, members.count - 1)) * 0.03, now: now)
        startDuckBubble()
        var pending = members.filter { frames[$0] != nil }.count
        let finish: () -> Void = { [weak self, weak view, weak header] in
            pending -= 1
            guard pending <= 0 else {
                return
            }
            header?.reveal()
            guard let self, let view else {
                return
            }
            view.renderer.popMembrane()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = CACurrentMediaTime() + 0.12
            fade.duration = 0.2
            fade.fillMode = .backwards
            view.layer?.opacity = 0
            view.layer?.add(fade, forKey: "duck.hide")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self, weak view] in
                guard let self else {
                    return
                }
                self.duckFlights.end(token)
                self.duckHeader = nil
                view?.renderer.clearFlights()
                if let view, self.duckBubble === view, self.duckBubbleKey == nil {
                    view.removeFromSuperview()
                    self.duckBubble = nil
                    self.duckBubbleTimer?.invalidate()
                    self.duckBubbleTimer = nil
                }
                self.updateDuckBubble()
            }
        }
        for (index, id) in members.enumerated() {
            guard let from = frames[id] else {
                continue
            }
            view.renderer.fly(id, from: from, to: { [weak header, weak view] in
                guard let header, let view else {
                    return nil
                }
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
        guard AIFloatingBubbleView.usesDuck, let host, !AIFloatingAssistant.reducesMotion else {
            return
        }
        if duckFlights.flying {
            duckFlights.cancel()
            duckBubble?.renderer.clearFlights()
            duckHeader?.reveal()
            duckHeader = nil
        }
        let chats = AIAssistantChats.shared(context: context)
        guard let peerId = bubblePeerIdWhenClosed() else {
            return
        }
        let agents = chats.chatAgentPeers(peerId)
        let key = [peerId] + agents.map { $0.id.toInt64() }
        let busy = chats.store.conversation(peer: peerId).map { chats.isBusy($0.id) } ?? false
        duckBubble?.removeFromSuperview()
        let view = AIDuckChatBubbleView(frame: fullSpace)
        view.onPress = { [weak self] event in self?.press(event) }
        view.onDrag = { [weak self] event in self?.drag(event) }
        view.onRelease = { [weak self] event in self?.release(event) }
        view.passesThrough = { [weak self] in self?.panel != nil }
        duckBubble = view
        host.addSubview(view, positioned: .below, relativeTo: bubble)
        view.layoutSubtreeIfNeeded()
        for id in key {
            if let image = avatarCache[id] {
                view.renderer.setImage(image, for: id)
            }
        }
        let members = duckBubbleMembers(key, renderer: view.renderer)
        view.renderer.configure(members: members, duckCenter: duckBubbleCenter(in: view), duckRadius: AIFloatingBubbleView.duckBodyRadius, bounds: view.bounds, busy: busy)
        view.renderer.hideCore()
        view.renderer.setContentsScale(host.window?.backingScaleFactor ?? 2)
        view.layer?.zPosition = 2
        duckBubbleKey = key
        let token = duckFlights.begin()
        duckFlightLive = true
        duckHeader?.reveal()
        let header = HeaderAvatars(panel: panel, members: members)
        header.conceal()
        duckHeader = header
        let landing = view.renderer.avatarFrames()
        let fallback = view.convert(duckMorphRect, from: host)
        let duration = 0.46
        let capsule = headerCapsule(header, count: members.count, in: view) ?? fallback
        view.renderer.morphMembrane(opening: false, capsule: { capsule }, fallback: capsule, duration: duration + Double(max(0, members.count - 1)) * AIDuckChatBubbleRenderer.closeStagger, now: CACurrentMediaTime())
        startDuckBubble()
        var pending = members.filter { landing[$0] != nil }.count
        let finish: () -> Void = { [weak self, weak header] in
            pending -= 1
            guard pending <= 0 else {
                return
            }
            header?.reveal()
            guard let self else {
                return
            }
            if self.duckHeader === header {
                self.duckHeader = nil
            }
            self.duckFlights.end(token)
            self.duckBubbleTick = CACurrentMediaTime()
            self.startDuckBubble()
            self.updateDuckBubble()
        }
        let now = CACurrentMediaTime()
        for (index, id) in members.enumerated() {
            guard let to = landing[id] else {
                continue
            }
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
        for layer in [panel.layer, panel.container.layer, panel.host.layer, panel.icon] {
            for key in AIFloatingAssistant.morphKeys {
                layer?.removeAnimation(forKey: key)
            }
        }
    }

    private func morph(_ panel: AIFloatingPanelView, opening: Bool) {
        let now = CACurrentMediaTime()
        let duckMode = AIFloatingBubbleView.usesDuck
        let final = AIFloatingMorphState(rect: panel.frame, cornerRadius: AIFloatingPanelView.cornerRadius, openness: 1)
        let collapsedRect = duckMode ? duckMorphRect : bubbleRect
        let collapsed = AIFloatingMorphState(rect: collapsedRect, cornerRadius: collapsedRect.height / 2, openness: 0)
        if duckMode {
            if opening {
                flyDuckBubble(into: panel)
            } else {
                emergeDuckBubble(from: panel)
            }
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

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removeMorphAnimations(panel)
        panel.layer?.masksToBounds = true
        bubble.content.layer?.removeAnimation(forKey: "morph.reveal")
        removeDuckMorphAnimations()
        bubble.content.alphaValue = duckMode ? 1 : 0
        CATransaction.commit()

        let times = plan.times
        let states = times.map { plan.state(at: $0) }
        let keyTimes = times.map { NSNumber(value: plan.duration > 0 ? $0 / plan.duration : 0) }
        let size = panel.frame.size
        let origin = panel.frame.origin

        func add(_ layer: CALayer?, _ keyPath: String, _ values: [Any], key: String) {
            guard let layer else {
                return
            }
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.keyTimes = keyTimes
            animation.duration = max(plan.duration, 0.001)
            animation.calculationMode = .linear
            animation.beginTime = layer.convertTime(now, from: nil)
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let panelAnchor = panel.layer?.anchorPoint ?? .zero
        let modelPosition = panel.layer?.position ?? .zero
        add(panel.layer, "position", states.map { state in
            NSValue(point: NSPoint(x: modelPosition.x + (state.rect.minX - origin.x) + panelAnchor.x * (state.rect.width - size.width), y: modelPosition.y + (state.rect.minY - origin.y) + panelAnchor.y * (state.rect.height - size.height)))
        }, key: "morph.position")
        add(panel.layer, "bounds", states.map { NSValue(rect: CGRect(origin: .zero, size: $0.rect.size)) }, key: "morph.bounds")
        add(panel.layer, "cornerRadius", states.map { NSNumber(value: Double($0.cornerRadius)) }, key: "morph.cornerRadius")
        let containerAnchor = panel.container.layer?.anchorPoint ?? .zero
        let fills = states.map { AIFloatingMorphPlan.fill(size, into: $0.rect.size) }
        add(panel.container.layer, "position", fills.map { fill in
            NSValue(point: NSPoint(x: fill.origin.x + containerAnchor.x * size.width * fill.scale, y: fill.origin.y + containerAnchor.y * size.height * fill.scale))
        }, key: "morph.position")
        add(panel.container.layer, "transform", fills.map { NSValue(caTransform3D: CATransform3DMakeScale($0.scale, $0.scale, 1)) }, key: "morph.transform")
        add(panel.host.layer, "opacity", states.map { NSNumber(value: Double(AIFloatingMorphPlan.contentOpacity($0.openness))) }, key: "morph.opacity")
        add(panel.icon, "position", states.map { NSValue(point: NSPoint(x: $0.rect.width / 2, y: $0.rect.height / 2)) }, key: "morph.position")
        add(panel.icon, "opacity", states.map { NSNumber(value: duckMode ? 0 : Double(AIFloatingMorphPlan.iconOpacity($0.openness))) }, key: "morph.opacity")
        if duckMode {
            add(panel.layer, "opacity", states.map { NSNumber(value: Double(AIFloatingMorphPlan.glassOpacity($0.openness))) }, key: "morph.opacity")
            let pivot = CGPoint(x: bubble.content.bounds.midX, y: bubble.content.bounds.midY)
            add(bubble.content.layer, "opacity", states.map { NSNumber(value: Double(AIFloatingMorphPlan.duckOpacity($0.openness))) }, key: "morph.duck.opacity")
            add(bubble.content.layer, "transform", states.map { state -> NSValue in
                let scale = AIFloatingMorphPlan.duckScale(state.openness)
                let transform = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-pivot.x, -pivot.y, 0), CATransform3DMakeScale(scale, scale, 1)), CATransform3DMakeTranslation(pivot.x, pivot.y, 0))
                return NSValue(caTransform3D: transform)
            }, key: "morph.duck.transform")
        }
        if !opening, plan.duration > 0, !duckMode {
            let tail = min(0.22, plan.duration * 0.4)
            let start = NSNumber(value: (plan.duration - tail) / plan.duration)
            let handoff = CAKeyframeAnimation(keyPath: "opacity")
            handoff.values = [1, 1, 0]
            handoff.keyTimes = [0, start, 1]
            handoff.duration = plan.duration
            handoff.beginTime = panel.layer?.convertTime(now, from: nil) ?? now
            handoff.fillMode = .both
            handoff.isRemovedOnCompletion = false
            panel.layer?.add(handoff, forKey: "morph.opacity")
            if let content = bubble.content.layer {
                let reveal = CAKeyframeAnimation(keyPath: "opacity")
                reveal.values = [0, 0, 1]
                reveal.keyTimes = [0, start, 1]
                reveal.duration = plan.duration
                reveal.beginTime = content.convertTime(now, from: nil)
                reveal.fillMode = .both
                reveal.isRemovedOnCompletion = false
                content.add(reveal, forKey: "morph.reveal")
            }
        }
        CATransaction.commit()

        DispatchQueue.main.asyncAfter(deadline: .now() + plan.duration) { [weak self, weak panel] in
            guard let self, let panel, self.generation == generation else {
                return
            }
            self.morphFinished(panel, opening: opening)
        }
    }

    private func morphFinished(_ panel: AIFloatingPanelView, opening: Bool) {
        plan = nil
        if opening {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removeMorphAnimations(panel)
            panel.layer?.masksToBounds = false
            if AIFloatingBubbleView.usesDuck {
                bubble.content.alphaValue = 0
                removeDuckMorphAnimations()
            }
            CATransaction.commit()
            layoutPanel()
        } else {
            finishClose()
        }
    }

    private func finishClose() {
        guard let panel = closingPanel else {
            return
        }
        generation += 1
        plan = nil
        closingPanel = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.removeFromSuperview()
        removeMorphAnimations(panel)
        CATransaction.commit()
        chat?.viewDidDisappear(true)
        parkedPanel = panel
        contents?.setParked(true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubble.content.alphaValue = 1
        bubble.content.layer?.removeAnimation(forKey: "morph.reveal")
        removeDuckMorphAnimations()
        CATransaction.commit()
        apply()
        updateHints()
    }

    private func open() {
        defer { reportDuckForDictation() }
        guard !AIFloatingAssistant.isLocked, let host, let overlay, panel == nil else {
            return
        }
        registerFloating()
        defer {
            refreshHeaderIcon()
            offerSelection()
        }
        if !NSApp.isActive {
            previousApp = NSWorkspace.shared.frontmostApplication
        } else if let armedApp, !armedApp.isTerminated {
            previousApp = armedApp
        }
        armedApp = nil
        overlay._canBecomeKey = true
        overlay._canBecomeMain = true
        overlay.makeKey()
        overlay.makeMain()
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        }
        if let closing = closingPanel {
            closingPanel = nil
            panel = closing
            contents?.floatingWindow = overlay
            contents?.screenContext = {
                return LocalAgentActionService.shared.screenContext()
            }
            chat?.viewWillAppear(true)
            chat?.viewDidAppear(true)
            focusInput()
            morph(closing, opening: true)
            installMonitor()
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
                parked.host.addSubview(incoming.view)
            } else {
                target.floatingWindow = nil
                currentContents.setParked(false, viewed: false)
                parked.removeFromSuperview()
                parkedPanel = nil
                chat = nil
                contents = nil
            }
        }
        if let parked = parkedPanel, let chat {
            parkedPanel = nil
            panel = parked
            contents?.setParked(false)
            contents?.floatingWindow = overlay
            contents?.screenContext = {
                return LocalAgentActionService.shared.screenContext()
            }
            parked.frame = panelFrame(in: fullSpace)
            chat.viewWillAppear(true)
            host.addSubview(parked, positioned: .below, relativeTo: bubble)
            host.addSubview(bubble)
            parked.layoutSubtreeIfNeeded()
            chat.viewDidAppear(true)
            focusInput()
            morph(parked, opening: true)
            installMonitor()
            updateHints()
            return
        }
        guard let make = AIFloatingAssistant.makeChat else {
            return
        }
        let contents = target
        contents.floatingWindow = overlay
        contents.screenContext = {
            return LocalAgentActionService.shared.screenContext()
        }
        guard let chat = make(context, contents) else {
            contents.screenContext = nil
            contents.floatingWindow = nil
            return
        }
        self.contents = contents
        self.chat = chat
        let final = panelFrame(in: fullSpace)
        let panel = AIFloatingPanelView(frame: final, context: context)
        panel.setAvatar(bubbleAvatar)
        self.panel = panel
        chat.loadViewIfNeeded(NSRect(origin: .zero, size: final.size))
        chat.view.frame = NSRect(origin: .zero, size: final.size)
        chat.viewWillAppear(true)
        panel.host.addSubview(chat.view)
        host.addSubview(panel, positioned: .below, relativeTo: bubble)
        host.addSubview(bubble)
        panel.layoutSubtreeIfNeeded()
        chat.viewDidAppear(true)
        focusInput()
        morph(panel, opening: true)
        installMonitor()
        updateHints()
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

    private func chatMenuItems() -> [ContextMenuItem] {
        let chats = AIAssistantChats.shared(context: context)
        var items: [ContextMenuItem] = [
            AIFloatingChatMenuItem(L.aiFloating.assistantAuto, context: context, peerId: nil, symbol: "wand.and.stars", busy: false, unread: 0, selected: pinnedConversation == nil, handler: { [weak self] in
                self?.pin(nil)
            }),
            AIFloatingChatMenuItem(L.aiFloating.assistantNewChat, context: context, peerId: nil, symbol: "square.and.pencil", busy: false, unread: 0, selected: false, handler: { [weak self] in
                guard let self else { return }
                self.pin(AIAssistantChats.shared(context: self.context).freshChat(project: nil))
            }),
            AIFloatingChatMenuItem(AIAssistantChats.newTemporaryChatTitle, context: context, peerId: nil, symbol: "eye.slash", busy: false, unread: 0, selected: false, handler: { [weak self] in
                guard let self else { return }
                let chats = AIAssistantChats.shared(context: self.context)
                guard let id = chats.makeTemporaryChat() else {
                    chats.storeFull()
                    return
                }
                self.pin(id)
                chats.changed()
            }),
        ]
        var list = switcherConversations()
        if pinnedConversation != nil, let current = AIFloatingAssistant.currentChat?(context) {
            let peer = current.peer.id.toInt64()
            let existing = chats.store.conversation(peer: peer)
            if existing == nil || existing?.id != contents?.conversationId {
                list.removeAll { $0.peer == peer }
                items.insert(AIFloatingChatMenuItem(current.title, context: context, peerId: peer, symbol: "bubble.left", busy: existing.map { chats.isBusy($0.id) } ?? false, unread: existing?.unread ?? 0, selected: false, handler: { [weak self] in
                    guard let self, let current = AIFloatingAssistant.currentChat?(self.context) else { return }
                    self.pin(self.chatContents(current).conversationId)
                }), at: 0)
                items.insert(ContextSeparatorItem(), at: 1)
            }
        }
        if !list.isEmpty {
            items.append(ContextSeparatorItem())
        }
        for conversation in list {
            let shown = conversation.id == contents?.conversationId
            items.append(AIFloatingChatMenuItem(conversation.title, context: context, peerId: conversation.peer, symbol: "bubble.left", busy: chats.isBusy(conversation.id), unread: shown ? 0 : conversation.unread, selected: pinnedConversation == conversation.id, handler: { [weak self] in
                self?.pin(conversation.id)
            }))
        }
        return items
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

    private func updateAvatarBadges() {
        for item in [contents, spare?.contents].compactMap({ $0 }) {
            item.setAvatarBadge(0)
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

    private func takeChat(for target: AIAssistantChatContents, size: NSSize) -> ViewController? {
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

    private func keepSpare(_ contents: AIAssistantChatContents, _ chat: ViewController) {
        if let spare, spare.contents !== contents {
            spare.contents.setParked(false, viewed: false)
            spare.contents.switchHint = nil
        }
        spare = (contents, chat)
    }

    private func swap(to target: AIAssistantChatContents, forward: Bool) {
        finishSwap?()
        guard let panel, let old = chat, let oldContents = contents, target !== oldContents else {
            return
        }
        target.floatingWindow = overlay
        guard let incoming = takeChat(for: target, size: panel.host.bounds.size) else {
            target.floatingWindow = nil
            return
        }
        target.floatingWindow = overlay
        target.screenContext = {
            return LocalAgentActionService.shared.screenContext()
        }
        incoming.view.frame = panel.host.bounds
        incoming.viewWillAppear(true)
        panel.host.addSubview(incoming.view)
        target.setParked(false)
        chat = incoming
        contents = target
        incoming.viewDidAppear(true)
        focusInput()

        let bounds = panel.host.bounds
        let front = forward ? incoming.view : old.view
        let back = forward ? old.view : incoming.view
        let clicked = overlay.map { front.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let origin = NSPoint(x: min(max(clicked.x, 0), bounds.width), y: min(max(clicked.y, 0), bounds.height))
        let seed: CGFloat = 12
        let collapsed = CGPath(ellipseIn: NSRect(x: origin.x - seed, y: origin.y - seed, width: seed * 2, height: seed * 2), transform: nil)
        let reach = [NSPoint(x: 0, y: 0), NSPoint(x: bounds.width, y: 0), NSPoint(x: 0, y: bounds.height), NSPoint(x: bounds.width, y: bounds.height)].map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? bounds.width
        let expanded = CGPath(ellipseIn: NSRect(x: origin.x - reach, y: origin.y - reach, width: reach * 2, height: reach * 2), transform: nil)
        if !forward {
            panel.host.addSubview(old.view, positioned: .above, relativeTo: incoming.view)
        }
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = forward ? expanded : collapsed
        front.layer?.mask = mask
        let duration: CFTimeInterval = forward ? 0.6 : 0.5
        let curve = forward ? CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1) : CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        let reveal = CABasicAnimation(keyPath: "path")
        reveal.fromValue = forward ? collapsed : expanded
        reveal.toValue = forward ? expanded : collapsed
        reveal.duration = duration
        reveal.timingFunction = curve
        mask.add(reveal, forKey: "reveal")

        let outside = { (circle: CGPath) -> CGPath in
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addPath(circle)
            return path
        }
        let backMask = CAShapeLayer()
        backMask.frame = bounds
        backMask.fillRule = .evenOdd
        backMask.path = outside(forward ? expanded : collapsed)
        back.layer?.mask = backMask
        let cover = CABasicAnimation(keyPath: "path")
        cover.fromValue = outside(forward ? collapsed : expanded)
        cover.toValue = outside(forward ? expanded : collapsed)
        cover.duration = duration
        cover.timingFunction = curve
        backMask.add(cover, forKey: "reveal")

        func fade(_ view: NSView, from: Float, to: Float) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = to
            fade.duration = duration
            fade.timingFunction = curve
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            view.layer?.add(fade, forKey: "contextSwap")
        }
        if forward {
            fade(back, from: 1, to: 0.5)
            fade(front, from: 0.7, to: 1)
        } else {
            fade(back, from: 0.5, to: 1)
            fade(front, from: 1, to: 0.7)
        }

        var finished = false
        let finish = { [weak self, weak incoming] in
            guard !finished else {
                return
            }
            finished = true
            incoming?.view.layer?.removeAnimation(forKey: "contextSwap")
            incoming?.view.layer?.mask = nil
            if oldContents !== self?.contents {
                oldContents.screenContext = nil
                oldContents.floatingWindow = nil
            }
            old.view.layer?.removeAnimation(forKey: "contextSwap")
            old.view.layer?.mask = nil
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
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            finish()
        }
    }

    private func focusInput() {
        let inner = (chat as? NavigationViewController)?.controller ?? chat
        guard let responder = inner?.firstResponder() ?? chat?.firstResponder() else {
            return
        }
        overlay?.makeFirstResponder(responder)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel != nil, self.overlay?.firstResponder !== responder else {
                return
            }
            self.overlay?.makeFirstResponder(responder)
        }
    }

    public func hideForCapture() -> () -> Void {
        let views: [NSView] = [bubble, panel, closingPanel].compactMap { $0 }
        let previous = views.map(\.alphaValue)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        views.forEach { $0.alphaValue = 0 }
        CATransaction.commit()
        CATransaction.flush()
        return {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            zip(views, previous).forEach { $0.alphaValue = $1 }
            CATransaction.commit()
        }
    }

    public func toggle() {
        guard AIFloatingAssistant.isShown, bubble.superview != nil else {
            return
        }
        if panel == nil {
            open()
        } else {
            close(animated: true, reason: "toggled")
        }
    }

    private static let navigationKeys: Set<UInt16> = [115, 116, 119, 121, 123, 124]

    private func modalWindow(for window: Window) -> Window {
        guard panel != nil, let overlay, overlay.isVisible, window === self.window, overlay.isKeyWindow || NSApp.keyWindow === overlay else {
            return window
        }
        return overlay
    }

    private var isOpening: Bool {
        return panel != nil && plan != nil
    }

    private func installMonitor() {
        removeMonitor()
        modalWindowRedirect = { [weak self] window in
            return self?.modalWindow(for: window) ?? window
        }
        modalParentViewRedirect = { [weak self] window in
            return AIFloatingSheetHost.parent(for: window, overlay: self?.overlay, panel: self?.panel)
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, self.panel != nil, let overlay = self.overlay else {
                return
            }
            let point = NSEvent.mouseLocation
            let modal = !overlay.sheets.isEmpty || hasModals(overlay)
            _ = self.apply(self.decide(.otherApp, at: point, hitsPanel: false, modal: modal), source: .otherApp, event: event, point: point)
        }
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.shieldPassThrough()
            return event
        }
        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            self?.shieldPassThrough()
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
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
                let modal = !window.sheets.isEmpty || hasModals(window) || NSApp.modalWindow != nil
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
                if !overlay.sheets.isEmpty || hasModals(overlay) {
                    return event
                }
                let inner = (self.chat as? NavigationViewController)?.controller ?? self.chat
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
            if event.type == .keyDown, AIFloatingAssistant.navigationKeys.contains(event.keyCode), overlay.sheets.isEmpty, !hasModals(overlay), let responder = overlay.firstResponder, (responder as? NSView)?.isDescendant(of: panel) ?? false {
                responder.keyDown(with: event)
                return nil
            }
            if event.type == .leftMouseDown, let host = self.host {
                let local = host.convert(event.locationInWindow, from: nil)
                let inside = overlay.contentView?.superview?.hitTest(event.locationInWindow)?.isDescendant(of: panel) ?? false
                let point = overlay.convertPoint(toScreen: event.locationInWindow)
                let modal = !overlay.sheets.isEmpty || hasModals(overlay)
                return self.apply(self.decide(.overlay, at: point, hitsPanel: inside || self.isOverlayAbove(panel, at: local), modal: modal), source: .overlay, event: event, point: point)
            }
            return event
        }
    }

    private func reportDuckForDictation() {
        guard let overlay, overlay.isVisible, let screen = overlay.screen, bubble.superview != nil, !bubble.isHidden, bubble.alphaValue > 0, let rect = screenRect(of: bubble) else {
            AIDuckDictationReporter.shared.update(self, nil)
            return
        }
        let beak = bubble.duckBeak
        let open = panel != nil || closingPanel != nil || plan != nil
        AIDuckDictationReporter.shared.update(self, AIDuckDictationReporter.State(shown: true, open: open, mouth: CGPoint(x: rect.midX + beak.dx, y: rect.midY + beak.dy), screen: screen.frame, tint: AIFloatingBubbleView.usesDuck ? bubble.duckTint : []))
    }

    static func deliverDuckCue(_ cue: AIDuckDictationReporter.Cue) {
        for assistant in instances.allObjects where assistant.bubble.superview != nil && assistant.panel == nil {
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

    private func screenRect(of view: NSView) -> NSRect? {
        guard let overlay, view.window === overlay else {
            return nil
        }
        return overlay.convertToScreen(view.convert(view.bounds, to: nil))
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
            guard view.subviews.first is LoomMenuSurface else {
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
            AppMenu.closeAll()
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
        return "point=(\(Int(point.x)),\(Int(point.y))) panel=\(text(target.flatMap(screenRect(of:)))) bubble=\(text(screenRect(of: bubble))) ignores=\(overlay?.ignoresMouseEvents ?? true) hit=\(hit) opening=\(isOpening) active=\(NSApp.isActive) key=\(overlay?.isKeyWindow ?? false) popups=\(popupRects().count) above=\(windowsAbove().map { NSStringFromClass(type(of: $0)) })"
    }

    private func shieldPassThrough() {
        guard let overlay, overlay.ignoresMouseEvents, let host, let panel, !AIFloatingScrollPolicy.holding(until: scrollPassUntil, now: CACurrentMediaTime()) else {
            return
        }
        let local = host.convert(overlay.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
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
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.extendScrollPass()
            return event
        }
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] _ in
            self?.extendScrollPass()
        }
    }

    private func extendScrollPass() {
        scrollPassUntil = AIFloatingScrollPolicy.extended(until: scrollPassUntil, now: CACurrentMediaTime())
    }

    private func endScrollPass() {
        scrollPassUntil = nil
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        scrollMonitor = nil
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
        }
        globalScrollMonitor = nil
    }

    static func window(below overlay: NSWindow, at point: NSPoint) -> NSWindow? {
        var number = overlay.windowNumber
        for _ in 0 ..< 8 {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
            guard number > 0, let window = NSApp.window(withWindowNumber: number) else {
                return nil
            }
            if window !== overlay, window.isVisible, !window.ignoresMouseEvents {
                return window
            }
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
        if isOpening {
            rects.append(panel.frame.union(bubbleRect))
        }
        return rects
    }

    private func redispatch(_ event: NSEvent, at point: NSPoint, follow: Bool) {
        guard let overlay, let panel else {
            return
        }
        if !NSApp.isActive {
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
            }
        }
        if !overlay.isKeyWindow {
            overlay.makeKey()
        }
        let location = overlay.convertPoint(fromScreen: point)
        let up: NSEvent.EventType
        switch event.type {
        case .rightMouseDown:
            up = .rightMouseUp
        case .otherMouseDown:
            up = .otherMouseUp
        default:
            up = .leftMouseUp
        }
        let make = { (type: NSEvent.EventType) -> NSEvent? in
            return NSEvent.mouseEvent(with: type, location: location, modifierFlags: event.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: max(1, event.clickCount), pressure: 1)
        }
        guard let down = make(event.type) else {
            return
        }
        forwardingPress = follow
        let release = follow ? nil : make(up)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel else {
                self?.forwardingPress = false
                return
            }
            if down.type == .leftMouseDown {
                self.beginHeaderPress(down, panel: panel)
            }
            overlay.sendEvent(down)
            if let release {
                overlay.sendEvent(release)
            }
        }
    }

    private func forward(_ event: NSEvent, from window: NSWindow, panel: AIFloatingPanelView) {
        guard let overlay else {
            forwardingPress = false
            return
        }
        if event.type == .leftMouseUp {
            forwardingPress = false
        }
        let location = overlay.convertPoint(fromScreen: window.convertPoint(toScreen: event.locationInWindow))
        guard let copy = NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: overlay.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel, self.handleHeaderDrag(copy, panel: panel) != nil else {
                return
            }
            overlay.sendEvent(copy)
        }
    }

    private func swallowRestOfPress() {
        if let swallowMonitor {
            NSEvent.removeMonitor(swallowMonitor)
        }
        swallowMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === self.window || (event.window != nil && event.window === self.overlay) else {
                return event
            }
            if event.type == .leftMouseUp, let monitor = self.swallowMonitor {
                NSEvent.removeMonitor(monitor)
                self.swallowMonitor = nil
            }
            return nil
        }
    }

    private func beginHeaderPress(_ event: NSEvent, panel: AIFloatingPanelView) {
        headerPress = nil
        draggingPanel = false
        guard plan == nil, let host, let point = point(event), panel.frame.contains(point), !isOverlayAbove(panel, at: point) else {
            return
        }
        let header = host.isFlipped ? NSRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width, height: AIFloatingAssistant.headerHeight) : NSRect(x: panel.frame.minX, y: panel.frame.maxY - AIFloatingAssistant.headerHeight, width: panel.frame.width, height: AIFloatingAssistant.headerHeight)
        guard header.contains(point) else {
            return
        }
        let center = physics.target ?? physics.position
        headerPress = (point, panel.frame, center.x > panel.frame.midX, center.y > panel.frame.midY)
    }

    private func handleHeaderDrag(_ event: NSEvent, panel: AIFloatingPanelView) -> NSEvent? {
        guard let press = headerPress, host != nil, let point = point(event) else {
            return event
        }
        let bounds = fullSpace
        if event.type == .leftMouseUp {
            headerPress = nil
            guard draggingPanel else {
                return event
            }
            draggingPanel = false
            physics.target = nil
            physics.velocity = .zero
            savePosition()
            let settled = panelFrame(in: bounds)
            if settled != panel.frame {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    context.allowsImplicitAnimation = true
                    panel.animator().frame = settled
                }
            }
            return nil
        }
        if !draggingPanel, hypot(point.x - press.point.x, point.y - press.point.y) < 4 {
            return event
        }
        draggingPanel = true
        let margin = AIFloatingAssistant.margin
        var frame = press.frame.offsetBy(dx: point.x - press.point.x, dy: point.y - press.point.y)
        frame.origin.x = min(max(frame.minX, bounds.minX + margin), bounds.maxX - margin - frame.width)
        frame.origin.y = min(max(frame.minY, bounds.minY + margin), bounds.maxY - margin - frame.height)
        panel.frame = frame
        let half = AIFloatingBubbleView.size.width / 2
        let center = CGPoint(x: press.right ? frame.maxX - half : frame.minX + half, y: press.top ? frame.maxY - half : frame.minY + half)
        physics = AIFloatingPhysics(position: center)
        apply()
        return nil
    }

    private func beginResize(_ event: NSEvent, panel: AIFloatingPanelView) -> Bool {
        resizePress = nil
        guard plan == nil, let host, let point = point(event), !isOverlayAbove(panel, at: point) else {
            return false
        }
        let edges = AIFloatingPanelResize.edges(at: point, in: panel.frame, flipped: host.isFlipped)
        guard !edges.isEmpty else {
            return false
        }
        headerPress = nil
        draggingPanel = false
        let center = physics.target ?? physics.position
        resizePress = (point, panel.frame, edges, center.x > panel.frame.midX, center.y > panel.frame.midY)
        AIFloatingPanelResize.cursor(for: edges).set()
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
        panel.frame = frame
        let half = AIFloatingBubbleView.size.width / 2
        physics = AIFloatingPhysics(position: CGPoint(x: press.right ? frame.maxX - half : frame.minX + half, y: press.top ? frame.maxY - half : frame.minY + half))
        apply()
        AIFloatingPanelResize.cursor(for: press.edges).set()
        return nil
    }

    private func finishResize(_ panel: AIFloatingPanelView?) {
        resizePress = nil
        guard let panel, host != nil else {
            return
        }
        AIFloatingPanelResize.storedSize = panel.frame.size
        physics.target = nil
        physics.velocity = .zero
        savePosition()
        let settled = panelFrame(in: fullSpace)
        if settled != panel.frame {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.allowsImplicitAnimation = true
                panel.animator().frame = settled
            }
        }
        panel.window?.invalidateCursorRects(for: panel)
    }

    private func isOverlayAbove(_ panel: NSView, at point: NSPoint) -> Bool {
        guard let host, let index = host.subviews.firstIndex(of: panel), let hit = host.hitTest(point) else {
            return false
        }
        return host.subviews[(index + 1)...].contains { $0 !== bubble && hit.isDescendant(of: $0) }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        if let outsideMonitor {
            NSEvent.removeMonitor(outsideMonitor)
        }
        outsideMonitor = nil
        if let moveMonitor {
            NSEvent.removeMonitor(moveMonitor)
        }
        moveMonitor = nil
        if let globalMoveMonitor {
            NSEvent.removeMonitor(globalMoveMonitor)
        }
        globalMoveMonitor = nil
        forwardingPress = false
    }

    public func close(animated: Bool) {
        close(animated: animated, reason: "requested")
    }

    private func close(animated: Bool, reason: String, at point: NSPoint? = nil) {
        defer { reportDuckForDictation() }
        if panel != nil {
            Logger.shared.log("AIAssistant", "floating close: \(reason) \(clickState(at: point ?? NSEvent.mouseLocation))")
        }
        removeMonitor()
        resizePress = nil
        guard let panel else {
            if !animated {
                finishClose()
            }
            return
        }
        if let overlay {
            panel.sheets.closeSheets(in: overlay)
        }
        self.panel = nil
        closingPanel = panel
        contents?.screenContext = nil
        contents?.floatingWindow = nil
        chat?.viewWillDisappear(animated)
        if let overlay {
            if overlay.firstResponder.map({ ($0 as? NSView)?.isDescendant(of: panel) ?? false }) ?? false {
                overlay.makeFirstResponder(nil)
            }
            overlay._canBecomeKey = false
            overlay._canBecomeMain = false
            let previous = previousApp
            previousApp = nil
            let host = window.flatMap { $0.isVisible && !$0.isMiniaturized ? $0 : nil }
            if overlay.isMainWindow, let host {
                host.makeMain()
            }
            if overlay.isKeyWindow, let previous, !previous.isTerminated, previous != NSRunningApplication.current {
                overlay.resignKey()
                if #available(macOS 14.0, *) {
                    previous.activate(from: NSRunningApplication.current, options: [])
                } else {
                    previous.activate(options: [])
                }
            } else if overlay.isKeyWindow, let host {
                host.makeKey()
            }
        }
        if animated {
            morph(panel, opening: false)
        } else {
            finishClose()
        }
    }
}
