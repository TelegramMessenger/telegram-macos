import Foundation

public enum PlatformMediaTrack {
    case video
    case audio
}

public enum PlatformMediaDrainResult: Equatable {
    case waiting
    case finished
    case cancelled
    case failed
}

public protocol PlatformMediaSampleReader: AnyObject {
    var frameRate: Double { get }
    var hasAudio: Bool { get }
    var failed: Bool { get }
    func start() -> Bool
    func nextSample(_ track: PlatformMediaTrack) -> AnyObject?
    func cancel()
}

public extension PlatformMediaSampleReader {
    func drain(_ track: PlatformMediaTrack, ready: () -> Bool, cancelled: () -> Bool, append: (AnyObject) -> Bool) -> PlatformMediaDrainResult {
        drain(ready: ready, cancelled: cancelled, next: { nextSample(track) }, append: append)
    }

    func drain<Sample>(ready: () -> Bool, cancelled: () -> Bool, next: () -> Sample?, append: (Sample) -> Bool) -> PlatformMediaDrainResult {
        while !cancelled() {
            if failed { return .failed }
            guard ready() else { return .waiting }
            let sample = next()
            if cancelled() { return .cancelled }
            if failed { return .failed }
            guard let sample else { return .finished }
            guard append(sample) else { return .failed }
        }
        return .cancelled
    }
}
