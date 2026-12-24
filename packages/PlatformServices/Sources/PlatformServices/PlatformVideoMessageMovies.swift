import Foundation

public enum PlatformVideoMessageCaptureSample {
    case video(formatDescription: AnyObject, pixelBuffer: AnyObject, presentationTime: Any, presentationSeconds: Double)
    case audio(formatDescription: AnyObject?, sampleBuffer: AnyObject, audioLevels: [Float])
}

public protocol PlatformVideoMessageCapture: AnyObject {
    var nativeSession: AnyObject { get }
    func start()
    func stopSamples()
    func stopCapture(keepingAlive preview: AnyObject?)
}

public protocol PlatformVideoMessageMovies: AnyObject {
    func audioSettings(bitrate: Int32) -> [String: Any]
    func videoSettings(bitrate: Int32) -> [String: Any]
    func videoSide(for settings: [String: Any]?) -> Int
    func thumbnail(from pixelBuffer: AnyObject) -> PlatformImage?
    func capture(queue: DispatchQueue, receive: @escaping (PlatformVideoMessageCaptureSample) -> Void) -> PlatformVideoMessageCapture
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
