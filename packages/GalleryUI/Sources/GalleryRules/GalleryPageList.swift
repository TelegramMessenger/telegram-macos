package func galleryOpening<Source, Page>(at index: Int, of sources: [Source], page: (Source) -> Page?) -> (pages: [(Int, Page)], selected: Int) {
    var pages: [(Int, Page)] = []
    var selected = 0
    for (offset, source) in sources.enumerated() {
        guard let page = page(source) else { continue }
        if offset < index { selected += 1 }
        pages.append((pages.count, page))
    }
    return (pages, selected)
}

package func galleryPageChanges<Page, ID: Hashable>(from old: [ID], to pages: [Page], id: (Page) -> ID) -> (deleted: [Int], inserted: [(Int, Page)]) {
    let places = Dictionary(old.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
    var kept: [Int] = []
    var inserted: [(Int, Page)] = []
    for (offset, page) in pages.enumerated() {
        if let place = places[id(page)], place > kept.last ?? -1 {
            kept.append(place)
        } else {
            inserted.append((offset, page))
        }
    }
    return (Set(old.indices).subtracting(kept).sorted(), inserted)
}

package struct GalleryPictureID<ID: Hashable>: Hashable, CustomStringConvertible {
    let id: ID
    let copy: Int
    package var description: String { "\(id)_\(copy)" }
}

package func galleryPictureIDs<ID: Hashable>(_ ids: [ID]) -> [GalleryPictureID<ID>] {
    var copies: [ID: Int] = [:]
    return ids.map { id in
        defer { copies[id, default: 0] += 1 }
        return GalleryPictureID(id: id, copy: copies[id, default: 0])
    }
}

package func galleryPageIndex<ID: Equatable>(showing shown: (id: ID, index: Int)?, in pages: [ID]) -> Int? {
    shown.map { shown in pages.firstIndex(of: shown.id) ?? max(0, min(shown.index, pages.count - 1)) }
}
