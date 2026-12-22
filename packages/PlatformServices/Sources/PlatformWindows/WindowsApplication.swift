import Foundation
import PlatformServices

public enum WindowsApplicationSignal: Equatable {
    case stateChanged
    case taskbarButtonCreated
    case sessionEnded

    private static let endSession: UInt32 = 0x0016
    private static let activateApp: UInt32 = 0x001C
    private static let activateFrame: UInt32 = 0x0086

    public static func windowMessage(_ message: UInt32, wParam: UInt64) -> WindowsApplicationSignal? {
        switch message {
        case activateApp, activateFrame:
            return .stateChanged
        case endSession:
            return wParam == 0 ? nil : .sessionEnded
        default:
            return nil
        }
    }
}

public struct WindowsTaskbarFlash: Equatable {
    public static let stop = WindowsTaskbarFlash(flags: 0x0, count: 0)
    public static let brief = WindowsTaskbarFlash(flags: 0x2, count: 3)
    public static let untilForeground = WindowsTaskbarFlash(flags: 0xE, count: 0)

    public let flags: UInt32
    public let count: UInt32
}

public protocol WindowsApplicationHost: AnyObject {
    var windowsFrontToBack: [AnyObject] { get }
    var lastKeyWindow: AnyObject? { get }
    var isInForeground: Bool { get }
    var isRightToLeft: Bool { get }
    var icon: PlatformApplicationIcon? { get set }
    func observe(_ handler: @escaping (WindowsApplicationSignal) -> Void) -> PlatformObservation
    func run(_ started: @escaping () -> Void)
    func dispatchNextEvent() -> Bool
    func quit()
    func isShown(_ window: AnyObject) -> Bool
    func show(_ window: AnyObject)
    func hide(_ window: AnyObject)
    func enable(_ window: AnyObject)
    func disable(_ window: AnyObject) -> Bool
    func bringToFront(_ window: AnyObject)
    func flash(_ window: AnyObject, _ flash: WindowsTaskbarFlash)
    func setBadge(_ label: String?)
    func setActivationPolicy(_ policy: PlatformActivationPolicy)
    func makeStatusItem() -> PlatformStatusItem?
    func sendAction(named name: String, from sender: AnyObject?) -> Bool
    func windowState(_ window: AnyObject) -> PlatformWindowState
    func windowHit(at point: CGPoint) -> PlatformWindowHit?
    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation
}

public final class WindowsApplication: PlatformApplication, PlatformWindowListing {
    private final class ModalSession {
        let window: AnyObject
        let previousWindow: AnyObject?
        var result: Int?
        var hasEnded = false

        init(_ window: AnyObject, previousWindow: AnyObject?) {
            self.window = window
            self.previousWindow = previousWindow
        }
    }

    private struct HiddenWindow {
        weak var window: AnyObject?
    }

    private static let stopped = -1000
    private static let aborted = -1001

    private let host: WindowsApplicationHost
    private let appearance: WindowsAppearanceCenter
    private let center: NotificationCenter
    private var observations: [PlatformObservation] = []
    private var sessions: [ModalSession] = []
    private var disabledWindows: [AnyObject] = []
    private var hiddenWindows: [HiddenWindow]?
    private var hasVanished = false
    private var wasVisible = false
    private var isUpdating = false
    private var isTerminating = false
    private var attentionRequests = 0
    private weak var flashingWindow: AnyObject?

    public private(set) var isRunning = false
    public private(set) var isActive = false
    public private(set) var isHidden = false
    public weak var delegate: AnyObject?

    public init(
        host: WindowsApplicationHost,
        appearance: WindowsAppearanceCenter,
        screens: WindowsScreens,
        center: NotificationCenter = .default
    ) {
        self.host = host
        self.appearance = appearance
        self.center = center
        observations = [
            host.observe { [weak self] signal in self?.receive(signal) },
            screens.observeParameters { [weak self] in self?.post(.didChangeScreenParameters) },
        ]
    }

    deinit { observations.forEach { $0.cancel() } }

    public func notification(_ event: PlatformApplicationEvent) -> Notification.Name {
        Notification.Name("PlatformWindows.Application.\(event)")
    }

    public func run() {
        guard !isRunning, !isTerminating else { return }
        host.run { [weak self] in
            guard let self, !self.isRunning, !self.isTerminating else { return }
            self.isRunning = true
            self.post(.didFinishLaunching)
            self.settle()
        }
        finish()
        isRunning = false
        isActive = false
    }

    public func terminate() {
        guard !isTerminating else { return }
        finish()
        host.quit()
    }

    private func finish() {
        guard !isTerminating else { return }
        isTerminating = true
        center.post(name: notification(.willTerminate), object: self)
    }

    private func post(_ event: PlatformApplicationEvent) {
        guard isRunning, !isTerminating else { return }
        center.post(name: notification(event), object: self)
    }

    private func receive(_ signal: WindowsApplicationSignal) {
        switch signal {
        case .stateChanged:
            if host.isInForeground { stopFlashing() }
            settle()
        case .taskbarButtonCreated:
            if dockBadgeLabel != nil { host.setBadge(dockBadgeLabel) }
        case .sessionEnded:
            terminate()
        }
    }

    private func update(_ change: () -> Void) {
        guard !isUpdating else { return change() }
        isUpdating = true
        change()
        isUpdating = false
        settle()
    }

    private func settle() {
        guard isRunning, !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        while !isTerminating {
            if hiddenWindows != nil {
                if !windows.contains(where: host.isShown) {
                    hasVanished = true
                } else if hasVanished {
                    showHiddenWindows()
                }
            }
            let active = host.isInForeground && !hasVanished
            if isActive, !active {
                post(.willResignActive)
                isActive = false
                post(.didResignActive)
            } else if isHidden != hasVanished {
                isHidden = hasVanished
                post(isHidden ? .didHide : .didUnhide)
            } else if wasVisible != isVisible {
                wasVisible.toggle()
                post(.didChangeOcclusionState)
            } else if isActive != active {
                isActive = active
                post(.didBecomeActive)
            } else {
                return
            }
        }
    }

