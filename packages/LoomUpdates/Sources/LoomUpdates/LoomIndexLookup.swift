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
    private let channel: LoomUpdateChannel
    private let name: String
    private let tag: String
    private let completion: (Data?) -> Void
    private let queue = DispatchQueue(label: "org.telegram.loom-index-lookup", qos: .utility)
    private var done = false
    private var current: (() -> Void)?

    init(channel: LoomUpdateChannel, flavour: String, completion: @escaping (Data?) -> Void) {
        self.channel = channel
        self.name = LoomUpdateFormat.indexName(flavour: flavour)
        self.tag = LoomUpdateFormat.indexTag(flavour: flavour)
        self.completion = completion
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
                if let document = LoomIndexLookup.newest(found, named: name) {
                    download(document)
                    return
                }
                search("", limit: LoomUpdateFormat.recentDocumentsLimit) { [self] recent in
                    guard let document = LoomIndexLookup.newest(recent, named: name) else {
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
            guard !done else { return }
            done = true
            let current = self.current
            self.current = nil
            current?()
        }
    }

    private func search(_ query: String, limit: Int, _ next: @escaping ([LoomChannelDocument]?) -> Void) {
        guard !done else { return }
        current = channel.documents(matching: query, limit: limit) { [self] documents in
            queue.async { [self] in
                guard !done else { return }
                next(documents.map { Array($0.prefix(limit)) })
            }
        }
    }

    private func download(_ document: LoomChannelDocument) {
        guard !done else { return }
        current = channel.fetchArchive(message: document.message) { [self] url in
            queue.async { [self] in
                guard !done else {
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
        guard !done else { return }
        done = true
        current = nil
        completion(data)
    }
}
