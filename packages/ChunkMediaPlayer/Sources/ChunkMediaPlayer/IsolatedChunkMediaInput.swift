import LottiePlayer
import Foundation
import Postbox
import SwiftSignalKit
import MediaDecodeXPC

final class IsolatedChunkMediaInput: NSObject, MediaDecodeInputXPC, MediaDecodeInputLifecycle {
    private let queue = Queue(name: "org.telegram.media.chunk-input")
    private let mediaBox: MediaBox
    private let resource: MediaResource
    private var requests: [UUID: (MetaDisposable, (Data?) -> Void)] = [:]
    private let keep = MetaDisposable()
    private var cancelled = false
    let size: Int64
    let identity: String

    init(mediaBox: MediaBox, resource: MediaResource, size: Int64) {
        self.mediaBox = mediaBox
        self.resource = resource
        self.size = size
        self.identity = "resource:\(resource.id.stringRepresentation):\(size)"
        super.init()
        keep.set(mediaBox.keepResource(id: resource.id).start())
    }

    deinit {
        keep.dispose()
        for (subscription, reply) in requests.values { subscription.dispose(); reply(nil) }
    }

    func cancelPendingReads() {
        queue.async { [self] in
            let pending = requests
            requests.removeAll()
            for (subscription, reply) in pending.values { subscription.dispose(); reply(nil) }
        }
    }

    func cancel() {
        queue.async { [self] in
            cancelled = true
            keep.dispose()
            let pending = requests
            requests.removeAll()
            for (subscription, reply) in pending.values { subscription.dispose(); reply(nil) }
        }
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset <= size, count > 0, count <= IsolatedMediaFileInput.maximumRead else { reply(nil); return }
        queue.async { [weak self] in
            guard let self, !self.cancelled, self.requests.count < 4 else { reply(nil); return }
            let count = min(Int64(count), self.size - offset)
            guard count > 0 else { reply(Data()); return }
            let id = UUID()
            let subscription = MetaDisposable()
            self.requests[id] = (subscription, reply)
            subscription.set((self.mediaBox.resourceData(self.resource, size: self.size, in: offset ..< offset + count, mode: .complete)
                |> filter { $0.0.count == count || $0.1 }
                |> take(1)
                |> deliverOn(self.queue)).start(next: { [weak self] value in
                    guard let self, let (subscription, reply) = self.requests.removeValue(forKey: id) else { return }
                    subscription.dispose()
                    reply(value.0.count <= count ? value.0 : nil)
                }))
        }
    }
}
