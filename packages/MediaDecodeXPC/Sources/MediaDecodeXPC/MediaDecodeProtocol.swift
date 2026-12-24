import Foundation
import PlatformServices
#if !LOOM_PORTABLE && os(macOS)
import PlatformMediaMac
#else
import LoomGeometry
#endif
@_exported import MediaDecodeValidation

public protocol MediaDecodeInputSource: AnyObject {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

#if !LOOM_PORTABLE && os(macOS)
extension MediaDecodeLimits {
    public static func pixelBuffer(_ surface: MacMediaSurface) -> MacMediaPixelBuffer? {
        MacMediaFrames.pixelBuffer(surface)
    }
}
#endif

extension MediaDecodeInfo {
    public var duration: MediaTime {
        MediaTime(value: durationValue, timescale: durationTimescale)
    }

    public var displayTransform: CGAffineTransform {
        guard let matrix = displayMatrix else { return CGAffineTransform(rotationAngle: rotationRadians) }
        return CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: matrix.tx, ty: matrix.ty)
    }
}

extension MediaTime {
    var platformTime: PlatformMediaTime {
        if isNumeric { return PlatformMediaTime(value: value, timescale: timescale) }
        if seconds == .infinity { return PlatformMediaTime(value: 0, timescale: 0, flags: PlatformMediaTime.validFlag | PlatformMediaTime.positiveInfinityFlag) }
        if seconds == -.infinity { return PlatformMediaTime(value: 0, timescale: 0, flags: PlatformMediaTime.validFlag | PlatformMediaTime.negativeInfinityFlag) }
        return .invalid
    }

    init(_ time: PlatformMediaTime) {
        if time.isNumeric {
            self.init(value: time.value, timescale: time.timescale)
        } else if time.isValid && (time.flags & PlatformMediaTime.positiveInfinityFlag) != 0 {
            self = .positiveInfinity
        } else if time.isValid && (time.flags & PlatformMediaTime.negativeInfinityFlag) != 0 {
            self.init(seconds: -.infinity, preferredTimescale: 1)
        } else {
            self = .invalid
        }
    }
}

extension MediaDecodeTimestamp {
    public init?(_ time: MediaTime) {
        guard time.isNumeric else { return nil }
        self.init(value: time.value, timescale: time.timescale)
    }

    init?(_ time: PlatformMediaTime) {
        guard time.isNumeric else { return nil }
        self.init(value: time.value, timescale: time.timescale, epoch: time.epoch)
    }

    var mediaTime: MediaTime { MediaTime(value: value, timescale: timescale) }
    var platformTime: PlatformMediaTime { PlatformMediaTime(value: value, timescale: timescale, epoch: epoch) }

    public func adding(_ time: Self) -> Self? {
        let sum = mediaTime + time.mediaTime
        guard sum.isNumeric else { return nil }
        return Self(value: sum.value, timescale: sum.timescale, epoch: epoch + time.epoch)
    }
}

public extension MediaDecodeAudioFrame {
    var presentationTimeSeconds: Double { pts.seconds }

    var endTimeSeconds: Double { (pts + MediaTime(value: Int64(sampleCount), timescale: Int32(clamping: sampleRate))).seconds }

    func presentationSampleIndex(rate: Int32) -> Int64? {
        guard pts.isNumeric, rate > 0, pts.value != Int64.min else { return nil }
        let (scaled, overflow) = pts.value.multipliedReportingOverflow(by: Int64(rate)), scale = Int64(pts.timescale)
        guard !overflow else { return Int64(exactly: (pts.seconds * Double(rate)).rounded(.awayFromZero)) }
        return scaled / scale + (scaled % scale == 0 ? 0 : scaled.signum())
    }
}

public extension MediaDecodeInfo {
    var durationSeconds: Double { duration.seconds }
}

#if !LOOM_PORTABLE && os(macOS)
public struct MediaDecodeVideoSampleTiming {
    public let position: MediaDecodeTimestamp?
    public let duration: MediaDecodeTimestamp?
    public let endSeconds: Double

