import Foundation

public protocol DesktopApplicationHost: AnyObject {
    func quit()
    func dispatchModalEvent(for window: AnyObject) -> Bool
    func sendAction(named name: String, from sender: AnyObject?) -> Bool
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
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor
}

open class DesktopApplication: PlatformWindowTracking, PlatformWindowListing {
    private let host: DesktopApplicationHost
    private let center: NotificationCenter
    private let eventPrefix: String
    public private(set) var isTerminating = false
    private var modalResults: [Int?] = []
    private lazy var appWindows = DesktopWindows { [unowned self] isAlone in
        let native = isAlone ? host.windows.map(host.windowState) : [], isShown = isRunning && !isHidden
        return DesktopWindows.Surroundings(isActive: isActive, isVisible: isShown && (native.isEmpty || native.contains(where: \.isVisible)),
                                           isMinimized: !native.isEmpty && native.allSatisfy(\.isMinimized))
    }
    public private(set) var isRunning = false
    public private(set) var isActive = false
    public private(set) var isHidden = false
    public weak var delegate: AnyObject?

    public init(host: DesktopApplicationHost, center: NotificationCenter, eventPrefix: String) {
        self.host = host
        self.center = center
        self.eventPrefix = eventPrefix
    }

    open func runLoop() {}
    open func didRun() {}
    open func badgeDidChange() {}
    open func modalSession(for window: AnyObject) -> (step: () -> Void, end: () -> Void) { ({}, {}) }

    public func notification(_ event: PlatformApplicationEvent) -> Notification.Name {
        Notification.Name("\(eventPrefix).Application.\(event)")
    }

    private func post(_ event: PlatformApplicationEvent) {
        center.post(name: notification(event), object: self)
    }

    public func run() {
        guard !isRunning, !isTerminating else { return }
        isRunning = true
        post(.didFinishLaunching)
        if !isTerminating { runLoop() }
        if !isTerminating {
            isTerminating = true
            post(.willTerminate)
        }
        didRun()
        isRunning = false
        isActive = false
        appWindows.refresh()
    }

    public func terminate() {
        guard isRunning, !isTerminating else { return }
        isTerminating = true
        post(.willTerminate)
        host.quit()
    }

    private var updating = false
    private var pending: (active: Bool, hidden: Bool)?

    public func update(active: Bool, hidden: Bool) {
        guard isRunning, !isTerminating else { return }
        pending = (active && !hidden, hidden)
        guard !updating else { return }
        applyUpdates()
        appWindows.refresh()
    }

    private func applyUpdates() {
        updating = true
        defer { updating = false }
        while let next = pending, !isTerminating {
            pending = nil
            if isActive && !next.active {
                post(.willResignActive)
                guard !isTerminating else { return }
                isActive = false
                post(.didResignActive)
            }
            if !isTerminating, isHidden != next.hidden {
                isHidden = next.hidden
                post(isHidden ? .didHide : .didUnhide)
            }
            if !isTerminating, next.active && !isActive {
                isActive = true
                post(.didBecomeActive)
            }
        }
    }

    public func screenParametersChanged() {
        if isRunning && !isTerminating { post(.didChangeScreenParameters) }
        appWindows.refresh()
    }

    public func occlusionChanged() {
        if isRunning && !isTerminating { post(.didChangeOcclusionState) }
        appWindows.refresh()
    }

    @discardableResult public func runModal(for window: AnyObject) -> Int {
        guard isRunning, !isTerminating, host.windows.contains(where: { $0 === window }) else { return -1 }
        let index = modalResults.count
        modalResults.append(nil)
        let session = modalSession(for: window)
        while !isTerminating, modalResults[index] == nil, host.windows.contains(where: { $0 === window }) {
            session.step()
            guard host.dispatchModalEvent(for: window) else { break }
        }
        let result = modalResults.removeLast() ?? -1001
        session.end()
        return result
    }

    public func stopModal(code: Int?) {
        guard let index = modalResults.indices.last, modalResults[index] == nil else { return }
        modalResults[index] = code ?? -1000
    }

