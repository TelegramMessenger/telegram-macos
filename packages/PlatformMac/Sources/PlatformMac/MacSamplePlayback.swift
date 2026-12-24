import AVFoundation
import CoreMedia
import Foundation
import PlatformServices

func sampleBuffer(from object: AnyObject) -> CMSampleBuffer? {
    guard CFGetTypeID(object) == CMSampleBufferGetTypeID() else { return nil }
    return (object as! CMSampleBuffer)
}

private final class MacVideoSampleQueue: PlatformSampleQueue {
    let layer: AVSampleBufferDisplayLayer

    init(layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    var isReadyForMoreMediaData: Bool {
        if #available(macOS 14.0, *) {
            return layer.sampleBufferRenderer.isReadyForMoreMediaData
        } else {
            return layer.isReadyForMoreMediaData
        }
    }

    func enqueue(_ sample: AnyObject) {
        guard let buffer = sampleBuffer(from: sample) else { return }
        if #available(macOS 14.0, *) {
            layer.sampleBufferRenderer.enqueue(buffer)
        } else {
            layer.enqueue(buffer)
        }
    }

    func flush() {
        if #available(macOS 14.0, *) {
            layer.sampleBufferRenderer.flush()
        } else {
            layer.flush()
        }
    }

    func flushAndRemoveImage() {
        layer.flushAndRemoveImage()
    }

    func stopRequestingMediaData() {
        if #available(macOS 14.0, *) {
            layer.sampleBufferRenderer.stopRequestingMediaData()
        } else {
            layer.stopRequestingMediaData()
        }
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        if #available(macOS 14.0, *) {
            layer.sampleBufferRenderer.requestMediaDataWhenReady(on: queue, using: block)
        } else {
            layer.requestMediaDataWhenReady(on: queue, using: block)
        }
    }
}

private final class MacAudioSampleQueue: PlatformAudioSampleQueue {
    let renderer: AVSampleBufferAudioRenderer

    init(renderer: AVSampleBufferAudioRenderer) {
        self.renderer = renderer
    }

    var isReadyForMoreMediaData: Bool {
        renderer.isReadyForMoreMediaData
    }

    var isMuted: Bool {
        get { renderer.isMuted }
        set { renderer.isMuted = newValue }
    }

    var volume: Float {
        get { renderer.volume }
        set { renderer.volume = newValue }
    }

    func enqueue(_ sample: AnyObject) {
        guard let buffer = sampleBuffer(from: sample) else { return }
        renderer.enqueue(buffer)
    }

    func flush() {
        renderer.flush()
    }

    func flushAndRemoveImage() {
        renderer.flush()
    }

    func stopRequestingMediaData() {
        renderer.stopRequestingMediaData()
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        renderer.requestMediaDataWhenReady(on: queue, using: block)
    }
}

final class MacSampleSynchronizer: PlatformSampleSynchronizer {
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let videoLayer: AVSampleBufferDisplayLayer
    private let videoQueueImpl: MacVideoSampleQueue
    private var audioRenderers: [AVSampleBufferAudioRenderer] = []

    let seekFrameDisplay: PlatformVideoFrameDisplay<AnyObject>?

    var videoQueue: any PlatformSampleQueue {
        videoQueueImpl
    }

    var rate: Float {
        synchronizer.rate
    }

    var currentTimeSeconds: Double {
        let time: CMTime
        if #available(macOS 10.14, *) {
            time = synchronizer.currentTime()
        } else {
            time = CMTimebaseGetTime(synchronizer.timebase)
        }
        let seconds = time.seconds
        return seconds.isFinite ? seconds : 0.0
    }

    init(videoDisplay: AnyObject?) {
        let layer = (videoDisplay as? AVSampleBufferDisplayLayer) ?? AVSampleBufferDisplayLayer()
        self.videoLayer = layer
        self.videoQueueImpl = MacVideoSampleQueue(layer: layer)
        self.seekFrameDisplay = makeMacVideoFrameDisplay(for: layer, sample: AnyObject.self)
        synchronizer.setRate(0.0, time: CMTime(seconds: 0.0, preferredTimescale: 44000))
        if #available(macOS 14.0, *) {
            synchronizer.addRenderer(layer.sampleBufferRenderer)
        } else {
            synchronizer.addRenderer(layer)
        }
    }

    deinit {
        videoQueueImpl.stopRequestingMediaData()
        for renderer in audioRenderers {
            renderer.stopRequestingMediaData()
        }
        let layer = videoLayer
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            _ = layer.masksToBounds
        }
    }

    func setRate(_ rate: Float, atSeconds seconds: Double?) {
        if let seconds {
            synchronizer.setRate(rate, time: CMTimeMakeWithSeconds(seconds, preferredTimescale: 44000))
        } else {
            synchronizer.setRate(rate, time: .invalid)
        }
    }

    func attachAudio(muted: Bool, volume: Float) -> (any PlatformAudioSampleQueue)? {
        let renderer = AVSampleBufferAudioRenderer()
        renderer.isMuted = muted
        renderer.volume = volume
        synchronizer.addRenderer(renderer)
        audioRenderers.append(renderer)
        return MacAudioSampleQueue(renderer: renderer)
    }

    func detachAudio(_ audio: any PlatformAudioSampleQueue) {
        guard let macAudio = audio as? MacAudioSampleQueue else { return }
        macAudio.stopRequestingMediaData()
        synchronizer.removeRenderer(macAudio.renderer, at: .invalid)
        audioRenderers.removeAll { $0 === macAudio.renderer }
    }

    func shutdown() {
        synchronizer.setRate(0.0, time: .invalid)
        videoQueueImpl.stopRequestingMediaData()
        for renderer in audioRenderers {
            renderer.stopRequestingMediaData()
        }
    }
}

