import Foundation

public protocol PlatformFrameSurface: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var bytesPerRow: Int { get }
    var allocationSize: Int { get }
    var pixelFormat: UInt32 { get }
    var bytesPerElement: Int { get }
    var planeCount: Int { get }
    var isInUse: Bool { get }
    func removeAllAttachments()
    func setWidgetSRGB()
    func copyBytes(offset: Int, count: Int) -> Data?
    func zeroBytes() -> Bool
    func synchronize() -> Bool
}

public extension PlatformFrameSurface {
    var isInUse: Bool { false }
    func copyBytes(offset: Int, count: Int) -> Data? { nil }
    func zeroBytes() -> Bool { false }
    func synchronize() -> Bool { false }
}
