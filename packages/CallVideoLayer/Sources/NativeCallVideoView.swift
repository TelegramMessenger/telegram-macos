import Foundation
import SwiftSignalKit
import TelegramVoip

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
                self.notifyFirstFrameIfReady(requiresMetrics: false)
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
