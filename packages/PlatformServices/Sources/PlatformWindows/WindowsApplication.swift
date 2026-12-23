import Foundation
import PlatformServices

public enum WindowsTaskbarFlash: Equatable {
    case times(Int)
    case untilForeground

    static let brief = WindowsTaskbarFlash.times(3)
}

public protocol WindowsApplicationHost: AnyObject {
    func run(_ application: WindowsApplication)
    func quit()
    func dispatchModalEvent(for window: AnyObject) -> Bool
    @discardableResult func setEnabled(_ enabled: Bool, for window: AnyObject) -> Bool
    func focus(_ window: AnyObject)
    func lastUsed(of windows: [AnyObject]) -> AnyObject?
    func sendAction(named name: String, from sender: AnyObject?) -> Bool
    func activate(force: Bool) -> Bool
    func flashTaskbar(_ flash: WindowsTaskbarFlash)
    func hide()
    func setActivationPolicy(_ policy: PlatformActivationPolicy)
    var badge: String? { get set }
    var icon: PlatformApplicationIcon? { get set }
    func makeStatusItem() -> PlatformStatusItem?
    var isRightToLeft: Bool { get }
    var effectiveAppearance: PlatformAppearance { get }
    var accentColor: PlatformDeviceRGBA? { get }
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation
    var windows: [AnyObject] { get }
    func windowState(_ window: AnyObject) -> PlatformWindowState
    func windowHit(at point: CGPoint) -> PlatformWindowHit?
    func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation
    func competingWindow(excluding window: AnyObject?) -> PlatformWindow?
    func relaunchAfterExit() throws
    var deviceModelName: String { get }
    func keepDisplayAwake(reason: String) -> PlatformObservation?
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor
}

public final class WindowsApplication: PlatformApplication {
    private let host: WindowsApplicationHost
    private let center: NotificationCenter
    private var terminating = false
    private var modalResults: [Int?] = []
    private var attentionRequests = 0
    public private(set) var isRunning = false
    public private(set) var isActive = false
    public private(set) var isHidden = false
    public weak var delegate: AnyObject?

    public init(host: WindowsApplicationHost, center: NotificationCenter = .default) {
        self.host = host
        self.center = center
    }

    public func notification(_ event: PlatformApplicationEvent) -> Notification.Name {
        Notification.Name("PlatformWindows.Application.\(event)")
    }

    private func post(_ event: PlatformApplicationEvent) {
        center.post(name: notification(event), object: self)
    }

    public func run() {
        guard !isRunning, !terminating else { return }
        isRunning = true
        post(.didFinishLaunching)
        if !terminating { host.run(self) }
        if !terminating {
            terminating = true
            post(.willTerminate)
        }
        isRunning = false
        isActive = false
    }

    public func terminate() {
        guard isRunning, !terminating else { return }
        terminating = true
        post(.willTerminate)
        host.quit()
    }

    public func sessionWillEnd() { terminate() }

    private var updating = false
    private var pending: (active: Bool, hidden: Bool)?

    public func update(active: Bool, hidden: Bool) {
        guard isRunning, !terminating else { return }
        pending = (active && !hidden, hidden)
        guard !updating else { return }
        updating = true
        defer { updating = false }
        while let next = pending, !terminating {
            pending = nil
            if isActive && !next.active {
                post(.willResignActive)
                guard !terminating else { return }
                isActive = false
                post(.didResignActive)
            }
            if !terminating, isHidden != next.hidden {
                isHidden = next.hidden
                post(isHidden ? .didHide : .didUnhide)
            }
            if !terminating, next.active && !isActive {
                isActive = true
                post(.didBecomeActive)
            }
        }
    }

    public func screenParametersChanged() { if isRunning && !terminating { post(.didChangeScreenParameters) } }
    public func occlusionChanged() { if isRunning && !terminating { post(.didChangeOcclusionState) } }

