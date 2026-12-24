import CoreMedia
import Foundation
import PlatformServices
import VideoToolbox

private final class MacVideoBuffer: PlatformVideoBuffer {
    let pixels: CVPixelBuffer
    let time: CMTime
    var presentationTime: Double { time.seconds }

    init(pixels: CVPixelBuffer, time: CMTime) {
        self.pixels = pixels
        self.time = time
    }
}

final class MacH264Encoder: PlatformH264Encoder {
    private let session: VTCompressionSession
    private let timescale: Int32

    init?(configuration: PlatformH264EncoderConfiguration) {
        guard configuration.width > 0, configuration.height > 0, configuration.timescale > 0,
              let width = Int32(exactly: configuration.width), let height = Int32(exactly: configuration.height) else { return nil }
        let source: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var created: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: width, height: height, codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                                         imageBufferAttributes: source as CFDictionary, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                         compressionSessionOut: &created) == noErr, let created else { return nil }
        let properties: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanFalse),
            (kVTCompressionPropertyKey_ExpectedFrameRate, configuration.frameRate as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, configuration.keyFrameInterval as CFNumber),
            (kVTCompressionPropertyKey_AverageBitRate, configuration.bitRate as CFNumber),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel),
            (kVTCompressionPropertyKey_H264EntropyMode, kVTH264EntropyMode_CABAC)
        ]
        for (key, value) in properties { VTSessionSetProperty(created, key: key, value: value) }
        VTCompressionSessionPrepareToEncodeFrames(created)
        session = created
        timescale = configuration.timescale
    }

    deinit { invalidate() }

    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return nil }
        return MacVideoBuffer(pixels: pixels, time: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
        guard let buffer = buffer as? MacVideoBuffer else { return false }
        let timescale = timescale
        return VTCompressionSessionEncodeFrame(session, imageBuffer: buffer.pixels, presentationTimeStamp: buffer.time, duration: .invalid,
                                               frameProperties: nil, infoFlagsOut: nil, outputHandler: { status, _, sample in
            completion(status == noErr ? MacH264Encoder.output(of: sample, timescale: timescale) : .failed)
        }) == noErr
    }

    func finish() { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }

    func invalidate() { VTCompressionSessionInvalidate(session) }

    private static func output(of sample: CMSampleBuffer?, timescale: Int32) -> PlatformH264Output {
        guard let sample, let block = CMSampleBufferGetDataBuffer(sample) else { return .dropped }
        let length = CMBlockBufferGetDataLength(block)
        var bytes = [UInt8](repeating: 0, count: length)
        guard length > 0, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &bytes) == noErr else { return .failed }
        let atoms = CMSampleBufferGetFormatDescription(sample).flatMap {
            CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let duration = CMSampleBufferGetDuration(sample)
        func ticks(_ time: CMTime) -> Int64 { CMTimeConvertScale(time, timescale: timescale, method: .roundHalfAwayFromZero).value }
        return .frame(PlatformH264Frame(
            data: Data(bytes),
            decoderConfiguration: atoms?["avcC"] as? Data,
            presentationTime: ticks(CMSampleBufferGetPresentationTimeStamp(sample)),
            duration: duration.isValid ? ticks(duration) : nil,
            isKeyFrame: attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        ))
    }
}
