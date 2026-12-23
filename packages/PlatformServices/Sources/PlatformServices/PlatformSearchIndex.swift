import Foundation

public struct PlatformSearchEntry: Equatable {
    public let id: String
    public let title: String
    public let detail: String
    public let thumbnail: PlatformImage?
    public let kind: String

    public init(id: String, title: String, detail: String, thumbnail: PlatformImage? = nil, kind: String) {
        self.id = id
        self.title = title
        self.detail = detail
        self.thumbnail = thumbnail
        self.kind = kind
    }
}

public struct PlatformSearchThumbnailCache<Thumbnail> {
    private var previous: (image: PlatformImage, thumbnail: Thumbnail?)?

    public init() {}

    public mutating func thumbnail(for image: PlatformImage?, make: (PlatformImage) -> Thumbnail?) -> Thumbnail? {
        guard let image else { return nil }
        if let previous, previous.image == image { return previous.thumbnail }
        let thumbnail = make(image)
        previous = (image, thumbnail)
        return thumbnail
    }
}

public enum PlatformSearchRequest: Equatable {
    case open(id: String, terms: [String])
    case search(terms: [String])
}

public protocol PlatformSearchIndex: AnyObject {
    var onRequest: ((PlatformSearchRequest) -> Void)? { get set }
    func update(_ entries: [PlatformSearchEntry])
    func remove(ids: [String])
}

final class UnavailableSearchIndex: PlatformSearchIndex {
    var onRequest: ((PlatformSearchRequest) -> Void)?
    func update(_ entries: [PlatformSearchEntry]) {}
    func remove(ids: [String]) {}
}

public final class PlatformSearchPublisher {
    private let index: PlatformSearchIndex
    private var hidden: Set<String>?
    private var entries: [PlatformSearchEntry] = []
    private var published: [String: PlatformSearchEntry] = [:]

    public init(index: PlatformSearchIndex) {
        self.index = index
    }

    public func hide(_ ids: Set<String>) {
        hidden = ids
        published = published.filter { !ids.contains($0.key) }
        if !ids.isEmpty { index.remove(ids: ids.sorted()) }
        publish()
    }

    public func show(_ entries: [PlatformSearchEntry]) {
        self.entries = entries
        publish()
    }

    private func publish() {
        guard var skipped = hidden else { return }
        let visible = entries.filter { skipped.insert($0.id).inserted }
        let removed = Set(published.keys).subtracting(visible.map(\.id))
        let changed = visible.filter { published[$0.id] != $0 }
        published = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        if !removed.isEmpty { index.remove(ids: removed.sorted()) }
        if !changed.isEmpty { index.update(changed) }
    }
}
