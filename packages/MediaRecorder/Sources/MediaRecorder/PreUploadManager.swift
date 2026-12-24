import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit

public class PreUploadManager {
    public let path: String
    public let id: Int64
    private var previousSize: Int64? = nil
    private var acceptsUpdates = true
    private let resource:Promise<MediaResourceData> = Promise()
    private let queue: Queue = Queue()
    private let upload: Disposable

    public init(_ path: String, engine: TelegramEngine, id: Int64) {
        self.path = path
        self.id = id
        
        self.upload = engine.resources.preUpload(id: id, encrypt: false, tag: nil, source: resource.get() |> map { EngineMediaResource.ResourceData($0) }, onComplete: {
            unlink(path)
        })
    }
    
    
    public func stopUpdates() {
        queue.sync {
            acceptsUpdates = false
        }
        upload.dispose()
    }

    public func fileDidChangedSize(_ complete: Bool) {
        self.queue.async {
            if self.acceptsUpdates, let size = fileSize(self.path), self.previousSize != size || complete {
                self.previousSize = size
                self.resource.set(.single(MediaResourceData(path: self.path, offset: 0, size: size, complete: complete)))
            }
        }
    }
    
    
}
