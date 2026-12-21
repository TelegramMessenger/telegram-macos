import Foundation

public protocol LoomStoreBackend: AnyObject {
    func loadRegistry(_ done: @escaping (Data?) -> Void)
    func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void)
    func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void)
}

public final class LoomStoreMemoryBackend: LoomStoreBackend {
    private let lock = NSLock()
    public private(set) var blobs: [Data: Data] = [:]
    public private(set) var registry: Data?
    public private(set) var commits = 0

    public init() {}

    public func loadRegistry(_ done: @escaping (Data?) -> Void) {
        lock.lock()
        let r = registry
        lock.unlock()
        done(r)
    }

    public func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {
        lock.lock()
        var out: [Data: Data] = [:]
        for id in ids { out[id] = blobs[id] }
        lock.unlock()
        done(out)
    }

    public func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {
        lock.lock()
        for (id, blob) in blobs { self.blobs[id] = blob }
        self.registry = registry
        commits += 1
        lock.unlock()
        done()
    }

    public func corrupt(_ id: Data, with data: Data) {
        lock.lock()
        blobs[id] = data
        lock.unlock()
    }
}
