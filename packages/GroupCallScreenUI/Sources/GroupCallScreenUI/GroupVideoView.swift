import AppKit; import PlatformServices
import LoomUI
import TelegramCallsCore

final class GroupCallVideoRenderer {
    let videoView: PresentationCallVideoView
    var layer: LoomHostedLayer? { videoView.holder as? LoomHostedLayer }
    private var validLayout: CGSize?
    private var occlusionObserver: NSObjectProtocol?
    private weak var observedWindow: PlatformWindow?
    private var isRenderingPaused = false
    private var isOccluded = false

    private(set) var isMirrored = false {
        didSet { if oldValue != isMirrored { onMirrored?(isMirrored) } }
    }
    var onMirrored: ((Bool) -> Void)?

    var isCovered = false {
        didSet { if oldValue != isCovered { updateRenderingPaused() } }
    }

    init(videoView: PresentationCallVideoView) {
        self.videoView = videoView
        guard layer == nil else { return }
        videoView.view.wantsLayer = true
        videoView.setOnIsMirroredUpdated { [weak self] in self?.isMirrored = $0 }
    }

    deinit { occlusionObserver.map(NotificationCenter.default.removeObserver) }

    func observeOcclusion(of window: NSWindow?) {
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
            isOccluded = false
            updateRenderingPaused()
        }
    }

    private func updateOcclusion(_ window: NSWindow) {
        isOccluded = !window.occlusionState.contains(.visible)
        updateRenderingPaused()
    }

    private func updateRenderingPaused() {
        let paused = isOccluded || isCovered
        guard paused != isRenderingPaused else { return }
        isRenderingPaused = paused
        videoView.setIsPaused(paused)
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
