import Foundation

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
}

public protocol PlatformWindowInspecting: AnyObject {
    func inspectWindow(number: Int) -> PlatformWindowInfo?
}

public extension PlatformScreens {
    func windowInfo(number: Int) -> PlatformWindowInfo? {
        (self as? PlatformWindowInspecting)?.inspectWindow(number: number)
    }
}
