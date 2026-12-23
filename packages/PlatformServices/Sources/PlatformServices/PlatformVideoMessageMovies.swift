import Foundation

public protocol PlatformVideoMessageMovies: AnyObject {
    func audioSettings(bitrate: Int32) -> [String: Any]
    func videoSettings(bitrate: Int32) -> [String: Any]
    func writer(url: URL, callbackQueue: DispatchQueue, notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageWriter
}

public enum PlatformVideoMessageEvent {
    case prepared
    case finished
    case failed(Error?)
}

public protocol PlatformVideoMessageWriter: AnyObject {
    func prepare(videoFormat: AnyObject?, transform: Any, videoSettings: [String: Any]?, audioFormat: AnyObject?, audioSettings: [String: Any]?)
    func append(pixelBuffer: AnyObject, presentationTime: Any)
    func append(audio: AnyObject)
    func finish()
    var duration: TimeInterval { get }
}