    public var windows: [AnyObject] { host.windowsFrontToBack }
    public var keyWindow: AnyObject? { windows.first { host.windowState($0).isKey } }
    public var isVisible: Bool { !isHidden && windows.contains { host.windowState($0).isVisible } }

    public func hasWindow(named name: String) -> Bool {
        windows.contains { ($0 as? PlatformNamedWindow)?.name == name }
    }

    public func windowState(_ window: AnyObject) -> PlatformWindowState { host.windowState(window) }
    public func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit? { host.windowHit(at: screenPoint) }

    public func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        host.observeWindow(window, events, handler)
    }

    private func isOpen(_ window: AnyObject) -> Bool {
        windows.contains { $0 === window }
    }

    private func isWaitingToReturn(_ window: AnyObject) -> Bool {
        hiddenWindows?.contains { $0.window === window } == true
    }

    private var modalWindow: AnyObject? { sessions.last { !$0.hasEnded }?.window }

    private func frontWindow(excluding excluded: AnyObject? = nil) -> AnyObject? {
        if let modalWindow, modalWindow !== excluded { return modalWindow }
        let candidates = windows.filter { $0 !== excluded && (host.isShown($0) || isWaitingToReturn($0)) }
        let lastKeyWindow = host.lastKeyWindow
        return candidates.first { $0 === lastKeyWindow }
            ?? candidates.first { !host.windowState($0).isMinimized }
            ?? candidates.first
    }

    public func activate(ignoringOtherApps: Bool) {
        guard !isTerminating else { return }
        update {
            let window = frontWindow()
            showHiddenWindows()
            if let window { host.bringToFront(window) }
        }
    }

    public func activateCooperatively() { activate(ignoringOtherApps: false) }

    public func hide() {
        guard hiddenWindows == nil, !isTerminating else { return }
        let shown = windows.filter(host.isShown)
        let lastKeyWindow = host.lastKeyWindow
        update {
            hiddenWindows = shown.map { HiddenWindow(window: $0) }
            shown.filter { $0 !== lastKeyWindow }.forEach(host.hide)
            shown.filter { $0 === lastKeyWindow }.forEach(host.hide)
        }
    }

    private func showHiddenWindows() {
        guard hiddenWindows != nil else { return }
        let returning = windows.filter(isWaitingToReturn)
        hiddenWindows = nil
        hasVanished = false
        returning.reversed().forEach(host.show)
    }

    public func setActivationPolicy(_ policy: PlatformActivationPolicy) { host.setActivationPolicy(policy) }

    @discardableResult
    public func runModal(for window: AnyObject) -> Int {
        guard !isTerminating, isOpen(window) else { return -1 }
        let session = ModalSession(window, previousWindow: frontWindow(excluding: window))
        let closing = host.observeWindow(window, [.close]) { [weak self] _ in self?.end(session) }
        sessions.append(session)
        update {
            updateDisabledWindows()
            showHiddenWindows()
            host.show(window)
            host.bringToFront(window)
        }
        while !isTerminating, session.result == nil, !session.hasEnded, isOpen(window) {
            if !host.dispatchNextEvent() { terminate() }
        }
        closing.cancel()
        end(session)
        sessions.removeLast()
        return session.result ?? Self.aborted
    }

    private func end(_ session: ModalSession) {
        guard !session.hasEnded else { return }
        session.hasEnded = true
        update {
            updateDisabledWindows()
            guard host.isInForeground, let window = session.previousWindow,
                  host.isShown(window), !host.windowState(window).isMinimized else { return }
            host.bringToFront(window)
        }
    }

    public func stopModal(code: Int?) {
        guard let session = sessions.last, session.result == nil else { return }
        session.result = code ?? Self.stopped
    }

    public func abortModal() { stopModal(code: Self.aborted) }

    private func updateDisabledWindows() {
        let modal = modalWindow
        for window in windows {
            let index = disabledWindows.firstIndex { $0 === window }
            if let modal, window !== modal {
                if index == nil, host.disable(window) { disabledWindows.append(window) }
            } else if let index {
                disabledWindows.remove(at: index)
                host.enable(window)
            }
        }
        if modal == nil { disabledWindows = [] }
    }

    @discardableResult
    public func sendAction(named name: String, from sender: AnyObject?) -> Bool {
        host.sendAction(named: name, from: sender)
    }

    @discardableResult
    public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        guard !host.isInForeground, let window = frontWindow(), host.isShown(window) else { return 0 }
        flashingWindow = window
        host.flash(window, request == .critical ? .untilForeground : .brief)
        attentionRequests += 1
        return attentionRequests
    }

    private func stopFlashing() {
        guard let window = flashingWindow else { return }
        flashingWindow = nil
        if isOpen(window) { host.flash(window, .stop) }
    }

    public var dockBadgeLabel: String? {
        didSet {
            if dockBadgeLabel != oldValue { host.setBadge(dockBadgeLabel) }
        }
    }

    public var icon: PlatformApplicationIcon? {
        get { host.icon }
        set { host.icon = newValue }
    }

    public func makeStatusItem() -> PlatformStatusItem? { host.makeStatusItem() }
    public var isRightToLeft: Bool { host.isRightToLeft }
    public var effectiveAppearance: PlatformAppearance { appearance.effectiveAppearance }
    public var accentColor: PlatformDeviceRGBA? { appearance.accentColor }

    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        appearance.observeAppearance(handler)
    }
}
