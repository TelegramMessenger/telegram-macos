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

public final class LoomStoreDirectoryBackend: LoomStoreBackend {
    private let directory: URL
    private let queue = DispatchQueue(label: "LoomStore.directory")

    public init(directory: URL) {
        self.directory = directory
    }

    private func url(_ id: Data?) -> URL {
        directory.appendingPathComponent(id.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "registry")
    }

    public func loadRegistry(_ done: @escaping (Data?) -> Void) {
        queue.async { done(try? Data(contentsOf: self.url(nil))) }
    }

    public func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) {
        queue.async {
            var out: [Data: Data] = [:]
            for id in ids { out[id] = try? Data(contentsOf: self.url(id)) }
            done(out)
        }
    }

    public func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) {
        queue.async {
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            for (id, blob) in blobs {
                if let blob { try? blob.write(to: self.url(id), options: .atomic) } else { try? FileManager.default.removeItem(at: self.url(id)) }
            }
            try? registry.write(to: self.url(nil), options: .atomic)
            done()
        }
    }
}