final class MacAudioSampleNormalizer: PlatformAudioSampleNormalizer {
    private struct TimingState {
        var sampleRate: CMTimeScale
        var anchorPts: CMTime
        var nextSampleOffset: Int64
    }

    private var state: TimingState?

    func reset() {
        state = nil
    }

    func normalize(_ sample: AnyObject) -> AnyObject {
        guard let sampleBuffer = sampleBuffer(from: sample) else {
            state = nil
            return sample
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let sampleCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard pts.seconds.isFinite, sampleCount > 0,
              let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            state = nil
            return sampleBuffer
        }

        let sampleRateValue = streamDescription.pointee.mSampleRate
        let roundedSampleRate = sampleRateValue.rounded()
        guard sampleRateValue.isFinite, roundedSampleRate > 0.0, roundedSampleRate <= Double(Int32.max),
              abs(sampleRateValue - roundedSampleRate) < 0.001 else {
            state = nil
            return sampleBuffer
        }
        let sampleRate = CMTimeScale(roundedSampleRate)
        let sampleCountValue = Int64(sampleCount)

        guard var currentState = state, currentState.sampleRate == sampleRate else {
            state = TimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
            return sampleBuffer
        }

        let expectedPts = CMTimeAdd(currentState.anchorPts, CMTime(value: currentState.nextSampleOffset, timescale: currentState.sampleRate))
        let inputDelta = CMTimeSubtract(pts, expectedPts).seconds
        guard inputDelta.isFinite, abs(inputDelta) <= 2.0 / 1000.0 else {
            state = TimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
            return sampleBuffer
        }

        let normalizedSampleBuffer: CMSampleBuffer
        if CMTimeCompare(pts, expectedPts) == 0 {
            normalizedSampleBuffer = sampleBuffer
        } else {
            let timeOffset = CMTimeSubtract(expectedPts, pts)
            guard let updatedSampleBuffer = shiftedSampleBuffer(sampleBuffer, by: timeOffset) else {
                state = TimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
                return sampleBuffer
            }
            normalizedSampleBuffer = updatedSampleBuffer
        }

        let (nextSampleOffset, overflow) = currentState.nextSampleOffset.addingReportingOverflow(sampleCountValue)
        if overflow {
            state = TimingState(sampleRate: sampleRate, anchorPts: pts, nextSampleOffset: sampleCountValue)
        } else {
            currentState.nextSampleOffset = nextSampleOffset
            state = currentState
        }
        return normalizedSampleBuffer
    }
}

