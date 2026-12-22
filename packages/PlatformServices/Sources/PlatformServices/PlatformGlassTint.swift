import Foundation

public protocol PlatformGlassTint {
    func blendedRGBA(from: UInt32, to: UInt32, fraction: CGFloat, alpha: CGFloat) -> UInt32
}

public extension PlatformGlassFactory {
    func tintRGBA(from: UInt32, to: UInt32, fraction: CGFloat, alpha: CGFloat) -> UInt32? {
        (self as? PlatformGlassTint)?.blendedRGBA(from: from, to: to, fraction: fraction, alpha: alpha)
    }
}
