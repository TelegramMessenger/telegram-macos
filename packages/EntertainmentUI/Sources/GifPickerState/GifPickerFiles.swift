package struct GifPickerFiles<Media> {
    private var feeds: [String: [String: Media]] = [:]
    private var menu: (String, Media)?
    private var drag: (String, Media)?

    package init() {}
    package mutating func bind(_ key: String, _ files: [String: Media], _ replace: Bool) {
        if replace { feeds[key] = files }
        else { feeds[key, default: [:]].merge(files) { _, new in new } }
    }

    package mutating func retainFeeds(_ keys: Set<String>) { feeds = feeds.filter { keys.contains($0.key) } }
    package mutating func dropFeed(_ key: String) { feeds[key] = nil }
    package mutating func release() { self = Self() }
    package func file(_ id: String) -> Media? {
        for files in feeds.values { if let file = files[id] { return file } }
        if menu?.0 == id { return menu?.1 }
        return drag?.0 == id ? drag?.1 : nil
    }

    package func media(_ name: String) -> Media? { name.hasPrefix("gif:") ? file(String(name.dropFirst(4))) : nil }
    package mutating func pinMenu(_ id: String) { menu = file(id).map { (id, $0) } }
    package mutating func pinDrag(_ id: String, _ file: Media, ended: Bool) { drag = ended ? nil : (id, file) }
}