final class MacSampleBuffers: PlatformSampleBuffers {
    func sampleForImmediateDisplay(_ sample: AnyObject) -> AnyObject? {
        guard let buffer = sampleBuffer(from: sample) else { return nil }
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: buffer, sampleBufferOut: &copy) == noErr, let copy else {
            return nil
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true) as? [NSMutableDictionary],
           let attachment = attachments.first {
            attachment.removeObject(forKey: kCMSampleAttachmentKey_DoNotDisplay)
            attachment[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return copy
    }

    func sampleMarkedDoNotDisplay(_ sample: AnyObject) -> AnyObject? {
        guard let buffer = sampleBuffer(from: sample) else { return nil }
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: buffer, sampleBufferOut: &copy) == noErr, let copy else {
            return nil
        }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true) as? [NSMutableDictionary],
           let attachment = attachments.first {
            attachment[kCMSampleAttachmentKey_DoNotDisplay] = true
        }
        return copy
    }

    func sampleShifted(_ sample: AnyObject, bySeconds: Double) -> AnyObject? {
        guard let buffer = sampleBuffer(from: sample) else { return nil }
        let timescale = CMSampleBufferGetPresentationTimeStamp(buffer).timescale
        return shiftedSampleBuffer(buffer, by: CMTimeMakeWithSeconds(bySeconds, preferredTimescale: timescale))
    }

    func isVideoPreroll(_ sample: AnyObject, before: Double?, seekingVideo: Bool) -> Bool {
        guard let before, let buffer = sampleBuffer(from: sample) else { return false }
        let start = CMSampleBufferGetPresentationTimeStamp(buffer)
        guard start.seconds < before else { return false }
        guard seekingVideo, CMSampleBufferGetImageBuffer(buffer) != nil else { return true }
        let end = CMTimeAdd(start, CMSampleBufferGetDuration(buffer)).seconds
        return !end.isFinite || end <= before
    }

    func audioSampleAfterSeek(_ sample: AnyObject, from: Double?) -> AnyObject? {
        guard let from else { return sample }
        guard let buffer = sampleBuffer(from: sample) else { return nil }
        let start = CMSampleBufferGetPresentationTimeStamp(buffer)
        guard start.seconds < from else { return buffer }
        let end = CMTimeAdd(start, CMSampleBufferGetDuration(buffer)).seconds
        guard end.isFinite, end > from else { return nil }

        let count = CMSampleBufferGetNumSamples(buffer)
        var lower = 1
        var upper = count
        while lower < upper {
            let index = lower + (upper - lower) / 2
            var timing = CMSampleTimingInfo()
            guard CMSampleBufferGetSampleTimingInfo(buffer, at: index, timingInfoOut: &timing) == noErr else { return nil }
            if timing.presentationTimeStamp.seconds < from {
                lower = index + 1
            } else {
                upper = index
            }
        }
        guard lower < count else { return nil }
        let range = CFRange(location: lower, length: count - lower)
        var result: CMSampleBuffer?
        guard CMSampleBufferCopySampleBufferForRange(allocator: nil, sampleBuffer: buffer, sampleRange: range, sampleBufferOut: &result) == noErr else { return nil }
        return result
    }

    func videoPresentationDimensions(_ sample: AnyObject) -> CGSize {
        guard let buffer = sampleBuffer(from: sample),
              let description = CMSampleBufferGetFormatDescription(buffer) else {
            return .zero
        }
        return CMVideoFormatDescriptionGetPresentationDimensions(description, usePixelAspectRatio: true, useCleanAperture: true)
    }

    func hasVideoImageBuffer(_ sample: AnyObject) -> Bool {
        guard let buffer = sampleBuffer(from: sample) else { return false }
        return CMSampleBufferGetImageBuffer(buffer) != nil
    }

    func makeAudioNormalizer() -> any PlatformAudioSampleNormalizer {
        MacAudioSampleNormalizer()
    }

    func sampleTimescale(_ sample: AnyObject) -> Int32? {
        guard let buffer = sampleBuffer(from: sample) else { return nil }
        return CMSampleBufferGetPresentationTimeStamp(buffer).timescale
    }

    func enqueueSample(_ sample: AnyObject, on display: AnyObject) {
        guard let buffer = sampleBuffer(from: sample),
              let layer = display as? AVSampleBufferDisplayLayer else {
            return
        }
        if #available(macOS 14.0, *) {
            layer.sampleBufferRenderer.enqueue(buffer)
        } else {
            layer.enqueue(buffer)
        }
    }
}

private func shiftedSampleBuffer(_ sampleBuffer: CMSampleBuffer, by timeOffset: CMTime) -> CMSampleBuffer? {
    var itemCount: CMItemCount = 0
    var status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &itemCount)
    guard status == 0 else { return nil }

    var timingInfo = [CMSampleTimingInfo](
        repeating: CMSampleTimingInfo(
            duration: CMTimeMake(value: 0, timescale: 0),
            presentationTimeStamp: CMTimeMake(value: 0, timescale: 0),
            decodeTimeStamp: CMTimeMake(value: 0, timescale: 0)
        ),
        count: itemCount
    )
    status = CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: itemCount, arrayToFill: &timingInfo, entriesNeededOut: &itemCount)
    guard status == 0 else { return nil }

    for index in 0 ..< itemCount {
        timingInfo[index].decodeTimeStamp = CMTimeAdd(timingInfo[index].decodeTimeStamp, timeOffset)
        timingInfo[index].presentationTimeStamp = CMTimeAdd(timingInfo[index].presentationTimeStamp, timeOffset)
    }

    var shifted: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(
        allocator: kCFAllocatorDefault,
        sampleBuffer: sampleBuffer,
        sampleTimingEntryCount: itemCount,
        sampleTimingArray: &timingInfo,
        sampleBufferOut: &shifted
    )
    return shifted
}