    @discardableResult public func runModal(for window: AnyObject) -> Int {
        guard isRunning, !terminating, host.windows.contains(where: { $0 === window }) else { return -1 }
        let index = modalResults.count
        modalResults.append(nil)
        let wasDisabled = host.setEnabled(true, for: window)
        host.focus(window)
        var disabled: [AnyObject] = []
        var wasInFront = host.windowState(window).isKey
        let observation = host.observeWindow(window, events: [.focus]) { [host] _ in
            let state = host.windowState(window)
            if state.isOrderedIn { wasInFront = state.isKey }
        }
        while !terminating, modalResults[index] == nil, host.windows.contains(where: { $0 === window }) {
            disabled += host.windows.filter { $0 !== window && host.setEnabled(false, for: $0) }
            if let key = keyWindow, key !== window { host.focus(window) }
            guard host.dispatchModalEvent(for: window) else { break }
        }
        observation.cancel()
        let result = modalResults.removeLast() ?? -1001
        disabled.forEach { host.setEnabled(true, for: $0) }
        if wasDisabled { host.setEnabled(false, for: window) }
        let state = host.windowState(window)
        let lostFocus = wasInFront && !state.isOrderedIn && keyWindow == nil
        if !terminating, state.isKey || lostFocus { returnFocus(to: disabled) }
        return result
    }

    private func returnFocus(to windows: [AnyObject]) {
        let visible = windows.filter {
            let state = host.windowState($0)
            return state.isOrderedIn && !state.isMinimized
        }
        if let window = host.lastUsed(of: visible) { host.focus(window) }
    }

    public func stopModal(code: Int?) {
        guard let index = modalResults.indices.last, modalResults[index] == nil else { return }
        modalResults[index] = code ?? -1000
    }

    public func abortModal() { stopModal(code: -1001) }

    public var isVisible: Bool {
        !isHidden && host.windows.contains { host.windowState($0).isVisible }
    }
    public var keyWindow: AnyObject? { host.windows.first { host.windowState($0).isKey } }
    public func hasWindow(named name: String) -> Bool {
        host.windows.contains { ($0 as? PlatformNamedWindow)?.name == name }
    }
    public func windowState(_ window: AnyObject) -> PlatformWindowState { host.windowState(window) }
    public func windowHit(at point: CGPoint) -> PlatformWindowHit? { host.windowHit(at: point) }
    public func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        host.observeWindow(window, events: events, handler: handler)
    }

    public func activate(ignoringOtherApps: Bool) { bringToFront(force: ignoringOtherApps) }
    public func activateCooperatively() { bringToFront(force: false) }
    private func bringToFront(force: Bool) {
        if !host.activate(force: force) { host.flashTaskbar(.brief) }
    }
    public func hide() { host.hide() }
    public func setActivationPolicy(_ policy: PlatformActivationPolicy) { host.setActivationPolicy(policy) }
    @discardableResult public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        guard !isActive else { return 0 }
        host.flashTaskbar(request == .critical ? .untilForeground : .brief)
        attentionRequests += 1
        return attentionRequests
    }
    @discardableResult public func sendAction(named name: String, from sender: AnyObject?) -> Bool {
        guard !name.isEmpty, !name.utf8.contains(0) else { return false }
        return host.sendAction(named: name, from: sender)
    }
    public var dockBadgeLabel: String? {
        get { host.badge }
        set { if host.badge != newValue { host.badge = newValue } }
    }
    public var icon: PlatformApplicationIcon? {
        get { host.icon }
        set { host.icon = newValue }
    }
    public func makeStatusItem() -> PlatformStatusItem? { host.makeStatusItem() }
    public var isRightToLeft: Bool { host.isRightToLeft }
    public var effectiveAppearance: PlatformAppearance { host.effectiveAppearance }
    public var accentColor: PlatformDeviceRGBA? { host.accentColor }
    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { host.observeAppearance(handler) }
    public func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { host.competingWindow(excluding: window) }
    public func relaunchAfterExit() throws { try host.relaunchAfterExit() }
    public var deviceModelName: String { host.deviceModelName }
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { host.keepDisplayAwake(reason: reason) }
    public func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor {
        host.systemColor(color, appearance: appearance ?? host.effectiveAppearance)
    }
}
