import Foundation
import TelegramCore
import SwiftSignalKit

public class PreUploadManager {
    public let path: String
    public let id: Int64
    private var previousSize: Int64? = nil
    private var acceptsUpdates = true
    private let resource:Promise<EngineMediaResource.ResourceData> = Promise()
    private let queue: Queue = Queue()
    private let upload: Disposable
    private let finish: () -> Void

    public convenience init(_ path: String, engine: TelegramEngine, id: Int64) {
        self.init(path, id: id) { engine.resources.preUpload(id: id, encrypt: false, tag: nil, source: $0, onComplete: $1) }
    }

    init(_ path: String, id: Int64, upload: (Signal<EngineMediaResource.ResourceData, NoError>, @escaping () -> Void) -> Disposable) {
        let otherIsFinished = Atomic(value: false)
        let finish = { if otherIsFinished.swap(true) { unlink(path) } }
        (self.path, self.id, self.finish, self.upload) = (path, id, finish, upload(resource.get(), finish))
    }

    deinit { finish() }

    public func stopUpdates() {
        queue.sync {
            acceptsUpdates = false
        }
        upload.dispose()
    }

    public func fileDidChangedSize(_ complete: Bool) {
        self.queue.async {
            if self.acceptsUpdates, let size = engineFileSize(self.path), self.previousSize != size || complete {
                self.previousSize = size
                self.resource.set(.single(EngineMediaResource.ResourceData(path: self.path, availableSize: size, isComplete: complete)))
            }
        }
    }
}
