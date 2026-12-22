import Foundation
import PlatformServices
import LoomUI
import TelegramCallsCore

final class GroupCallVideoRenderer {
    let videoView: PresentationCallVideoView
    var layer: LoomHostedLayer? { videoView.holder as? LoomHostedLayer }
    private var validLayout: CGSize?
    private var occlusionObserver: NSObjectProtocol?
    private weak var observedWindow: PlatformWindow?
    private var pauseState = GroupVideoPauseState()

    private(set) var isMirrored = false {
        didSet { if oldValue != isMirrored { onMirrored?(isMirrored) } }
    }
    var onMirrored: ((Bool) -> Void)?

    var isCovered: Bool {
        get { pauseState.isCovered }
        set {
            if let paused = pauseState.update(isCovered: newValue) {
                videoView.setIsPaused(paused)
            }
        }
    }

    init(videoView: PresentationCallVideoView) {
        self.videoView = videoView
        guard layer == nil else { return }
        videoView.view.wantsLayer = true
        videoView.setOnIsMirroredUpdated { [weak self] in self?.isMirrored = $0 }
    }

    deinit { occlusionObserver.map(NotificationCenter.default.removeObserver) }

    func observeOcclusion(of window: PlatformWindow?) {
        guard observedWindow !== window || window == nil else { return }
        observedWindow = window
        occlusionObserver.map(NotificationCenter.default.removeObserver)
        occlusionObserver = nil
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeOcclusion), object: window, queue: nil) { [weak self, weak window] _ in
                guard let window else { return }
                self?.updateOcclusion(window)
            }
            updateOcclusion(window)
        } else {
            if let paused = pauseState.update(isOccluded: false) {
                videoView.setIsPaused(paused)
            }
        }
    }

    private func updateOcclusion(_ window: PlatformWindow) {
        if let paused = pauseState.update(isOccluded: window.isOccluded) {
            videoView.setIsPaused(paused)
        }
    }

    func updateLayout(size: CGSize) {
        guard validLayout != size else { return }
        validLayout = size
        let bounds = CGRect(origin: .zero, size: size)
        videoView.renderToSize(size, false)
        for subview in videoView.view.subviews where subview.frame != bounds {
            subview.frame = bounds
        }
    }
}
