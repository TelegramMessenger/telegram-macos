import Foundation

public struct PlatformWindowBounds: Equatable {
    public let left: Double
    public let top: Double
    public let right: Double
    public let bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    init(_ rect: CGRect) {
        self.init(left: rect.origin.x, top: rect.origin.y, right: NSMaxX(rect), bottom: NSMaxY(rect))
    }

    public var width: Double { max(0, right - left) }
    public var height: Double { max(0, bottom - top) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(x: Double, y: Double) -> Bool {
        x >= left && x < right && y >= top && y < bottom
    }

    public func intersection(_ other: PlatformWindowBounds) -> PlatformWindowBounds {
        PlatformWindowBounds(left: max(left, other.left), top: max(top, other.top),
                             right: min(right, other.right), bottom: min(bottom, other.bottom))
    }

    public static func screenIndex(for window: PlatformWindowBounds, in screens: [PlatformWindowBounds]) -> Int? {
        screenIndex(for: window, in: screens, bounds: { $0 })
    }

    package static func screenIndex<Screen>(for window: PlatformWindowBounds, in screens: [Screen], bounds: (Screen) -> PlatformWindowBounds) -> Int? {
        guard !window.isEmpty else { return screens.firstIndex { bounds($0).contains(x: window.left, y: window.top) } }
        var best: Int?
        var bestArea = 0.0
        for (index, screen) in screens.enumerated() {
            let overlap = bounds(screen).intersection(window)
            let area = overlap.width * overlap.height
            if area > bestArea {
                best = index
                bestArea = area
            }
        }
        return best
    }
}

public struct PlatformWindowInfo: Equatable {
    public let processIdentifier: Int32
    public let layer: Int
    public let ownerName: String?
    public let title: String?
    public let frame: CGRect

    public init(processIdentifier: Int32, layer: Int, ownerName: String?, title: String?, frame: CGRect) {
        (self.processIdentifier, self.layer, self.ownerName, self.title, self.frame) = (processIdentifier, layer, ownerName, title, frame)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.processIdentifier == rhs.processIdentifier && lhs.layer == rhs.layer && lhs.ownerName == rhs.ownerName
            && lhs.title == rhs.title && NSEqualRects(lhs.frame.normalized, rhs.frame.normalized)
    }

    public static func matches(handle: UInt, number: Int) -> Bool {
        number > 0 && handle == UInt(number)
    }

    package static func lookup<Details>(number: Int, read: (UInt) -> Details?, handle: (Details) -> UInt, info: (Details) -> PlatformWindowInfo?) -> PlatformWindowInfo? {
        guard let details = number > 0 ? read(UInt(number)) : nil, matches(handle: handle(details), number: number) else { return nil }
        return info(details)
    }

    public static func make(processIdentifier: Int32, isTopLevel: Bool, isVisible: Bool, isObscured: Bool,
                            isMinimized: Bool, isFloating: Bool, boundsEmpty: Bool,
                            ownerName: String?, title: String?, frame: CGRect?) -> PlatformWindowInfo? {
        guard processIdentifier > 0, isTopLevel, isVisible, !isObscured, !isMinimized, !boundsEmpty, let frame else { return nil }
        return PlatformWindowInfo(processIdentifier: processIdentifier, layer: isFloating ? 3 : 0,
                                  ownerName: nonEmpty(ownerName), title: nonEmpty(title), frame: frame)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }
}

public protocol PlatformWindowInspecting: AnyObject {
    func inspectWindow(number: Int) -> PlatformWindowInfo?
}

public extension PlatformScreens {
    func windowInfo(number: Int) -> PlatformWindowInfo? {
        (self as? PlatformWindowInspecting)?.inspectWindow(number: number)
    }
}
