import Foundation

public struct PlatformVideoMessageDecoration {
    public let watermark: PlatformImage
    public let planeFrames: PlatformImage
    public let planeFrameCount: Int

    public init(watermark: PlatformImage, planeFrames: PlatformImage, planeFrameCount: Int) {
        (self.watermark, self.planeFrames, self.planeFrameCount) = (watermark, planeFrames, planeFrameCount)
    }
}

public enum PlatformVideoMessageEvent: Equatable {
    case ready, prepared
    case thumbnail(PlatformImage)
    case level(Float, seconds: Double)
    case ended(seconds: Double)
    case failed(PlatformCameraFailure)
}

public protocol PlatformVideoMessageCapture: AnyObject {
    var side: Int { get }
    var preview: AnyObject { get }
    func start()
    func begin(_ path: String)
    func end()
    func stop()
}

public protocol PlatformVideoMessageMovies: AnyObject {
    func capture(videoKilobits: Int, audioKilobits: Int, on queue: DispatchQueue, decoration: @escaping () -> PlatformVideoMessageDecoration?, notify: @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageCapture
    func join(_ paths: [String], range: Range<Double>?, to path: String, completion: @escaping (Double?) -> Void) -> PlatformObservation
}
