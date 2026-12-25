import Foundation; import PlatformServices
import LoomUI
import TelegramCallsCore

final class GroupCallVideoRenderer: GroupCallPicture {
    let videoView: PresentationCallVideoView
    var layer: LoomHostedLayer? { videoView.holder as? LoomHostedLayer }
    var isNative: Bool { layer == nil }
    private var validLayout: CGSize?
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.updateOcclusion() }
    private var pauseState = GroupVideoPauseState()

    private(set) var isMirrored = false {
        didSet { if oldValue != isMirrored { onMirrored?(isMirrored) } }
    }
    var onMirrored: ((Bool) -> Void)?

    var isCovered: Bool {
        get { pauseState.isCovered }
        set { apply(pauseState.update(isCovered: newValue)) }
    }

    init(videoView: PresentationCallVideoView) {
        self.videoView = videoView
        guard isNative else { return }
#if canImport(AppKit) && !LOOM_PORTABLE
        videoView.view.appKitView?.wantsLayer = true
#endif
        videoView.setOnIsMirroredUpdated { [weak self] in self?.isMirrored = $0 }
    }

    func observeOcclusion(of window: PlatformWindow?) {
        guard windowWatch.window !== window || window == nil else { return }
        windowWatch.watch(window)
        updateOcclusion()
    }

    private func updateOcclusion() {
        apply(pauseState.update(isOccluded: windowWatch.window != nil && !windowWatch.state.isVisible))
    }

    private func apply(_ paused: Bool?) {
        if let paused { videoView.setIsPaused(paused) }
    }

    func updateLayout(size: CGSize) {
        guard validLayout != size else { return }
        validLayout = size
        let bounds = CGRect(origin: .zero, size: size)
        videoView.renderToSize(size, false)
        for subview in videoView.view.childHosts where subview.frame != bounds {
            subview.frame = bounds
        }
    }
}
