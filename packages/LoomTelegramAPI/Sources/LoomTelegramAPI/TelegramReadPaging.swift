import LoomCore

public enum TelegramReadOffsetCursor {
    public static let maxOffset = 100_000

    public static func token(_ offset: Int) -> String {
        "o:\(offset)"
    }

    public static func offset(_ token: String?) -> Int32? {
        guard let token, token.hasPrefix("o:"), let value = Int32(token.dropFirst(2)),
              value >= 0, Int(value) <= maxOffset else { return nil }
        return value
    }
}

extension TelegramReadSource {
    public var isPaged: Bool {
        parameters.contains { $0.name == "cursor" }
    }
}

public enum TelegramReadPaging {
    public static func normalized(_ value: Value) -> Value {
        guard case var .record(fields) = value else { return value }
        if fields["items"] == nil, let messages = fields["messages"] {
            fields["items"] = messages
        }
        guard fields["items"] != nil else { return value }
        var nextCursor = fields["nextCursor"] ?? .null
        if nextCursor == .null, case let .int(offset)? = fields["nextOffset"] {
            nextCursor = .string(TelegramReadOffsetCursor.token(offset))
        }
        if nextCursor == .null, case let .string(earlier)? = fields["earlierCursor"] {
            nextCursor = .string(earlier)
        }
        fields["nextCursor"] = nextCursor
        if fields["hasEarlier"] == nil {
            fields["hasEarlier"] = .bool(nextCursor != .null)
        }
        if fields["hasLater"] == nil {
            fields["hasLater"] = .bool(false)
        }
        return .record(fields)
    }
}
