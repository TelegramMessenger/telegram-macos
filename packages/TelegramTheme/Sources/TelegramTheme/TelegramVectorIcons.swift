import AppKit
import LoomCore
import LoomUI

public enum TelegramVectorIcons {
    private static let lock = NSLock()
    private static var images: [String: NSImage] = [:]
    private static var skinIcons: LoomIconSet?
    private static let scopeKey = "TelegramVectorIcons.scope"

    public static let table: LoomVectorTable? = {
        guard let url = Bundle.module.url(forResource: "icons", withExtension: "lvt", subdirectory: "Icons"), let data = try? Data(contentsOf: url) else { return nil }
        return try? LoomVectorTable(bytes: [UInt8](data))
    }()

    public static var skin: LoomIconSet? {
        lock.lock()
        defer { lock.unlock() }
        return skinIcons
    }

    @discardableResult
    public static func apply(skin icons: LoomIconSet?) -> Bool {
        let set = icons?.table.count == 0 ? nil : icons
        lock.lock()
        defer { lock.unlock() }
        guard set !== skinIcons else { return false }
        skinIcons = set
        return true
    }

    public static func bundled<T>(_ body: () throws -> T) rethrows -> T {
        try scoped(NSNull(), body)
    }

    public static func drawing<T>(with icons: LoomIconSet, _ body: () throws -> T) rethrows -> T {
        try scoped(icons, body)
    }

    private static func scoped<T>(_ scope: AnyObject, _ body: () throws -> T) rethrows -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[scopeKey]
        dictionary[scopeKey] = scope
        defer { dictionary[scopeKey] = previous }
        return try body()
    }

    public static var activeSkin: LoomIconSet? {
        guard let skin else { return nil }
        switch Thread.current.threadDictionary[scopeKey] {
        case is NSNull: return nil
        case let pinned as LoomIconSet: return pinned
        default: return skin
        }
    }

    public static func skinImage(named name: String) -> NSImage? {
        activeSkin?.image(named: name)
    }

    public static func image(named name: String) -> NSImage? {
        let bundled = table?.contains(name) == true
        lock.lock()
        guard skinIcons != nil else {
            defer { lock.unlock() }
            return bundled ? cachedImage(named: name) : nil
        }
        lock.unlock()
        if let image = activeSkin?.image(named: name) { return image }
        return bundled ? bundledImage(named: name) : nil
    }

    public static func bundledImage(named name: String) -> NSImage? {
        guard table?.contains(name) == true else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cachedImage(named: name)
    }

    private static func cachedImage(named name: String) -> NSImage? {
        guard let table else { return nil }
        if let hit = images[name] {
            return hit
        }
        guard let vector = table.vector(named: name), let image = LoomIconRaster.shared.nsImage(vector, scaling: table.scaling(named: name) ?? .vector) else { return nil }
        images[name] = image
        return image
    }

    public static func named(_ name: String) -> NSImage? {
        image(named: name) ?? NSImage(named: name)
    }

    public static func bundledNamed(_ name: String) -> NSImage? {
        bundledImage(named: name) ?? NSImage(named: name)
    }
}
