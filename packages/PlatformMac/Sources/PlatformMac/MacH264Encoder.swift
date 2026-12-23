import CoreMedia
import CoreVideo
import Foundation
import PlatformServices
import VideoToolbox

final class MacH264Encoder: PlatformH264Encoder {
    private let lock = NSLock()
    private let timescale: Int32
    private var session: VTCompressionSession?

    init?(configuration: PlatformH264EncoderConfiguration) {
        guard configuration.width > 0, configuration.height > 0, configuration.timescale > 0 else { return nil }
        self.timescale = configuration.timescale
        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: configuration.width,
            kCVPixelBufferHeightKey as String: configuration.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: configuration.width,
            height: configuration.height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: sourceAttributes as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        guard status == noErr, let session = created else { return nil }
        var properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: kCFBooleanFalse as Any,
            kVTCompressionPropertyKey_ExpectedFrameRate: configuration.expectedFrameRate,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: configuration.maxKeyFrameInterval
        ]
        if let averageBitRate = configuration.averageBitRate {
            properties[kVTCompressionPropertyKey_AverageBitRate] = averageBitRate
        }
        if let profileLevel = configuration.profileLevel {
            properties[kVTCompressionPropertyKey_ProfileLevel] = profileLevel
        }
        if let entropyMode = configuration.entropyMode {
            properties[kVTCompressionPropertyKey_H264EntropyMode] = entropyMode
        }
        for (key, value) in properties {
            _ = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.session = session
    }

    deinit {
        invalidate()
    }

    private func currentSession() -> VTCompressionSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func samplePresentationSeconds(of sampleBuffer: AnyObject) -> Double? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time.isNumeric, time.seconds.isFinite else { return nil }
        return time.seconds
    }

    func sampleEndSeconds(of sampleBuffer: AnyObject) -> Double? {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return nil }
        let sample = sampleBuffer as! CMSampleBuffer
        let presentation = CMSampleBufferGetPresentationTimeStamp(sample)
        guard presentation.isNumeric else { return nil }
        let duration = CMSampleBufferGetDuration(sample)
        let end = duration.isNumeric ? presentation + duration : presentation
        guard end.seconds.isFinite else { return nil }
        return end.seconds
    }

    func encode(sampleBuffer: AnyObject, defaultFrameDuration: Double, output: @escaping (PlatformH264EncodeResult) -> Void) -> Bool {
        guard CFGetTypeID(sampleBuffer) == CMSampleBufferGetTypeID() else { return false }
        let sample = sampleBuffer as! CMSampleBuffer
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample), let session = currentSession() else { return false }
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sample)
        let fallbackDuration = defaultFrameDuration.isFinite && defaultFrameDuration > 0
            ? CMTime(seconds: defaultFrameDuration, preferredTimescale: 600000)
            : CMTime(value: 1, timescale: 30)
        let timescale = self.timescale
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: presentationTime,
            duration: .invalid,
            frameProperties: nil,
            infoFlagsOut: nil,
            outputHandler: { status, _, encodedSample in
                guard status == noErr else {
                    output(.failed)
                    return
                }
                guard let encodedSample, let dataBuffer = CMSampleBufferGetDataBuffer(encodedSample) else {
                    output(.dropped)
                    return
                }
                var extradata: Data?
                if let formatDescription = CMSampleBufferGetFormatDescription(encodedSample),
                   let atoms = CMFormatDescriptionGetExtension(formatDescription, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] {
                    extradata = atoms["avcC"] as? Data
                }
                let length = CMBlockBufferGetDataLength(dataBuffer)
                var bytes = [UInt8](repeating: 0, count: length)
                let copyStatus = length > 0 ? CMBlockBufferCopyDataBytes(dataBuffer, atOffset: 0, dataLength: length, destination: &bytes) : -1
                guard copyStatus == noErr else {
                    output(.failed)
                    return
                }
                var isKeyframe = true
                if let attachments = CMSampleBufferGetSampleAttachmentsArray(encodedSample, createIfNecessary: false) as? [[CFString: Any]],
                   let first = attachments.first {
                    isKeyframe = !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
                }
                let ptsTime = CMSampleBufferGetPresentationTimeStamp(encodedSample)
                let rawDtsTime = CMSampleBufferGetDecodeTimeStamp(encodedSample)
                let dtsTime = rawDtsTime.isValid ? rawDtsTime : ptsTime
                let durationTime = CMSampleBufferGetDuration(encodedSample)
                let frame = PlatformH264EncodedFrame(
                    data: Data(bytes),
                    extradata: extradata,
                    pts: CMTimeConvertScale(ptsTime, timescale: timescale, method: .roundHalfAwayFromZero).value,
                    dts: CMTimeConvertScale(dtsTime, timescale: timescale, method: .roundHalfAwayFromZero).value,
                    duration: CMTimeConvertScale(durationTime.isValid ? durationTime : fallbackDuration, timescale: timescale, method: .roundHalfAwayFromZero).value,
                    isKeyframe: isKeyframe
                )
                output(.frame(frame))
            }
        )
        return status == noErr
    }

    func completeFrames() {
        guard let session = currentSession() else { return }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    func invalidate() {
        lock.lock()
        let active = session
        session = nil
        lock.unlock()
        if let active {
            VTCompressionSessionInvalidate(active)
        }
    }
}