    public static func times(of sample: AnyObject) -> (position: MediaTime, duration: MediaTime)? {
        guard let timing = (Platform.current as? PlatformVideoSamples)?.videoSampleTiming(of: sample, as: PlatformMediaTime.self) else { return nil }
        return (MediaTime(timing.position), MediaTime(timing.duration))
    }

    public init(_ sample: AnyObject) {
        let timing = (Platform.current as? PlatformVideoSamples)?.videoSampleTiming(of: sample, as: PlatformMediaTime.self)
        position = timing.flatMap { MediaDecodeTimestamp($0.position) }
        duration = timing.flatMap { MediaDecodeTimestamp($0.duration) }
        endSeconds = timing.map { $0.position.seconds + $0.duration.seconds } ?? .nan
    }
}

extension MediaDecodeVideoFrame {
    public var presentationTimestamp: MediaDecodeTimestamp? { MediaDecodeTimestamp(pts) }

    public func displaySample<Sample: AnyObject>(pixelBuffer: AnyObject, offset: MediaDecodeTimestamp) -> Sample? {
        let samples = Platform.current as? PlatformVideoSamples
        return samples?.makeVideoSample(pixelBuffer: pixelBuffer, position: pts.platformTime, duration: duration.platformTime, offset: offset.platformTime, as: Sample.self)
    }
}

public extension MediaDecodeAudioFrame {
    func playbackSample<Sample: AnyObject>() -> Sample? {
        let samples = Platform.current as? PlatformAudioSamples
        return samples?.makeAudioSample(pcm: data, sampleCount: sampleCount, position: pts.platformTime, as: Sample.self)
    }
}
#endif

public enum MediaDecodeStreamState {
    case ready, recovering, failed(MediaDecodeError)
}

public struct MediaDecodeVideoFrame {
    public let pixelBuffer: MediaPixelBuffer
    public let pts: MediaTime
    public let duration: MediaTime

    public init(pixelBuffer: MediaPixelBuffer, pts: MediaTime, duration: MediaTime) {
        self.pixelBuffer = pixelBuffer
        self.pts = pts
        self.duration = duration
    }
}

public struct MediaDecodeAudioFrame {
    public let data: Data
    public let sampleCount: Int
    public let sampleRate: Int
    public let channels: Int
    public let pts: MediaTime
    public let duration: MediaTime

    public init(data: Data, sampleCount: Int, sampleRate: Int, channels: Int, pts: MediaTime, duration: MediaTime) {
        self.data = data; self.sampleCount = sampleCount; self.sampleRate = sampleRate; self.channels = channels
        self.pts = pts; self.duration = duration
    }
}

public struct MediaDecodeAudioRecord {
    public let data: Data
    public let pts: MediaTime
    public let sampleCount: Int

    public init(data: Data, pts: MediaTime, sampleCount: Int) {
        self.data = data; self.pts = pts; self.sampleCount = sampleCount
    }
}

extension MediaDecodeAudioBatch {
    public static func encode(_ records: [MediaDecodeAudioRecord], channels: Int) -> Data? {
        let packets = records.lazy.map { record in
            Packet(data: record.data, sampleCount: record.sampleCount, ptsValue: record.pts.value,
                   ptsTimescale: record.pts.isNumeric ? record.pts.timescale : 0)
        }
        return encodePackets(packets, channels: channels)
    }

    public static func decode(_ data: Data, count: Int, sampleRate: Int, channels: Int) -> [MediaDecodeAudioFrame]? {
        decode(data, count: count, sampleRate: sampleRate, channels: channels) { packet in
            MediaDecodeAudioFrame(data: packet.data, sampleCount: packet.sampleCount, sampleRate: sampleRate, channels: channels,
                                  pts: MediaTime(value: packet.ptsValue, timescale: packet.ptsTimescale),
                                  duration: MediaTime(value: Int64(packet.sampleCount), timescale: Int32(sampleRate)))
        }
    }
}

extension MediaDecodeAudioReadBuffer where Frame == MediaDecodeAudioFrame, Position == MediaTime {
    convenience init() {
        self.init(position: .zero) { $0.pts + $0.duration }
    }
}

public enum MediaDecodeOutput {
    case video(MediaDecodeVideoFrame)
    case audio(MediaDecodeAudioFrame)
}
