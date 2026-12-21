import Metal
import SwiftSignalKit
import TelegramVoip

#if arch(arm64)
public let isNativeCallVideoRenderingAvailable: Bool = false
#else
public let isNativeCallVideoRenderingAvailable: Bool = MTLCreateSystemDefaultDevice() != nil
#endif

func callVideoMetrics(displayAspect aspect: CGFloat) -> CallVideo.VideoMetrics? {
    guard aspect.isFinite, aspect > 0 else { return nil }
    return CallVideo.VideoMetrics(resolution: CGSize(width: aspect * 1000, height: 1000), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
}

func nativeCallVideoDisplayAspect(reported: CGFloat, fallback: CGFloat) -> CGFloat {
    reported.isFinite && reported > 0 ? reported : fallback
}

public final class NativeCallVideo: CallVideo {
    public let video: OngoingCallContextPresentationCallVideoView
    private var hasFirstFrame = false
    private var aspectTimer: SwiftSignalKit.Timer?

    public override var isPaused: Bool {
        didSet {
            guard oldValue != isPaused else { return }
            video.setIsPaused(isPaused)
            updateAspectPolling()
        }
    }

    public init(video: OngoingCallContextPresentationCallVideoView) {
        self.video = video
        super.init()
        video.setVideoContentMode(.resizeAspect)
        video.setOnFirstFrameReceived { [weak self] aspect in
            DispatchQueue.main.async {
                guard let self else { return }
                self.hasFirstFrame = true
                self.refreshMetrics(fallbackAspect: CGFloat(aspect))
                self.firstFrameRendered?()
                self.firstFrameRendered = nil
                self.updateAspectPolling()
            }
        }
    }

    deinit {
        aspectTimer?.invalidate()
        video.setOnFirstFrameReceived(nil)
    }

    private func refreshMetrics(fallbackAspect: CGFloat) {
        let aspect = nativeCallVideoDisplayAspect(reported: video.getAspect(), fallback: fallbackAspect)
        if let metrics = callVideoMetrics(displayAspect: aspect) { videoMetrics = metrics }
    }

    private func updateAspectPolling() {
        guard hasFirstFrame, !isPaused else {
            aspectTimer?.invalidate()
            aspectTimer = nil
            return
        }
        guard aspectTimer == nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: { [weak self] in
            guard let self, self.video.view.window != nil, let metrics = self.videoMetrics else { return }
            self.refreshMetrics(fallbackAspect: metrics.resolution.width / max(1, metrics.resolution.height))
        }, queue: Queue.mainQueue())
        aspectTimer = timer
        timer.start()
    }
}
