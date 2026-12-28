import AVFoundation
import CoreMedia
import PlatformServices

extension AVLayerVideoGravity {
    init(_ gravity: PlatformSampleGravity) {
        switch gravity {
        case .resize: self = .resize
        case .resizeAspect: self = .resizeAspect
        case .resizeAspectFill: self = .resizeAspectFill
        }
    }
}

final class MacSampleVideoLayer: PlatformSampleVideoLayer {
    private let layer: AVSampleBufferDisplayLayer

    init(_ layer: AVSampleBufferDisplayLayer) { self.layer = layer }

    var clock: AnyObject? {
        get { layer.controlTimebase }
        set { layer.controlTimebase = newValue.map { $0 as! CMTimebase } }
    }

    var clockSeconds: Double { layer.controlTimebase.map { CMTimebaseGetTime($0).seconds } ?? 0 }

    var gravity: PlatformSampleGravity {
        get {
            switch layer.videoGravity {
            case .resizeAspect: return .resizeAspect
            case .resizeAspectFill: return .resizeAspectFill
            default: return .resize
            }
        }
        set { layer.videoGravity = AVLayerVideoGravity(newValue) }
    }

    var preventsCapture: Bool {
        get {
            if #available(macOS 10.15, *) { return layer.preventsCapture }
            return false
        }
        set { if #available(macOS 10.15, *) { layer.preventsCapture = newValue } }
    }

    var hasFailed: Bool { layer.status == .failed }
    var isReadyForMoreMediaData: Bool { layer.isReadyForMoreMediaData }
    var isReadyForDisplay: Bool {
        if #available(macOS 14.4, *) { return layer.isReadyForDisplay }
        return layer.status == .rendering
    }

    func observeDisplayReadiness(_ changed: @escaping () -> Void) -> PlatformObservation {
        guard #available(macOS 14.4, *) else {
            let observation = layer.observe(\.status) { _, _ in DispatchQueue.main.async(execute: changed) }
            return PlatformBlockObservation { observation.invalidate() }
        }
        let center = NotificationCenter.default
        let token = center.addObserver(forName: .AVSampleBufferDisplayLayerReadyForDisplayDidChange, object: layer, queue: .main) { _ in changed() }
        return PlatformBlockObservation { center.removeObserver(token) }
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        layer.requestMediaDataWhenReady(on: queue, using: block)
    }

    func stopRequestingMediaData() { layer.stopRequestingMediaData() }

    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool) {
        guard let sample = sampleBuffer(from: sample),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as NSArray?,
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
        guard let buffer = sampleBuffer(from: sample) else { return }
        layer.enqueue(buffer)
    }

    func flush() { layer.flush() }
    func flushAndRemoveImage() { layer.flushAndRemoveImage() }
}
