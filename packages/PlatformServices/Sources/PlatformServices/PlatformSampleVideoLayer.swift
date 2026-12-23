import Foundation

public enum PlatformSampleDisplay {
    case normal
    case hidden
    case immediate
}

public enum PlatformSampleGravity {
    case resize
    case resizeAspect
    case resizeAspectFill
}

public protocol PlatformSampleVideoLayer: AnyObject {
    var clock: AnyObject? { get set }
    var clockSeconds: Double { get }
    var gravity: PlatformSampleGravity { get set }
    var preventsCapture: Bool { get set }
    var hasFailed: Bool { get }
    var isReady: Bool { get }
    func requestFrames(_ ready: @escaping () -> Void)
    func stopRequestingFrames()
    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool)
    func enqueue(_ sample: AnyObject)
    func flush()
    func removeImage()
}
