public struct RowKey: Hashable, Comparable, Codable {
    public let raw: Int64

    public init(_ raw: Int64) {
        self.raw = raw
    }

    public static func < (a: RowKey, b: RowKey) -> Bool {
        a.raw < b.raw
    }
}

public struct RowFlags: OptionSet, Hashable, Codable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let notAnchorable = RowFlags(rawValue: 1 << 0)
    public static let dateHeader = RowFlags(rawValue: 1 << 1)
    public static let unreadDivider = RowFlags(rawValue: 1 << 2)
    public static let sponsored = RowFlags(rawValue: 1 << 3)

    public static let readingExcluded: RowFlags = [.notAnchorable, .dateHeader, .unreadDivider]
}

public struct HistoryOrder: Hashable, Codable {
    public var major: Int64
    public var minor: Int32

    public init(major: Int64, minor: Int32 = 0) {
        self.major = major
        self.minor = minor
    }
}

public struct RowSpec: Hashable, Codable {
    public static let maxHeightPx: Px = Px(Int32.max)

    public var key: RowKey
    public var heightPx: Px {
        didSet {
            heightPx = RowSpec.storableHeight(heightPx)
        }
    }
    public var flags: RowFlags
    public var order: HistoryOrder?
    public var location: ChangeLocation

    public init(key: RowKey, heightPx: Px, flags: RowFlags = [], order: HistoryOrder?, location: ChangeLocation = .end) {
        self.key = key
        self.heightPx = RowSpec.storableHeight(heightPx)
        self.flags = flags
        self.order = order
        self.location = location
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case heightPx
        case flags
        case order
        case location
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedHeight = try container.decode(Px.self, forKey: .heightPx)
        guard (0...RowSpec.maxHeightPx).contains(decodedHeight) else {
            throw DecodingError.dataCorruptedError(forKey: .heightPx, in: container, debugDescription: "row height \(decodedHeight) px is outside 0...\(RowSpec.maxHeightPx)")
        }
        key = try container.decode(RowKey.self, forKey: .key)
        heightPx = decodedHeight
        flags = try container.decode(RowFlags.self, forKey: .flags)
        order = try container.decodeIfPresent(HistoryOrder.self, forKey: .order)
        location = try container.decode(ChangeLocation.self, forKey: .location)
    }

    public static func storableHeight(_ heightPx: Px) -> Px {
        min(max(heightPx, 0), maxHeightPx)
    }
}
