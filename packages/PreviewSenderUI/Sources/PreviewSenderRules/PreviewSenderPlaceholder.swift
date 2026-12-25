import Foundation

public enum PreviewSenderPlaceholder {
    private static let extensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif"]

    public static func isPicture(extension name: String, mime: @autoclosure () -> String) -> Bool {
        guard extensions.contains(name.lowercased()) else { return false }
        let mime = mime()
        return mime.hasPrefix("image/") && !mime.hasPrefix("image/webp") && !mime.hasSuffix("gif")
    }

    public static func size(width: Int, height: Int, orientation: Int, limit: CGFloat) -> CGSize? {
        guard width > 0, height > 0, (1 ... 8).contains(orientation) else { return nil }
        var size = orientation >= 5 ? CGSize(width: CGFloat(height), height: CGFloat(width)) : CGSize(width: CGFloat(width), height: CGFloat(height))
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
