import Foundation

public enum PlatformWindowEvent: CaseIterable { case focus, occlusion, minimization, scale, close }

public struct PlatformWindowHit {
    public let window: AnyObject
    public let point: CGPoint

    public init(window: AnyObject, point: CGPoint) {
        self.window = window
        self.point = point
    }
}

public struct PlatformWindowState: Equatable {
    public var isKey: Bool
    public var isVisible: Bool
    public var isMinimized: Bool
    public var isOrderedIn: Bool
    public var isOnOtherSpace: Bool
    public var isFullScreen: Bool

    public init(isKey: Bool = false, isVisible: Bool = false, isMinimized: Bool = false, isOrderedIn: Bool = false,
                isOnOtherSpace: Bool = false, isFullScreen: Bool = false) {
        self.isKey = isKey
        self.isVisible = isVisible
        self.isMinimized = isMinimized
        self.isOrderedIn = isOrderedIn
        self.isOnOtherSpace = isOnOtherSpace
        self.isFullScreen = isFullScreen
    }
}

public final class PlatformWindowWatch {
    public private(set) weak var window: AnyObject?
    private let events: [PlatformWindowEvent]
    private let changed: (PlatformWindowEvent) -> Void
    private var observation: PlatformObservation?

    public init(_ events: [PlatformWindowEvent], _ changed: @escaping (PlatformWindowEvent) -> Void) {
        self.events = events
        self.changed = changed
    }

    public var state: PlatformWindowState {
        guard let window else { return PlatformWindowState() }
        return Platform.current.application.windowState(window)
    }

    public func watch(_ window: AnyObject?) {
        if window != nil, window === self.window, observation != nil { return }
        observation?.cancel()
        observation = nil
        self.window = window
        guard let window else { return }
        observation = Platform.current.application.observeWindow(window, events) { [weak self] event in self?.changed(event) }
    }
}

public protocol PlatformAppearanceWindow: AnyObject {
    func prepareAppearanceChange(animated: Bool, dark: Bool, bubbled: Bool?) -> (() -> Void)?
    func apply(appearance: PlatformAppearance, background: PlatformColor, titlebar: PlatformColor)
    func layoutAfterAppearanceChange()
}

public protocol PlatformContentWindow: AnyObject {
    func setContentSize(_ size: CGSize)
    func close()
}

public protocol PlatformNamedWindow: AnyObject {
    var name: String { get }
}
