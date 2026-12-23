import AVFoundation
import CoreVideo
import PlatformServices

final class MacCaptureProtection: PlatformCaptureProtection {
    func setProtected(_ enabled: Bool, for target: PlatformCaptureTarget) -> Bool {
        guard #available(macOS 10.15, *), case let .layer(object, width, height) = target,
              let layer = object as? CALayer else {
            return false
        }
        if !enabled {
            if layer.mask is MaskLayer {
                layer.mask = nil
            }
            return true
        }

        let frame = CGRect(origin: .zero, size: CGSize(width: width, height: height))
        if let mask = layer.mask as? MaskLayer {
            if mask.bounds != frame {
                mask.bounds = frame
            }
        } else if layer.mask == nil, let sample = Self.opaqueSample {
            let mask = MaskLayer()
            mask.preventsCapture = true
            mask.videoGravity = .resize
            mask.actions = Dictionary(uniqueKeysWithValues: ["bounds", "position", "contents", "sublayers", "onOrderIn", "onOrderOut"].map { ($0, NSNull()) })
            mask.anchorPoint = .zero
            mask.position = .zero
            mask.bounds = frame
            layer.mask = mask
            if #available(macOS 14.0, *) {
                mask.sampleBufferRenderer.enqueue(sample)
            } else {
                mask.enqueue(sample)
            }
        } else {
            return false
        }
        return true
    }

    private final class MaskLayer: AVSampleBufferDisplayLayer {}

    private static let opaqueSample: CMSampleBuffer? = {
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
