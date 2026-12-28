import Foundation

public enum PlatformSampleDisplay {
    case normal, hidden, immediate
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
    var isReadyForDisplay: Bool { get }
    func observeDisplayReadiness(_ changed: @escaping () -> Void) -> PlatformObservation
    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool)
}
