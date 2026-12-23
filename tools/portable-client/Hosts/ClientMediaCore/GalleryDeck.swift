public final class GalleryDeck<ID: Hashable, Page> {
    public private(set) var ids: [ID]
    public private(set) var index = 0
    public private(set) var pages: [ID: Page] = [:]
    private let make: (ID) -> Page
    private var isListed = false

    public init?(_ ids: [ID], current: ID, make: @escaping (ID) -> Page) {
        guard let index = ids.firstIndex(of: current) else { return nil }
        (self.ids, self.index, self.make) = (ids, index, make)
        load()
    }

    public var id: ID? { ids.indices.contains(index) ? ids[index] : nil }
    public var hasPrevious: Bool { index > 0 }
    public var hasNext: Bool { index + 1 < ids.count }

    @discardableResult public func move(_ step: Int) -> Bool {
        let target = min(max(0, index + step), max(0, ids.count - 1))
        guard target != index else { return false }
        index = target
        load()
        return true
    }

    public func replace(_ list: [ID]) {
        guard let id, isListed || list.contains(id) else { return }
        let near = Array(ids[index...]) + ids[..<index].reversed()
        guard let place = near.lazy.compactMap({ list.firstIndex(of: $0) }).first else { return close() }
        (ids, index, isListed) = (list, place, true)
        load()
    }

    public func close() { (ids, index, pages) = ([], 0, [:]) }

    private func load() {
        let near = ids[max(0, index - 1) ..< min(ids.count, index + 2)]
        pages = pages.filter { near.contains($0.key) }
        for id in near where pages[id] == nil { pages[id] = make(id) }
    }
}
