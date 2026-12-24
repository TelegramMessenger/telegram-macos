import Foundation

public struct PlatformMovieFormat: Equatable {
    public let width: Int
    public let height: Int
    public let look: PlatformVideoFrame.Look
    public let soundRate: Int?
    public var soundChannels = 1
    public var videoBitRate: Int?
    public var soundBitRate: Int?

    public init(_ frame: PlatformVideoFrame, soundRate: Int? = nil) {
        (width, height, look, self.soundRate) = (frame.width, frame.height, frame.look, soundRate)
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
