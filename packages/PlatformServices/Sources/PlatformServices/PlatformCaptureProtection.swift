import Foundation

public enum PlatformCaptureTarget {
    case layer(AnyObject, width: Double, height: Double)
    case window(UInt)
}

public protocol PlatformCaptureProtection: AnyObject {
    @discardableResult
    func setProtected(_ enabled: Bool, for target: PlatformCaptureTarget) -> Bool
}

final class UnavailableCaptureProtection: PlatformCaptureProtection {
    func setProtected(_ enabled: Bool, for target: PlatformCaptureTarget) -> Bool { false }
}
