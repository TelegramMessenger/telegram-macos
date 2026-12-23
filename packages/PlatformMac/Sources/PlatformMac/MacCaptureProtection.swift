import AppKit
import AVFoundation
import CoreVideo

extension NSView {
    public func protectFromCapture(_ enabled: Bool) {
        guard #available(macOS 10.15, *), let layer else { return }
        guard enabled else {
            if layer.mask is CaptureProtectionLayer { layer.mask = nil }
            return
        }
        let frame = CGRect(origin: .zero, size: bounds.size)
        if let mask = layer.mask as? CaptureProtectionLayer {
            mask.frame = frame
        } else if layer.mask == nil, let sample = CaptureProtectionLayer.opaqueSample {
            let mask = CaptureProtectionLayer()
            mask.preventsCapture = true
            mask.videoGravity = .resize
            mask.actions = Dictionary(uniqueKeysWithValues: ["bounds", "position", "contents", "sublayers", "onOrderIn", "onOrderOut"].map { ($0, NSNull()) })
            mask.frame = frame
            layer.mask = mask
            if #available(macOS 14.0, *) {
                mask.sampleBufferRenderer.enqueue(sample)
            } else {
                mask.enqueue(sample)
            }
        }
    }
}

private final class CaptureProtectionLayer: AVSampleBufferDisplayLayer {
    static let opaqueSample: CMSampleBuffer? = {
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, attributes, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer,
              CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else {
            return nil
        }
        guard let pixels = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            return nil
        }
        memset(pixels, 255, CVPixelBufferGetDataSize(pixelBuffer))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr,
              let format else {
            return nil
        }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
              let attachment = attachments.first else {
            return nil
        }
        attachment[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }()
}
