import Foundation
import LoomUI
import PlatformServices
import TelegramCallsCore

struct GroupVideoPauseState: Equatable {
    var isOccluded = false
    var isCovered = false
    private(set) var isRenderingPaused = false

    mutating func update(isOccluded: Bool? = nil, isCovered: Bool? = nil) -> Bool? {
        if let isOccluded { self.isOccluded = isOccluded }
        if let isCovered { self.isCovered = isCovered }
        let paused = self.isOccluded || self.isCovered
        guard paused != isRenderingPaused else { return nil }
        isRenderingPaused = paused
        return paused
    }
}

final class GroupCallVideoRenderer: LoomSlotControl {
    let videoView: PresentationCallVideoView
    var layer: LoomHostedLayer? { videoView.holder as? LoomHostedLayer }
    var isNative: Bool { layer == nil }
    var nativeHost: LoomHost { videoView.view }
    var hitPolicy: LoomNativeHitPolicy { .none }
    private var validLayout: CGSize?
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.updateOcclusion() }
    private var pauseState = GroupVideoPauseState()
    var onMirrored: ((Bool) -> Void)?

    private(set) var isMirrored = false {
        didSet { if oldValue != isMirrored { onMirrored?(isMirrored) } }
    }

    var isCovered: Bool {
        get { pauseState.isCovered }
        set { pauseState.update(isCovered: newValue).map(videoView.setIsPaused) }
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
        pauseState.update(isOccluded: windowWatch.window != nil && !windowWatch.state.isVisible).map(videoView.setIsPaused)
    }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) { isCovered = slot.value > 0 }

    func frame(for rect: CGRect) -> CGRect {
        updateLayout(size: rect.size)
        return rect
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
