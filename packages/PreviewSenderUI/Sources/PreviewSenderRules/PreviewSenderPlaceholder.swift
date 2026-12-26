import Foundation

public enum PreviewSenderPlaceholder {
    private static let extensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "tif", "tiff"]

    public static func isPicture(extension name: String, mime: @autoclosure () -> String) -> Bool {
        guard extensions.contains(name.lowercased()) else { return false }
        let mime = mime()
        return mime.hasPrefix("image/") && !mime.hasPrefix("image/webp") && !mime.hasSuffix("gif")
    }

    public static func size(_ pixels: CGSize, limit: CGFloat) -> CGSize? {
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        var size = pixels
        let longest = max(size.width, size.height)
        if longest > limit {
            size = CGSize(width: max(1, (size.width * limit / longest).rounded()), height: max(1, (size.height * limit / longest).rounded()))
        }
        return size.width / 10 < size.height - 2 && size.height >= 42 ? size : nil
    }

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

    public func shown(_ item: Item, id: ID?) -> Item { id.flatMap { items[$0] } ?? item }

    public func isWaiting(_ item: Item, id: ID?) -> Bool {
        id.flatMap { items[$0] }.map { ($0 as AnyObject) === (item as AnyObject) } ?? false
    }
}