    public func abortModal() { stopModal(code: -1001) }

    public var isVisible: Bool {
        !isHidden && host.windows.contains { host.windowState($0).isVisible }
    }
    package var nativeKeyWindow: AnyObject? { host.windows.first { host.windowState($0).isKey } }
    public var keyWindow: AnyObject? { appWindows.all.isEmpty ? nativeKeyWindow : appWindows.key }
    public func hasWindow(named name: String) -> Bool {
        host.windows.contains { ($0 as? PlatformNamedWindow)?.name == name }
    }

    private func appWindow(_ window: AnyObject) -> PlatformTrackedWindow? {
        host.windows.contains { $0 === window } ? nil : window as? PlatformTrackedWindow
    }

    public func track(_ window: PlatformTrackedWindow, _ change: PlatformWindowChange) { appWindows.track(window, change) }
    public func windowState(_ window: AnyObject) -> PlatformWindowState {
        appWindow(window).map(appWindows.state) ?? host.windowState(window)
    }
    public func windowHit(at point: CGPoint) -> PlatformWindowHit? {
        appWindows.hit(at: point).map { PlatformWindowHit(window: $0, point: $0.convertFromScreen(NSMakeRect(point.x, point.y, 0, 0)).origin) } ?? host.windowHit(at: point)
    }
    public func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        appWindow(window).map { appWindows.observe($0, events, handler) } ?? host.observeWindow(window, events: events, handler: handler)
    }

    public var windows: [AnyObject] { appWindows.all.isEmpty ? host.windows : appWindows.all.map { $0 } }
    public var hasModalWindow: Bool { !modalResults.isEmpty }
    public func window(number: Int) -> PlatformWindow? { appWindows.all.first { $0.windowNumber == number } }
    public func windowNumber(at screenPoint: CGPoint, below number: Int) -> Int { appWindows.hit(at: screenPoint, below: number)?.windowNumber ?? 0 }
    public func windows(above window: PlatformWindow) -> [PlatformWindow] { appWindows.above(window) }
    public func receiver(at screenPoint: CGPoint, below window: PlatformWindow) -> PlatformWindow? { appWindows.hit(at: screenPoint, below: window.windowNumber) }

    public func hide() { host.hide() }
    public func setActivationPolicy(_ policy: PlatformActivationPolicy) { host.setActivationPolicy(policy) }
    @discardableResult public func sendAction(named name: String, from sender: AnyObject?) -> Bool {
        guard !name.isEmpty, !name.utf8.contains(0) else { return false }
        return host.sendAction(named: name, from: sender)
    }
    public var dockBadgeLabel: String? {
        get { host.badge }
        set {
            if host.badge != newValue { host.badge = newValue }
            if !isTerminating { badgeDidChange() }
        }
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
    public final var restartArguments: [String] = []
    open func relaunchAfterExit() throws { try host.relaunchAfterExit() }
    public var deviceModelName: String { host.deviceModelName }
    public func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor {
        host.systemColor(color, appearance: appearance ?? host.effectiveAppearance)
    }
}

package final class DesktopBadgeDelivery<Count: FixedWidthInteger> {
    private final class Attempt {}
    private let send: (Count, @escaping (Bool) -> Void) -> Void
    private var active: Attempt?
    private var delivering = false
    private var applied: Count?
    private var desired: Count = 0

    package init(send: @escaping (Count, @escaping (Bool) -> Void) -> Void) { self.send = send }
    package func set(_ label: String?) { desired = max(0, label.flatMap { Count($0) } ?? 0); flush() }
    package func invalidate() { (active, applied) = (nil, nil); flush() }

    package func flush() {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while active == nil && applied != desired {
            let attempt = Attempt(), value = desired
            var isRefused = false
            active = attempt
            send(value) { [weak self] accepted in
                guard let self, self.active === attempt else { return }
                (self.active, self.applied, isRefused) = (nil, accepted ? value : nil, !accepted)
                if self.desired != value { self.flush() }
            }
            if isRefused, desired == value { break }
        }
    }
}
