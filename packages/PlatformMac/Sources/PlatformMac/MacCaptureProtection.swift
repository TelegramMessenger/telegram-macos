import AVFoundation
import CoreImage
import CoreVideo
import PlatformRasterMac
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
            mask.enqueueVideoSample(sample)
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
              let pixelBuffer else {
            return nil
        }
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        CIContext().render(white, to: pixelBuffer)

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

private extension AVSampleBufferDisplayLayer {
    func enqueueVideoSample(_ sample: CMSampleBuffer) {
        if #available(macOS 14.0, *) {
            sampleBufferRenderer.enqueue(sample)
        } else {
            enqueue(sample)
        }
    }
}

private func videoFrameID(_ buffer: CVPixelBuffer) -> UInt32? {
    guard let surface = CVPixelBufferGetIOSurface(buffer) else { return nil }
    return MacRaster.surfaceID(surface.takeUnretainedValue())
}

func makeMacVideoFrameDisplay<Sample>(for layer: AVSampleBufferDisplayLayer, sample: Sample.Type) -> PlatformVideoFrameDisplay<Sample>? {
    let displayedFrame: () -> (readable: Bool, id: UInt32?) = {
        guard #available(macOS 14.4, *), !layer.preventsCapture else { return (false, nil) }
        return (true, layer.sampleBufferRenderer.displayedPixelBuffer().flatMap(videoFrameID))
    }
    let isReadyForDisplay: () -> Bool = {
        guard #available(macOS 14.4, *) else { return true }
        return layer.isReadyForDisplay
    }
    if sample == CMSampleBuffer.self {
        return PlatformVideoFrameDisplay<CMSampleBuffer>(enqueue: { sample in
            layer.enqueueVideoSample(sample)
            guard #available(macOS 14.4, *) else { return nil }
            return CMSampleBufferGetImageBuffer(sample).flatMap(videoFrameID)
        }, displayedFrame: displayedFrame, isReadyForDisplay: isReadyForDisplay) as? PlatformVideoFrameDisplay<Sample>
    }
    if sample == AnyObject.self {
        return PlatformVideoFrameDisplay<AnyObject>(enqueue: { sample in
            guard let buffer = sampleBuffer(from: sample) else { return nil }
            layer.enqueueVideoSample(buffer)
            guard #available(macOS 14.4, *) else { return nil }
            return CMSampleBufferGetImageBuffer(buffer).flatMap(videoFrameID)
        }, displayedFrame: displayedFrame, isReadyForDisplay: isReadyForDisplay) as? PlatformVideoFrameDisplay<Sample>
    }
    return nil
}

extension MacPlatform {
    public func makeVideoFrameDisplay<Sample>(for display: AnyObject, sample: Sample.Type) -> PlatformVideoFrameDisplay<Sample>? {
        guard let layer = display as? AVSampleBufferDisplayLayer else { return nil }
        return makeMacVideoFrameDisplay(for: layer, sample: sample)
    }
}
