import Foundation

public protocol PlatformCameraVideoRecorder: AnyObject {
    var hasVideoConnection: Bool { get }
    var onStarted: (() -> Void)? { get set }
    var onFinished: ((URL?, Double) -> Void)? { get set }
    func install(in session: AnyObject, allowsAudio: Bool)
    func record(maximumDuration: Double)
    func stop()
    func cancel()
}
