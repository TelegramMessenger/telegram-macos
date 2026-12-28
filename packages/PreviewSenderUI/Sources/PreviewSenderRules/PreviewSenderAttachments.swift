import Foundation

public struct PreviewSenderAttachments {
    public struct Request: Equatable {
        public let urls: [URL], state: PreviewSenderSendingState, previews: [String: String]
        fileprivate var revision = 0

        public init(urls: [URL] = [], state: PreviewSenderSendingState, previews: [String: String] = [:]) { (self.urls, self.state, self.previews) = (urls, state, previews) }
    }

    public private(set) var urls: [URL]
    public private(set) var previews: [String: String] = [:]
    public var state: PreviewSenderSendingState
    private var requested: Request?

    public init(_ urls: [URL], state: PreviewSenderSendingState) { (self.urls, self.state) = (Self.unique(urls), state) }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    public mutating func set(_ list: [URL]) -> Bool {
        let list = Self.unique(list), paths = Set(list.map(\.path))
        defer { urls = list }
        state.keepSpoilers(of: list)
        previews = previews.filter { paths.contains($0.key) }
        return urls != list
    }

    public private(set) var gathered = false

    public mutating func add(_ list: [URL]) -> Bool {
        let added = set(urls + list)
        gathered = gathered || added
        return added
    }

    public mutating func remove(_ url: URL) -> Bool { set(urls.filter { $0 != url }) }

    public mutating func replace(_ old: URL, with new: URL, keepsPreview: Bool) -> Bool {
        guard let index = urls.firstIndex(of: old) else { return false }
        if !urls.contains(new) {
            state.moveSpoiler(from: old, to: new)
            previews[new.path] = keepsPreview ? previews[old.path] : nil
        }
        var list = urls
        list[index] = new
        return set(list)
    }

    public func moved(from: Int, to: Int) -> [URL]? {
        guard urls.indices.contains(from), urls.indices.contains(to), from != to else { return nil }
        var list = urls
        list.insert(list.remove(at: from), at: to)
        return list
    }

    public mutating func setPreview(_ preview: String?, for path: String) -> Bool {
        defer { previews[path] = preview }
        return previews[path] != preview
    }

    public mutating func request() -> Request? {
        var next = Request(urls: urls, state: state, previews: previews)
        next.revision = requested?.revision ?? 0
        guard next != requested else { return nil }
        next.revision += 1
        requested = next
        return next
    }

    public func isCurrent(_ request: Request) -> Bool { request.urls == urls && request == requested }
}
