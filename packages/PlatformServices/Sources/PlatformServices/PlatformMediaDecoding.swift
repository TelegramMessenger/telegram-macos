import Foundation

public struct PlatformMediaContents {
    public static let helperBytes = 432 << 20

    public struct Picture {
        public let start: PlatformVideoTime
        public let duration: PlatformVideoTime
        public let size: CGSize
        public let transform: AffineTransform
        public let frameRate: Double
        public let exportBytes: Int

        public init(start: PlatformVideoTime, duration: PlatformVideoTime, size: CGSize, transform: AffineTransform = AffineTransform(), frameRate: Double, exportBytes: Int = 0) {
            (self.start, self.duration, self.size, self.transform, self.frameRate, self.exportBytes) = (start, duration, size, transform, frameRate, exportBytes)
        }
    }

    public struct Sound {
        public let start: PlatformVideoTime
        public let duration: PlatformVideoTime
        public let sampleRate: Int
        public let channels: Int
        public let isAAC: Bool

        public init?(start: PlatformVideoTime, duration: PlatformVideoTime, sampleRate: Int, channels: Int, isAAC: Bool = false) {
            guard (8000 ... 192_000).contains(sampleRate), (1 ... 2).contains(channels) else { return nil }
            (self.start, self.duration, self.sampleRate, self.channels, self.isAAC) = (start, duration, sampleRate, channels, isAAC)
        }
    }

    public let duration: PlatformVideoTime
    public let picture: Picture?
    public let sounds: [Sound]
    public let unreadableSounds: [PlatformMediaRange]
    public let title: String?
    public let locationStrings: [String]

    public init(duration: PlatformVideoTime, picture: Picture?, sounds: [Sound] = [], title: String? = nil, locationStrings: [String] = [], unreadableSounds: [PlatformMediaRange] = []) {
        self.unreadableSounds = unreadableSounds
        (self.duration, self.picture, self.sounds, self.title, self.locationStrings) = (duration, picture, sounds, title, locationStrings)
    }
}

public struct PlatformMediaPicture {
    public let frame: PlatformVideoFrame
    public let time: PlatformVideoTime

    public init(frame: PlatformVideoFrame, time: PlatformVideoTime) { (self.frame, self.time) = (frame, time) }
}

public struct PlatformMediaSound {
    public let samples: [Float]
    public let time: PlatformVideoTime

    public init(samples: [Float], time: PlatformVideoTime) { (self.samples, self.time) = (samples, time) }
}

public enum PlatformMediaRead<Value> {
    case next(Value), ended, failed
}

public protocol PlatformMediaPictureReader: AnyObject {
    func seek(to time: PlatformVideoTime) -> Bool
    func read() -> PlatformMediaRead<PlatformMediaPicture>
    func read(notBefore time: PlatformVideoTime) -> PlatformMediaRead<PlatformMediaPicture>
}

public extension PlatformMediaPictureReader {
    func read(notBefore time: PlatformVideoTime) -> PlatformMediaRead<PlatformMediaPicture> {
        while true {
            let result = read()
            guard case let .next(picture) = result, picture.time.seconds < time.seconds else { return result }
        }
    }
}

public protocol PlatformMediaSoundReader: AnyObject {
    func seek(to time: PlatformVideoTime) -> Bool
    func read() -> PlatformMediaRead<PlatformMediaSound>
}

public protocol PlatformMediaDecoding: AnyObject {
    func contents(of url: URL) -> PlatformMediaContents?
    func openPictures(of url: URL) -> PlatformMediaPictureReader?
    func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader?
    func exporting(to size: CGSize, isCancelled: @escaping () -> Bool) -> PlatformMediaDecoding
}

public extension PlatformMediaDecoding {
    func exporting(to _: CGSize, isCancelled _: @escaping () -> Bool) -> PlatformMediaDecoding { self }
}
