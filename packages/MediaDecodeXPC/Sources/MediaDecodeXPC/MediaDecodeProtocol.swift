#if canImport(CoreMedia)
import CoreMedia
#endif
import Foundation
@_exported import MediaDecodeValidation
import PlatformServices

public protocol MediaDecodeInputSource: AnyObject {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

extension MediaDecodeInfo {
    public var duration: MediaTime {
        MediaTime(value: durationValue, timescale: durationTimescale)
    }
}

#if canImport(CoreVideo)
extension MediaDecodeTimestamp {
    public init?(_ time: CMTime) {
        guard time.isNumeric else { return nil }
        self.init(value: time.value, timescale: time.timescale, epoch: time.epoch)
    }

    fileprivate var coreMediaTime: CMTime { CMTime(value: value, timescale: timescale, flags: .valid, epoch: epoch) }

    public func adding(_ time: Self) -> Self? {
        Self(CMTimeAdd(coreMediaTime, time.coreMediaTime))
    }
}

extension MediaDecodeStream {
    public func seek(toTimestamp time: MediaDecodeTimestamp?, completion: @escaping (Bool) -> Void) {
        seek(to: time?.coreMediaTime ?? .invalid, completion: completion)
    }
}

public struct MediaDecodeVideoSampleTiming {
    public let position: MediaDecodeTimestamp?
    public let duration: MediaDecodeTimestamp?
    public let endSeconds: Double

    public static func times(of sample: AnyObject) -> (position: MediaTime, duration: MediaTime)? {
        (Platform.current as? PlatformVideoSamples)?.videoSampleTiming(of: sample, as: CMTime.self)
    }

    public init(_ sample: AnyObject) {
        let timing = Self.times(of: sample)
        position = timing.flatMap { MediaDecodeTimestamp($0.position) }
        duration = timing.flatMap { MediaDecodeTimestamp($0.duration) }
        endSeconds = timing.map { $0.position.seconds + $0.duration.seconds } ?? .nan
    }
}

extension MediaDecodeVideoFrame {
    public var presentationTimestamp: MediaDecodeTimestamp? { MediaDecodeTimestamp(pts) }

    public func displaySample<Sample: AnyObject>(pixelBuffer: AnyObject, offset: MediaDecodeTimestamp) -> Sample? {
        let samples = Platform.current as? PlatformVideoSamples
        return samples?.makeVideoSample(pixelBuffer: pixelBuffer, position: pts, duration: duration, offset: offset.coreMediaTime, as: Sample.self)
    }
}
#endif

public enum MediaDecodeStreamState {
    case ready, recovering, failed(MediaDecodeError)
}

public struct MediaDecodeVideoFrame {
    public let pixels: PlatformVideoPixels
    public let pts: MediaTime
    public let duration: MediaTime

    public init(pixels: PlatformVideoPixels, pts: MediaTime, duration: MediaTime) {
        self.pixels = pixels
        self.pts = pts
        self.duration = duration
    }

    public func image(info: MediaDecodeInfo, maximumSize: CGSize, allowUpscaling: Bool = false) -> PlatformImage? {
        MediaDecodeFrames.image(pixels, info: info, maximumSize: maximumSize, allowUpscaling: allowUpscaling)
    }
}

public struct MediaDecodeFirstFrame {
    public let image: PlatformImage
    public let sourceSize: CGSize

    public static func validatedSourceSize(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 131072, size.height <= 131072 else { return nil }
        return size
    }
}

#if canImport(CoreVideo)
public typealias MediaDecodeSampleBuffer = CMSampleBuffer

public extension MediaDecodeAudioFrame {
    func playbackSample<Sample: AnyObject>() -> Sample? {
        let samples = Platform.current as? PlatformAudioSamples
        return samples?.makeAudioSample(pcm: data, sampleCount: sampleCount, position: pts, as: Sample.self)
    }
}
#endif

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
