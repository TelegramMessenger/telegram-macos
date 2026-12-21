import Foundation

public struct LoomChannelDocument: Equatable {
    public let message: Int32
    public let name: String
    public let size: Int

    public init(message: Int32, name: String, size: Int) {
        self.message = message
        self.name = name
        self.size = size
    }
}

public protocol LoomUpdateChannel: AnyObject {
    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void
    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void
}

public extension LoomUpdateChannel {
    func fetchIndex(flavour: String, _ completion: @escaping (Data?) -> Void) -> () -> Void {
        let lookup = LoomIndexLookup(channel: self, flavour: flavour, completion: completion)
        lookup.start()
        return { lookup.cancel() }
    }
}

final class LoomIndexLookup {
    private let name: String
    private let tag: String
    private let queue = DispatchQueue(label: "org.telegram.loom-index-lookup", qos: .utility)
    private var pending: (channel: LoomUpdateChannel, completion: (Data?) -> Void)?
    private var current: (() -> Void)?

    init(channel: LoomUpdateChannel, flavour: String, completion: @escaping (Data?) -> Void) {
        self.name = LoomUpdateFormat.indexName(flavour: flavour)
        self.tag = LoomUpdateFormat.indexTag(flavour: flavour)
        self.pending = (channel, completion)
    }

    static func newest(_ documents: [LoomChannelDocument]?, named name: String) -> LoomChannelDocument? {
        var best: LoomChannelDocument?
        for document in documents ?? [] where document.name == name && document.size > 0 && document.size <= LoomUpdateFormat.maxIndex {
            if let known = best, known.message >= document.message { continue }
            best = document
        }
        return best
    }

    func start() {
        queue.async { [self] in
            search(tag, limit: LoomUpdateFormat.indexSearchLimit) { [self] found in
                search("", limit: LoomUpdateFormat.recentDocumentsLimit) { [self] recent in
                    guard let document = LoomIndexLookup.newest((found ?? []) + (recent ?? []), named: name) else {
                        finish(nil)
                        return
                    }
                    download(document)
                }
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            guard pending != nil else { return }
            let current = self.current
            self.current = nil
            current?()
            pending = nil
        }
    }

    private func search(_ query: String, limit: Int, _ next: @escaping ([LoomChannelDocument]?) -> Void) {
        guard let channel = pending?.channel else { return }
        current = channel.documents(matching: query, limit: limit) { [self] documents in
            queue.async { [self] in
                guard pending != nil else { return }
                next(documents.map { Array($0.prefix(limit)) })
            }
        }
    }

    private func download(_ document: LoomChannelDocument) {
        guard let channel = pending?.channel else { return }
        current = channel.fetchArchive(message: document.message) { [self] url in
            queue.async { [self] in
                guard pending != nil else {
                    url.map(LoomUpdater.removeDownload)
                    return
                }
                guard let url else {
                    finish(nil)
                    return
                }
                let data = try? LoomIndexLookup.read(download: url, size: document.size)
                LoomUpdater.removeDownload(url)
                finish(data)
            }
        }
    }

    static func read(download url: URL, size expected: Int) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.intValue, size == expected, size <= LoomUpdateFormat.maxIndex else {
            throw LoomUpdateError("the downloaded index is not \(expected) bytes")
        }
        return try Data(contentsOf: url)
    }

    private func finish(_ data: Data?) {
        guard let pending else { return }
        self.pending = nil
        current = nil
        pending.completion(data)
    }
}
