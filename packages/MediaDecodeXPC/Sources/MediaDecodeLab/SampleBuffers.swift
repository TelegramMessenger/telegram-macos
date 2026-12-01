import Foundation
import CoreMedia
import CoreVideo
import AudioToolbox
import MediaDecodeXPC

var mediaLabHasBetaBaseline: Bool {
    #if canImport(MediaLabBeta)
    return true
    #else
    return false
    #endif
}

func mediaLabSample(_ output: MediaDecodeOutput) throws -> CMSampleBuffer {
    var sample: CMSampleBuffer?
    switch output {
    case let .video(frame):
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame.pixelBuffer, formatDescriptionOut: &format) == noErr, let format = format else { throw MediaLabFailure.message("Video format") }
        var timing = CMSampleTimingInfo(duration: frame.duration, presentationTimeStamp: frame.pts, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame.pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { throw MediaLabFailure.message("Video sample") }
    case let .audio(frame):
        var description = frame.format.description(sampleRate: frame.sampleRate, channels: frame.channels)
        var format: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr, let format = format else { throw MediaLabFailure.message("Audio format") }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frame.data.count, flags: 0, blockBufferOut: &block) == noErr, let block = block else { throw MediaLabFailure.message("Audio block") }
        let status = frame.data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frame.sampleCount, presentationTimeStamp: frame.pts, packetDescriptions: nil, sampleBufferOut: &sample) == noErr else { throw MediaLabFailure.message("Audio sample") }
    }
    guard let sample = sample else { throw MediaLabFailure.message("Empty sample") }
    return sample
}

extension MediaLabMeasurement {
    func count(_ sample: CMSampleBuffer) {
        outputs += 1
        if let buffer = CMSampleBufferGetImageBuffer(sample) {
            frames += 1
            width = CVPixelBufferGetWidth(buffer)
            height = CVPixelBufferGetHeight(buffer)
        } else {
            samples += CMSampleBufferGetNumSamples(sample)
        }
    }

    func appendSample(_ sample: CMSampleBuffer) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let duration = CMSampleBufferGetDuration(sample)
        if let buffer = CMSampleBufferGetImageBuffer(sample) {
            appendVideo(buffer, pts: pts, duration: duration)
        } else if let block = CMSampleBufferGetDataBuffer(sample), let format = CMSampleBufferGetFormatDescription(sample), let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            let status = data.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            guard status == noErr else { error = "Unchanged beta audio copy failed"; return }
            data.withUnsafeBytes { bytes in
                appendAudio(bytes.baseAddress!, count: length, sampleCount: CMSampleBufferGetNumSamples(sample), sampleRate: Int(description.pointee.mSampleRate), channels: Int(description.pointee.mChannelsPerFrame), pts: pts, duration: duration)
            }
        } else {
            error = "Unchanged beta returned an empty sample"
        }
    }
}
