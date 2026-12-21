import SwiftSignalKit
import AVFoundation
import TelegramMediaPlayer

final class VideoPlayerProxyContext {
    private let queue: Queue
    
    var updateVideoInHierarchy: ((Bool) -> Void)?
    
    var node: MediaPlayerSurface? {
        didSet {
            if oldValue !== self.node {
                oldValue?.updateVideoInHierarchy = nil
                oldValue?.takeFrameAndQueue = nil
                oldValue?.state = nil
                oldValue?.playerContext = nil
                self.node?.playerContext?.node = nil
                self.node?.playerContext = self
            }
            self.node?.takeFrameAndQueue = self.takeFrameAndQueue
            self.node?.state = state
            self.updateVideoInHierarchy?(node?.videoInHierarchy ?? false)
            self.node?.updateVideoInHierarchy = { [weak self] value in
                self?.updateVideoInHierarchy?(value)
            }
        }
    }
    
    var takeFrameAndQueue: (Queue, () -> MediaTrackFrameResult)? {
        didSet {
            self.node?.takeFrameAndQueue = self.takeFrameAndQueue
        }
    }
    
    var state: (timebase: CMTimebase, requestFrames: Bool, rotationAngle: Double, aspect: Double)? {
        didSet {
            self.node?.state = self.state
        }
    }
    
    init(queue: Queue) {
        self.queue = queue
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }
}

final class VideoPlayerProxy {
    var takeFrameAndQueue: (Queue, () -> MediaTrackFrameResult)? {
        didSet {
            let updatedTakeFrameAndQueue = self.takeFrameAndQueue
            self.withContext { context in
                context?.takeFrameAndQueue = updatedTakeFrameAndQueue
            }
        }
    }
    
    var state: (timebase: CMTimebase, requestFrames: Bool, rotationAngle: Double, aspect: Double)? {
        didSet {
            let updatedState = self.state
            self.withContext { context in
                context?.state = updatedState
            }
        }
    }
    
    private let contextQueue = Queue.mainQueue()
    private var context: VideoPlayerProxyContext?
    
    var visibility: Bool = false
    var visibilityUpdated: ((Bool) -> Void)?
    
    init(queue: Queue) {
        self.contextQueue.async { [self] in
            let context = VideoPlayerProxyContext(queue: self.contextQueue)
            context.updateVideoInHierarchy = { [weak self] value in
                queue.async {
                    if let strongSelf = self {
                        if strongSelf.visibility != value {
                            strongSelf.visibility = value
                            strongSelf.visibilityUpdated?(value)
                        }
                    }
                }
            }
            self.context = context
        }
    }
    
    deinit {
        let handoff = QueueHandoff(self.context)
        self.context = nil
        self.contextQueue.async {
            if let context = handoff.take() {
                context.node = nil
            }
        }
    }
    
    private func withContext(_ f: @escaping (VideoPlayerProxyContext?) -> Void) {
        self.contextQueue.async {
            if let context = self.context {
                f(context)
            } else {
                f(nil)
            }
        }
    }
    
    func attachNode(_ handoff: QueueHandoff<MediaPlayerSurface>) {
        self.withContext { context in
            let node = handoff.take()
            if let context = context {
                context.node = node
            }
        }
    }
    
    func flush(removeImage: Bool = false) {
        self.withContext { context in
            if let context = context {
                context.node?.reset(removeImage: removeImage)
            }
        }
    }

}
