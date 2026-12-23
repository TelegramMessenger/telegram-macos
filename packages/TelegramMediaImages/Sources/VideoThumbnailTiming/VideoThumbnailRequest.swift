import Foundation

package final class VideoThumbnailRequest<Frame> {
    package typealias Reply = (Int64, Int32, Int64, Frame?) -> Void
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var cancelled = false
    private var pending: VideoThumbnailRequests?
    private var frames: [Frame?] = []
    private var stop: (() -> Void)?
    private var update: (([Frame?], Bool) -> Void)?
    private let gradually: Bool

    package init(queue: DispatchQueue = DispatchQueue(label: "org.telegram.video-editor-thumbnails"), gradually: Bool,
                 requests: @escaping () -> VideoThumbnailRequests?,
                 generate: @escaping (VideoThumbnailRequests, @escaping Reply) -> () -> Void,
                 update: @escaping ([Frame?], Bool) -> Void) {
        self.queue = queue
        self.gradually = gradually
        self.update = update
        queue.async { [weak self] in
            guard let self, !self.isCancelled else { return }
            guard let requests = requests() else { return self.finish() }
            guard !self.isCancelled else { return }
            self.pending = requests
            self.frames = Array(repeating: nil, count: requests.count)
            self.stop = generate(requests) { [weak self] value, scale, epoch, image in
                guard self?.isCancelled == false else { return }
                queue.async { [weak self] in
                    self?.receive(value, scale, epoch, image)
                }
            }
        }
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func receive(_ value: Int64, _ scale: Int32, _ epoch: Int64, _ image: Frame?) {
        guard !isCancelled, let slots = pending?.take(value: value, timescale: scale, epoch: epoch) else { return }
        for slot in slots { frames[slot] = image }
        if pending?.isComplete == true { return finish() }
        if gradually { update?(frames, false) }
    }

    private func finish() {
        let deliver = update
        let result = frames
        clear()
        if !isCancelled { deliver?(result, true) }
    }

    private func clear() {
        update = nil
        pending = nil
        stop = nil
        frames = []
    }

    package func cancel() {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        cancelled = true
        queue.async {
            self.stop?()
            self.clear()
        }
    }
}
