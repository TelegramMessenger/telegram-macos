import SwiftSignalKit

package enum FramePreviewUpdate<Image> {
    case image(Image)
    case waitingForData
}

private final class FramePreviewQueue<Stream: FramePreviewStream> {
    private let queue: Queue
    private let source: FramePreviewSource<Stream>
    private let currentFrameDisposable = MetaDisposable()
    private var isTakingFrame = false
    private var nextFrameTimestamp: Double?
    let framePipe = ValuePipe<FramePreviewUpdate<Stream.Image>>()

    init(queue: Queue, source: FramePreviewSource<Stream>) {
        self.queue = queue
        self.source = source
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

package final class FramePreviews<Stream: FramePreviewStream> {
    private let impl: QueueLocalObject<FramePreviewQueue<Stream>>

    package var generatedFrames: Signal<FramePreviewUpdate<Stream.Image>, NoError> {
        impl.signalWith { impl, subscriber in impl.framePipe.signal().start(next: subscriber.putNext) }
    }

    package init(source: @escaping (Queue) -> FramePreviewSource<Stream>) {
        let queue = Queue()
        impl = QueueLocalObject(queue: queue) { FramePreviewQueue(queue: queue, source: source(queue)) }
    }

    package func generateFrame(at timestamp: Double) { impl.with { $0.generateFrame(at: timestamp) } }
    package func cancelPendingFrames() { impl.with { $0.cancelPendingFrames() } }
}
