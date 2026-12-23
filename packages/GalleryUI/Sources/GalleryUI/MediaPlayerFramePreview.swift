import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import LoomCore

public enum MediaPlayerFramePreviewResult {
    case image(LoomPixelImage)
    case waitingForData
}

private final class MediaPlayerFramePreviewImpl {
    private let queue: Queue
    private let source: IsolatedMediaFramePreviewSource
    private let currentFrameDisposable = MetaDisposable()
    private var isTakingFrame = false
    private var nextFrameTimestamp: Double?
    let framePipe = ValuePipe<MediaPlayerFramePreviewResult>()

    init(queue: Queue, postbox: Postbox, fileReference: FileMediaReference) {
        self.queue = queue
        source = IsolatedMediaFramePreviewSource(queue: queue, postbox: postbox, fileReference: fileReference)
    }

    deinit { currentFrameDisposable.dispose() }

    func generateFrame(at timestamp: Double) {
        guard !isTakingFrame else {
            nextFrameTimestamp = timestamp
            return
        }
        isTakingFrame = true
        let frames = source.ready |> filter { $0 } |> take(1) |> mapToSignal { [source] _ in source.takeFrame(at: timestamp) }
        currentFrameDisposable.set((frames |> deliverOn(queue)).start(next: { [weak self] result in
            guard let self else { return }
            guard case let .image(image) = result else { return self.framePipe.putNext(.waitingForData) }
            if let image { self.framePipe.putNext(.image(image)) }
            self.isTakingFrame = false
            if let next = self.nextFrameTimestamp {
                self.nextFrameTimestamp = nil
                self.generateFrame(at: next)
            }
        }))
    }

    func cancelPendingFrames() {
        nextFrameTimestamp = nil
        isTakingFrame = false
        currentFrameDisposable.set(nil)
    }
}

final class MediaPlayerFramePreview {
    private let impl: QueueLocalObject<MediaPlayerFramePreviewImpl>

    var generatedFrames: Signal<MediaPlayerFramePreviewResult, NoError> {
        impl.signalWith { impl, subscriber in impl.framePipe.signal().start(next: subscriber.putNext) }
    }

    init(postbox: Postbox, fileReference: FileMediaReference) {
        let queue = Queue()
        impl = QueueLocalObject(queue: queue) { MediaPlayerFramePreviewImpl(queue: queue, postbox: postbox, fileReference: fileReference) }
    }

    func generateFrame(at timestamp: Double) { impl.with { $0.generateFrame(at: timestamp) } }
    func cancelPendingFrames() { impl.with { $0.cancelPendingFrames() } }
}
