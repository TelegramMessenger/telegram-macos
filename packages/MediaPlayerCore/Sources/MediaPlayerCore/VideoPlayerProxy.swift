import Foundation

protocol VideoPlayerSurface: AnyObject {
    associatedtype PlaybackState
    associatedtype FrameSource
    var playerContext: VideoPlayerProxyContext<Self>? { get set }
    var videoInHierarchy: Bool { get }
    var updateVideoInHierarchy: ((Bool) -> Void)? { get set }
    var takeFrameAndQueue: FrameSource? { get set }
    var state: PlaybackState? { get set }
    func reset(removeImage: Bool)
}

final class VideoPlayerProxyContext<Surface: VideoPlayerSurface> {
    var updateVideoInHierarchy: ((Bool) -> Void)?
    var node: Surface? {
        didSet {
            if oldValue !== node {
                oldValue?.updateVideoInHierarchy = nil
                oldValue?.takeFrameAndQueue = nil
                oldValue?.state = nil
                oldValue?.playerContext = nil
                node?.playerContext?.node = nil
                node?.playerContext = self
            }
            node?.takeFrameAndQueue = takeFrameAndQueue
            node?.state = state
            updateVideoInHierarchy?(node?.videoInHierarchy ?? false)
            node?.updateVideoInHierarchy = { [weak self] value in self?.updateVideoInHierarchy?(value) }
        }
    }
    var takeFrameAndQueue: Surface.FrameSource? {
        didSet { node?.takeFrameAndQueue = takeFrameAndQueue }
    }
    var state: Surface.PlaybackState? {
        didSet { node?.state = state }
    }

    deinit { assert(Thread.isMainThread) }
}

final class VideoPlayerProxy<Surface: VideoPlayerSurface> {
    private let onMain: (@escaping () -> Void) -> Void
    private var context: VideoPlayerProxyContext<Surface>?
    private var visibility = false
    var visibilityUpdated: ((Bool) -> Void)?
    var takeFrameAndQueue: Surface.FrameSource? {
        didSet { onMain { [self, takeFrameAndQueue] in context?.takeFrameAndQueue = takeFrameAndQueue } }
    }
    var state: Surface.PlaybackState? {
        didSet { onMain { [self, state] in context?.state = state } }
    }

    init(onMain: @escaping (@escaping () -> Void) -> Void, onPlayer: @escaping (@escaping () -> Void) -> Void) {
        self.onMain = onMain
        onMain { [self] in
            let context = VideoPlayerProxyContext<Surface>()
            context.updateVideoInHierarchy = { [weak self] value in
                onPlayer {
                    guard let self, self.visibility != value else { return }
                    self.visibility = value
                    self.visibilityUpdated?(value)
                }
            }
            self.context = context
        }
    }

    deinit {
        let handoff = QueueHandoff(context)
        context = nil
        onMain { handoff.take()?.node = nil }
    }

    func attachNode(_ handoff: QueueHandoff<Surface>) {
        onMain { [self] in context?.node = handoff.take() }
    }

    func flush(removeImage: Bool = false) {
        onMain { [self] in context?.node?.reset(removeImage: removeImage) }
    }
}
