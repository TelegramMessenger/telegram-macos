import Foundation

public struct EmojiPanel: Codable, Equatable {
    public let categories: [[String]]

    public init(categories: [[String]]) {
        self.categories = categories
    }

    public static func build(ordering: EmojiOrdering, inventory: EmojiFontInventory) -> EmojiPanel {
        var categories = [[String]](repeating: [], count: ordering.categories.count)
        let orderedCount = ordering.categories.reduce(0) { $0 + $1.count }
        var known = Set<String>(minimumCapacity: orderedCount + ordering.excluded.count)
        var firstScalarCategory = [UInt32: Int](minimumCapacity: orderedCount)
        for (index, values) in ordering.categories.enumerated() {
            categories[index].reserveCapacity(values.count)
            for value in values {
                let key = EmojiOrdering.key(value)
                known.insert(key)
                if inventory.sequences[key] != nil {
                    categories[index].append(value)
                }
                if let first = value.unicodeScalars.first, firstScalarCategory[first.value] == nil {
                    firstScalarCategory[first.value] = index
                }
            }
        }
        for value in ordering.excluded {
            known.insert(EmojiOrdering.key(value))
        }
        let unknown = inventory.sequences
            .compactMap { key, value in !known.contains(key) && isPanelCandidate(value) ? value : nil }
            .sorted { lhs, rhs in lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars) }
        for value in unknown {
            categories[inferCategory(value, firstScalarCategory: firstScalarCategory).rawValue].append(value)
        }
        return EmojiPanel(categories: categories)
    }

    static func isPanelCandidate(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            if (0x1F3FB ... 0x1F3FF).contains(scalar.value) {
                return false
            }
        }
        return true
    }

    public static func inferCategory(_ value: String, firstScalarCategory: [UInt32: Int]) -> EmojiCategory {
        let scalars = value.unicodeScalars
        guard let first = scalars.first?.value else {
            return .symbols
        }
        if scalars.allSatisfy({ (0x1F1E6 ... 0x1F1FF).contains($0.value) }) || first == 0x1F3F3 || first == 0x1F3F4 {
            return .flags
        }
        if let index = firstScalarCategory[first], let category = EmojiCategory(rawValue: index) {
            return category
        }
        switch first {
        case 0x1F600 ... 0x1F64F, 0x1F910 ... 0x1F92F, 0x1F970 ... 0x1F97F, 0x1F9D0 ... 0x1F9DF, 0x1FAC0 ... 0x1FACF, 0x1FAE0 ... 0x1FAFF:
            return .people
        case 0x1F400 ... 0x1F43F, 0x1F980 ... 0x1F9AF, 0x1FAB0 ... 0x1FABF:
            return .animals
        case 0x1F330 ... 0x1F37F, 0x1F950 ... 0x1F96F, 0x1FAD0 ... 0x1FADF:
            return .food
        case 0x1F380 ... 0x1F3CF, 0x1F93A ... 0x1F94F, 0x1FA80 ... 0x1FA8F:
            return .activity
        case 0x1F680 ... 0x1F6FF, 0x1F3D0 ... 0x1F3F0:
            return .travel
        case 0x1F4A0 ... 0x1F4FF, 0x1F500 ... 0x1F5FF, 0x1FA70 ... 0x1FA7F, 0x1FA90 ... 0x1FAAF:
            return .objects
        default:
            return .symbols
        }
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
        self.init(directory: directory, osBuild: osBuild, enumerate: { EmojiPanelStore.enumerateFont($0, panelOnly: true) })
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
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &buffer, &size, nil, 0)
        return String(cString: buffer) + "-" + ProcessInfo.processInfo.operatingSystemVersionString.filter { $0.isNumber || $0 == "." }
    }

    static func enumerateFont(_ ordering: EmojiOrdering, panelOnly: Bool) -> EmojiFontInventory {
        var canonical = [String: String](minimumCapacity: ordering.categories.reduce(0) { $0 + $1.count })
        for value in ordering.categories.joined() {
            canonical[EmojiOrdering.key(value)] = value
        }
        return EmojiFontInventory.load(canonical: canonical, panelOnly: panelOnly)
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
