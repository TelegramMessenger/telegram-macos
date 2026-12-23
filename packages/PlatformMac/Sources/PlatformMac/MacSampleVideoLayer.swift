import AVFoundation
import CoreMedia
import PlatformServices

final class MacSampleVideoLayer: PlatformSampleVideoLayer {
    private let layer: AVSampleBufferDisplayLayer

    init(_ layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    var clock: AnyObject? {
        get { layer.controlTimebase }
        set { layer.controlTimebase = newValue.map { $0 as! CMTimebase } }
    }

    var clockSeconds: Double {
        layer.controlTimebase.map { CMTimebaseGetTime($0).seconds } ?? 0
    }

    var gravity: PlatformSampleGravity {
        get {
            switch layer.videoGravity {
            case .resizeAspect: return .resizeAspect
            case .resizeAspectFill: return .resizeAspectFill
            default: return .resize
            }
        }
        set {
            switch newValue {
            case .resize: layer.videoGravity = .resize
            case .resizeAspect: layer.videoGravity = .resizeAspect
            case .resizeAspectFill: layer.videoGravity = .resizeAspectFill
            }
        }
    }

    var preventsCapture: Bool {
        get {
            if #available(macOS 10.15, *) {
                return layer.preventsCapture
            }
            return false
        }
        set {
            if #available(macOS 10.15, *) {
                layer.preventsCapture = newValue
            }
        }
    }

    var hasFailed: Bool { layer.status == .failed }
    var isReady: Bool { layer.isReadyForMoreMediaData }

    func requestFrames(_ ready: @escaping () -> Void) {
        layer.requestMediaDataWhenReady(on: .main, using: ready)
    }

    func stopRequestingFrames() {
        layer.stopRequestingMediaData()
    }

    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool) {
        let sample = sample as! CMSampleBuffer
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as NSArray?,
              let dictionary = attachments.firstObject as? NSMutableDictionary else { return }
        if resetsDecoder {
            for key in [kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding, kCMSampleBufferAttachmentKey_EndsPreviousSampleDuration] {
                CMSetAttachment(sample, key: key, value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate)
            }
        }
        switch display {
        case .normal:
            break
        case .hidden:
            dictionary.setValue(kCFBooleanTrue, forKey: kCMSampleAttachmentKey_DoNotDisplay as String)
        case .immediate:
            dictionary.setValue(kCFBooleanTrue, forKey: kCMSampleAttachmentKey_DisplayImmediately as String)
            dictionary.setValue(kCFBooleanTrue, forKey: kCMSampleBufferAttachmentKey_EndsPreviousSampleDuration as String)
        }
    }

    func enqueue(_ sample: AnyObject) {
        layer.enqueue(sample as! CMSampleBuffer)
    }

    func flush() {
        layer.flush()
    }

    func removeImage() {
        layer.flushAndRemoveImage()
    }
}
