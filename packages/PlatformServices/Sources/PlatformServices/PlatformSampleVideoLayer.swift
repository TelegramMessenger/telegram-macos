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

public protocol PlatformSampleVideoLayer: PlatformSampleQueue {
    var clock: AnyObject? { get set }
    var clockSeconds: Double { get }
    var gravity: PlatformSampleGravity { get set }
    var preventsCapture: Bool { get set }
    var hasFailed: Bool { get }
    var isMainThreadOnly: Bool { get }
    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool)
    func show(_ sample: AnyObject)
}

public extension PlatformSampleVideoLayer {
    var isMainThreadOnly: Bool { false }
    func show(_ sample: AnyObject) { enqueue(sample) }
}
