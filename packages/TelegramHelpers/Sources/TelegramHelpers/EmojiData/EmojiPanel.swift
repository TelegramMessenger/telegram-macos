import Foundation
import TelegramRust

public struct EmojiPanel: Codable, Equatable {
    public let categories: [[String]]

    public init(categories: [[String]]) {
        self.categories = categories
    }

    public static func build(ordering: EmojiOrdering, inventory: EmojiFontInventory) -> EmojiPanel {
        let empty = EmojiPanel(categories: [])
        var input = ordering.wire
        input.append(littleEndian: UInt32(clamping: inventory.sequences.count))
        for value in inventory.sequences { input.append(counted: value.utf8) }
        guard let bytes = telegram_emoji_panel(0, input, input.count).bytes else { return empty }
        var reply = TelegramRustReader(bytes)
        var categories = [[String]]()
        for _ in EmojiCategory.allCases {
            guard let count = reply.items(of: 4) else { return empty }
            let row = (0 ..< count).compactMap { _ in reply.string() }
            guard row.count == count else { return empty }
            categories.append(row)
        }
        return reply.offset == bytes.count ? EmojiPanel(categories: categories) : empty
    }
}

public final class EmojiPanelStore {
    public static let shared = EmojiPanelStore()

    private let lock = NSLock()
    private var current: EmojiPanel?
    private var cachedOrdering: EmojiOrdering?
    private let directory: URL
    private let osBuild: () -> String
    private let enumerate: (EmojiOrdering) -> EmojiFontInventory

    public convenience init(directory: URL? = nil, osBuild: @escaping () -> String = EmojiPanelStore.systemBuild) {
        self.init(directory: directory, osBuild: osBuild, enumerate: { EmojiFontInventory.load($0, panelOnly: true) })
    }

    public init(directory: URL? = nil, osBuild: @escaping () -> String = EmojiPanelStore.systemBuild, enumerate: @escaping (EmojiOrdering) -> EmojiFontInventory) {
        if let directory = directory {
            self.directory = directory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directory = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "telegram").appendingPathComponent("emoji-panel")
        }
        self.osBuild = osBuild
        self.enumerate = enumerate
    }

    public static func systemBuild() -> String {
        ProcessInfo.processInfo.operatingSystemVersionString.filter { $0.isASCII && ($0.isNumber || $0.isLetter || $0 == ".") }
    }

    private var remoteOrderingURL: URL {
        return self.directory.appendingPathComponent("ordering.json")
    }

    private var remoteSignatureURL: URL {
        return self.directory.appendingPathComponent("ordering.sig")
    }

    private func orderingLocked() -> EmojiOrdering {
        if let cached = self.cachedOrdering {
            return cached
        }
        let resolved: EmojiOrdering
        if let data = try? Data(contentsOf: self.remoteOrderingURL), let signature = try? Data(contentsOf: self.remoteSignatureURL), let remote = try? EmojiOrdering.remote(data: data, signature: signature, newerThan: EmojiOrdering.bundled.version) {
            resolved = remote
        } else {
            resolved = .bundled
        }
        self.cachedOrdering = resolved
        return resolved
    }

    public var ordering: EmojiOrdering {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.orderingLocked()
    }

    public var installedVersion: Int {
        return self.ordering.version
    }

    @discardableResult
    public func installRemoteOrdering(data: Data, signature: Data) throws -> EmojiOrdering {
        return try self.installRemoteOrdering(data: data, signature: signature, publicKey: EmojiOrdering.publicKey)
    }

    @discardableResult
    func installRemoteOrdering(data: Data, signature: Data, publicKey: Data) throws -> EmojiOrdering {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let ordering = try EmojiOrdering.remote(data: data, signature: signature, publicKey: publicKey, newerThan: self.orderingLocked().version)
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        try data.write(to: self.remoteOrderingURL, options: .atomic)
        try signature.write(to: self.remoteSignatureURL, options: .atomic)
        self.cachedOrdering = ordering
        self.current = nil
        return ordering
    }

    func cacheURL(for ordering: EmojiOrdering) -> URL {
        let build = self.osBuild().filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        return self.directory.appendingPathComponent("panel-\(build)-\(ordering.version)-\(ordering.fingerprint).json")
    }

    public func panel() -> EmojiPanel {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let current = self.current {
            return current
        }
        let ordering = self.orderingLocked()
        let url = self.cacheURL(for: ordering)
        if let data = try? Data(contentsOf: url), let cached = try? JSONDecoder().decode(EmojiPanel.self, from: data), cached.categories.count == EmojiCategory.allCases.count {
            self.current = cached
            return cached
        }
        let panel = EmojiPanel.build(ordering: ordering, inventory: self.enumerate(ordering))
        guard !panel.categories.isEmpty else { return panel }
        if let data = try? JSONEncoder().encode(panel) {
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            if let stale = try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil) {
                for file in stale where file.lastPathComponent.hasPrefix("panel-") {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            try? data.write(to: url, options: .atomic)
        }
        self.current = panel
        return panel
    }

    public func warm() {
        DispatchQueue.global(qos: .utility).async {
            _ = self.panel()
        }
    }
}
