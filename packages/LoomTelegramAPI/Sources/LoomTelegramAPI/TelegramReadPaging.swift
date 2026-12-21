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

enum TelegramReadPaging {
    static func normalized(_ value: Value) -> Value {
        guard case var .record(fields) = value else { return value }
        if fields["items"] == nil {
            guard let messages = fields["messages"] else { return value }
            fields["items"] = messages
        }
        let cursor = fields["nextCursor"]
        var hasCursor = cursor != nil && cursor != .null
        if !hasCursor {
            if case let .int(offset)? = fields["nextOffset"] {
                fields["nextCursor"] = .string(TelegramReadOffsetCursor.token(offset))
                hasCursor = true
            } else if case let .string(earlier)? = fields["earlierCursor"] {
                fields["nextCursor"] = .string(earlier)
                hasCursor = true
            } else if cursor == nil {
                fields["nextCursor"] = .null
            }
        }
        if fields["hasEarlier"] == nil {
            fields["hasEarlier"] = .bool(hasCursor)
        }
        if fields["hasLater"] == nil {
            fields["hasLater"] = .bool(false)
        }
        return .record(fields)
    }
}
