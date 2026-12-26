import Foundation

public enum PreviewSenderPlaceholder {
    public static func isPhoto(mime: String) -> Bool { mime.hasPrefix("image/") && !mime.hasPrefix("image/webp") && !mime.hasSuffix("gif") }

    public static func isPhoto(_ size: CGSize) -> Bool { size.width / 10 < size.height - 2 && size.height >= 42 }

    public static func plan<ID: Hashable, Item, Placeholder>(_ changed: [Item], shown: Set<ID>, id: (Item) -> ID, placeholder: (Item) -> Placeholder?) -> (waiting: [(Item, Placeholder)], now: [Item]) {
        var seen = Set<ID>(), waiting: [(Item, Placeholder)] = [], now: [Item] = []
        for item in changed where seen.insert(id(item)).inserted {
            if !shown.contains(id(item)), let placeholder = placeholder(item) { waiting.append((item, placeholder)) } else { now.append(item) }
        }
        return (waiting, now)
    }
}

public struct PreviewSenderOriginals<ID: Hashable, Item> {
    private var items: [ID: Item] = [:]

    public init() {}

    public mutating func add(_ item: Item, id: ID) { items[id] = item }

    public mutating func keep(_ old: ID?, for new: ID?) {
        if let old, let new, let item = items.removeValue(forKey: old) { items[new] = item }
    }

    public func shown(_ item: Item, id: ID?) -> Item { id.flatMap { items[$0] } ?? item }

    public func isWaiting(_ item: Item, id: ID?) -> Bool {
        id.flatMap { items[$0] }.map { ($0 as AnyObject) === (item as AnyObject) } ?? false
    }
}
