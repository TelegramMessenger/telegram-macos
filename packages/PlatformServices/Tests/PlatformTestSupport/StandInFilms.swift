import Foundation
import PlatformServices

public final class StandInPictures: PlatformMediaPictureReader {
    private let light: (_ index: Int, _ column: Int) -> UInt8
    private var next = 0

    public init(_ light: @escaping (_ index: Int, _ column: Int) -> UInt8) { self.light = light }

    public static func contents(_ width: Int = 32, _ height: Int = 16, exportBytes: Int = 0) -> PlatformMediaContents? {
        guard let start = PlatformVideoTime(ticks: 0, timescale: 10), let length = PlatformVideoTime(ticks: 20, timescale: 10) else { return nil }
        return PlatformMediaContents(duration: length, picture: .init(start: start, duration: length, size: CGSize(width: width, height: height), frameRate: 10, exportBytes: exportBytes))
    }

    public func seek(to time: PlatformVideoTime) -> Bool {
        next = max(0, Int(time.seconds * 10) - 1)
        return true
    }

    public func read() -> PlatformMediaRead<PlatformMediaPicture> {
        guard next < 20 else { return .ended }
        let planes = (0 ..< 32 * 16).map { light(next, $0 % 32) } + [UInt8](repeating: 128, count: 16 * 8 * 2)
        guard let frame = PlatformVideoFrame(width: 32, height: 16, look: PlatformVideoFrame.Look(), planes: planes), let time = PlatformVideoTime(ticks: Int64(next), timescale: 10) else { return .failed }
        next += 1
        return .next(PlatformMediaPicture(frame: frame, time: time))
    }
}

public final class StandInFilms: PlatformFilms, PlatformMediaDecoding {
    public let composed = StandInScreen(), ordinary = StandInScreen()
    public private(set) var players: [StandInScreen] = []
    public var film: (URL) -> PlatformMediaContents? = { _ in nil }
    public var onOpen: (URL) -> PlatformMediaPictureReader? = { _ in nil }
    public var pictureEncoder: (PlatformH264EncoderConfiguration) -> PlatformH264Encoder? = { _ in nil }
    private var films: PortableFilms {
        let encoders = PlatformMovieEncoders(picture: pictureEncoder, sound: { _ in nil }, sample: { _, time in StandInClip.Frame(time.seconds) })
        return PortableFilms(decoder: self, encoders: encoders, makeVideoMedia: { _ in nil }, makeSurface: { self.give(self.composed) })
    }
    public var mediaEditing: PlatformMediaEditing { films.mediaEditing }
    public var makeVideoMedia: (IsolatedBackend) -> PlatformVideoMedia? { films.makeVideoMedia }

    public init() {}
    public func makeMediaPlayer() -> PlatformMediaPlayer { PortableMediaPlayer(surface: give(ordinary), open: { _, _, _, _ in nil }) }
    public func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer { films.makeLoopingVideoPlayer(url: url, range: range) }
    public func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { nil }
    public func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { nil }
    public func contents(of url: URL) -> PlatformMediaContents? { film(url) }
    public func openPictures(of url: URL) -> PlatformMediaPictureReader? { onOpen(url) }
    public func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { nil }

    private func give(_ screen: StandInScreen) -> StandInScreen {
        players.append(screen)
        return screen
    }
}

public final class StandInClip: PlatformMediaSampleReader {
    public final class Frame: PlatformVideoBuffer {
        public let presentationTime: Double
        public init(_ seconds: Double) { presentationTime = seconds }
    }

    public let frameRate: Double
    public let count: Int
    public let hasAudio: Bool
    private let makeFrame: (Double) -> PlatformVideoBuffer
    public var failed = false
    public var onRead: (() -> Void)?
    public private(set) var cancelled = false
    public private(set) var position = 0
    private let oddFrameDelay: Double

    public init(count: Int = 4, frameRate: Double = 25, oddFrameDelay: Double = 0, hasAudio: Bool = false, makeFrame: @escaping (Double) -> PlatformVideoBuffer = Frame.init) {
        (self.count, self.frameRate, self.oddFrameDelay, self.hasAudio, self.makeFrame) = (count, frameRate, oddFrameDelay, hasAudio, makeFrame)
    }

    public func start() -> Bool { !cancelled }
    public func cancel() { cancelled = true }

    public func nextSample(_ track: PlatformMediaTrack) -> AnyObject? {
        guard track == .video, position < count else { return nil }
        let frame = makeFrame(Double(position) / frameRate + (position.isMultiple(of: 2) ? 0 : oddFrameDelay))
        position += 1
        onRead?()
        return frame
    }
}
