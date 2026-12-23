import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import LoomCore

private func initializedPreviewContext(queue: Queue, postbox: Postbox, fileReference: FileMediaReference) -> Signal<QueueLocalObject<IsolatedMediaFramePreviewSource>, NoError> {
    return Signal { subscriber in
        
        let source = IsolatedMediaFramePreviewSource(queue: queue, postbox: postbox, fileReference: fileReference)
        let readyDisposable = (source.ready
            |> filter { $0 }).start(next: { _ in
                subscriber.putNext(QueueLocalObject(queue: queue, generate: {
                    return source
                }))
            })
        
        return ActionDisposable {
            readyDisposable.dispose()
        }
    }
}

public enum MediaPlayerFramePreviewResult {
    case image(LoomPixelImage)
    case waitingForData
}

private final class MediaPlayerFramePreviewImpl {
    private let queue: Queue
    private let context: Promise<QueueLocalObject<IsolatedMediaFramePreviewSource>>
    private let currentFrameDisposable = MetaDisposable()
    private var currentFrameTimestamp: Double?
    private var nextFrameTimestamp: Double?
    fileprivate let framePipe = ValuePipe<MediaPlayerFramePreviewResult>()
    
    init(queue: Queue, postbox: Postbox, fileReference: FileMediaReference) {
        self.queue = queue
        self.context = Promise()
        self.context.set(initializedPreviewContext(queue: queue, postbox: postbox, fileReference: fileReference))
    }
    
    deinit {
        assert(self.queue.isCurrent())
        self.currentFrameDisposable.dispose()
    }
    
    func generateFrame(at timestamp: Double) {
        if self.currentFrameTimestamp != nil {
            self.nextFrameTimestamp = timestamp
            return
        }
        self.currentFrameTimestamp = timestamp
        let queue = self.queue
        let takeDisposable = MetaDisposable()
        let disposable = (self.context.get()
            |> take(1)).start(next: { [weak self] context in
                queue.justDispatch {
                    guard context.queue === queue else {
                        return
                    }
                    context.with { source in
                        let disposable = (source.takeFrame(at: timestamp)).start(next: { result in
                            queue.async {
                                guard let strongSelf = self else {
                                    return
                                }
                                switch result {
                                case .waitingForData:
                                    strongSelf.framePipe.putNext(.waitingForData)
                                case let .image(image):
                                    if let image = image {
                                        strongSelf.framePipe.putNext(.image(image))
                                    }
                                    strongSelf.currentFrameTimestamp = nil
                                    if let nextFrameTimestamp = strongSelf.nextFrameTimestamp {
                                        strongSelf.nextFrameTimestamp = nil
                                        strongSelf.generateFrame(at: nextFrameTimestamp)
                                    }
                                }
                            }
                            
                        })
                        takeDisposable.set(disposable)
                    }
                }
            })
        self.currentFrameDisposable.set(ActionDisposable {
            takeDisposable.dispose()
            disposable.dispose()
        })
    }
    
    func cancelPendingFrames() {
        self.nextFrameTimestamp = nil
        self.currentFrameTimestamp = nil
        self.currentFrameDisposable.set(nil)
    }
}

final class MediaPlayerFramePreview {
    private let impl: QueueLocalObject<MediaPlayerFramePreviewImpl>
    
    var generatedFrames: Signal<MediaPlayerFramePreviewResult, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.framePipe.signal().start(next: { result in
                    subscriber.putNext(result)
                }))
            }
            return disposable
        }
    }
    
    init(postbox: Postbox, fileReference: FileMediaReference) {
        let queue = Queue()
        self.impl = QueueLocalObject(queue: queue, generate: {
            return MediaPlayerFramePreviewImpl(queue: queue, postbox: postbox, fileReference: fileReference)
        })
    }
    
    func generateFrame(at timestamp: Double) {
        self.impl.with { impl in
            impl.generateFrame(at: timestamp)
        }
    }
    
    func cancelPendingFrames() {
        self.impl.with { impl in
            impl.cancelPendingFrames()
        }
    }
}


