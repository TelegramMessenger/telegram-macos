package enum GalleryPages {
    package static func insertItems<Item>(_ inserted: [(Int, Item)], into items: inout [Item], removed: [Item], id: (Item) -> AnyHashable, register: (Item) -> Void) {
        items.reserveCapacity(items.count + inserted.count)
        var byId = [AnyHashable: Item](minimumCapacity: items.count + inserted.count)
        for item in removed.reversed() { byId[id(item)] = item }
        for item in items.reversed() { byId[id(item)] = item }
        for (index, candidate) in inserted {
            let key = id(candidate)
            let item = byId[key] ?? candidate
            byId[key] = item
            register(item)
            items.insert(item, at: min(index, items.count))
        }
    }

    package static func requestNeighbors(in items: [Any], selectedIndex: Int, including requestedIndex: Int? = nil, request: (Any) -> Void) {
        guard items.count > 1 else { return }
        request(items[min(max(selectedIndex - 1, 0), items.count - 1)])
        if let requestedIndex { request(items[requestedIndex]) }
        request(items[min(max(selectedIndex + 1, 0), items.count - 1)])
    }
}
