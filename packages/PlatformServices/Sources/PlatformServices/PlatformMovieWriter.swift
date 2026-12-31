import Foundation

public final class PlatformMovieCancellation: Equatable {
    public let isCancelled: () -> Bool

    public init(_ isCancelled: @escaping () -> Bool) { self.isCancelled = isCancelled }

    public static func == (first: PlatformMovieCancellation, second: PlatformMovieCancellation) -> Bool { first === second }
}

public struct PlatformMovieFormat: Equatable {
    public let width: Int
    public let height: Int
    public let look: PlatformVideoFrame.Look
    public let soundRate: Int?
    public let videoKilobits: Int?
    public let audioKilobits: Int?
    public let soundChannels: Int
    public let expectedSeconds: Double?
    public let keyFrameInterval: Int
    public let cancellation: PlatformMovieCancellation?

    public init(width: Int, height: Int, look: PlatformVideoFrame.Look, soundRate: Int? = nil, videoKilobits: Int? = nil, audioKilobits: Int? = nil, soundChannels: Int = 1, expectedSeconds: Double? = nil, keyFrameInterval: Int = 60,
                cancellation: PlatformMovieCancellation? = nil) {
        (self.width, self.height, self.look, self.soundRate, self.cancellation) = (width, height, look, soundRate, cancellation)
        (self.videoKilobits, self.audioKilobits, self.soundChannels, self.expectedSeconds, self.keyFrameInterval) = (videoKilobits, audioKilobits, soundChannels, expectedSeconds, keyFrameInterval)
    }

    public init(_ frame: PlatformVideoFrame, soundRate: Int? = nil) {
        self.init(width: frame.width, height: frame.height, look: frame.look, soundRate: soundRate)
    }

    public func fits(_ frame: PlatformVideoFrame) -> Bool {
        (width, height) == (frame.width, frame.height) && look == frame.look
    }
}

public enum PlatformMovieAnswer {
    case written, skipped, failed
}

public protocol PlatformMovieWriter: AnyObject {
    func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer
    func append(sound: [UInt8]) -> PlatformMovieAnswer
    func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void)
    func cancel()
}
