import Foundation
import CoreMedia
import MediaDecodeTransport
import BoundedMemory
@_exported import MediaDecodeValidation

public protocol MediaDecodeInputSource: AnyObject {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

extension MediaDecodeLimits {
    public static func pixelBuffer(_ surface: IOSurface) -> CVPixelBuffer? {
        guard validDimensions(width: surface.width, height: surface.height), surface.allocationSize > 0, surface.allocationSize <= maximumSurfaceBytes else { return nil }
        switch surface.pixelFormat {
        case kCVPixelFormatType_32BGRA:
            guard surface.planeCount == 0, surface.bytesPerElement == 4, surface.elementWidth == 1, surface.elementHeight == 1,
                  validPlane(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bytesPerElement: 4, offset: 0, allocationSize: surface.allocationSize) else { return nil }
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, 0x76306138, 0x78343230, 0x78663230:
            let alpha = surface.pixelFormat == 0x76306138
            let elementBytes = surface.pixelFormat == 0x78343230 || surface.pixelFormat == 0x78663230 ? 2 : 1
            guard surface.planeCount == (alpha ? 3 : 2) else { return nil }
            var planes: [MediaDecodePlane] = []
            for index in 0 ..< surface.planeCount {
                guard surface.elementWidthOfPlane(at: index) == 1, surface.elementHeightOfPlane(at: index) == 1,
                      let offset = Int(exactly: MDSurfacePlaneOffset(surface, index)) else { return nil }
                planes.append(MediaDecodePlane(width: surface.widthOfPlane(at: index), height: surface.heightOfPlane(at: index), bytesPerRow: surface.bytesPerRowOfPlane(at: index), bytesPerElement: surface.bytesPerElementOfPlane(at: index), offset: offset))
            }
            guard validPlanes(planes, width: surface.width, height: surface.height, alpha: alpha, bytesPerSample: elementBytes, allocationSize: surface.allocationSize) else { return nil }
        default:
            return nil
        }
        IOSurfaceRemoveAllValues(surface)
        return SurfaceBytes.pixelBuffer(surface)
    }
}

extension MediaDecodeInfo {
    public var duration: CMTime {
        CMTime(value: durationValue, timescale: durationTimescale)
    }

    public var displayTransform: CGAffineTransform {
        guard let matrix = displayMatrix else { return CGAffineTransform(rotationAngle: rotationRadians) }
        return CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: matrix.tx, ty: matrix.ty)
    }
}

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

    public init(_ sample: CMSampleBuffer) {
        let position = CMSampleBufferGetPresentationTimeStamp(sample)
        let duration = CMSampleBufferGetDuration(sample)
        self.position = MediaDecodeTimestamp(position)
        self.duration = MediaDecodeTimestamp(duration)
        self.endSeconds = position.seconds + duration.seconds
    }
}

public enum MediaDecodeStreamState {
    case ready, recovering, failed(MediaDecodeError)
}

public struct MediaDecodeVideoFrame {
    public let pixelBuffer: CVPixelBuffer
    public let pts: CMTime
    public let duration: CMTime

    public init(pixelBuffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {
        self.pixelBuffer = pixelBuffer
        self.pts = pts
        self.duration = duration
    }

    public var presentationTimestamp: MediaDecodeTimestamp? { MediaDecodeTimestamp(pts) }

    public func displaySample(pixelBuffer: CVPixelBuffer, offset: MediaDecodeTimestamp) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
        let presentation = CMTimeAdd(pts, offset.coreMediaTime)
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: presentation, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

public struct MediaDecodeAudioFrame {
    public let data: Data
    public let sampleCount: Int
    public let sampleRate: Int
    public let channels: Int
    public let pts: CMTime
    public let duration: CMTime

    public init(data: Data, sampleCount: Int, sampleRate: Int, channels: Int, pts: CMTime, duration: CMTime) {
        self.data = data; self.sampleCount = sampleCount; self.sampleRate = sampleRate; self.channels = channels
        self.pts = pts; self.duration = duration
    }
}

public struct MediaDecodeAudioRecord {
    public let data: Data
    public let pts: CMTime
    public let sampleCount: Int

    public init(data: Data, pts: CMTime, sampleCount: Int) {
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
                                  pts: CMTime(value: packet.ptsValue, timescale: packet.ptsTimescale),
                                  duration: CMTime(value: Int64(packet.sampleCount), timescale: Int32(sampleRate)))
        }
    }
}

extension MediaDecodeAudioReadBuffer where Frame == MediaDecodeAudioFrame, Position == CMTime {
    convenience init() {
        self.init(position: .zero) { CMTimeAdd($0.pts, $0.duration) }
    }
}

public enum MediaDecodeOutput {
    case video(MediaDecodeVideoFrame)
    case audio(MediaDecodeAudioFrame)
}
