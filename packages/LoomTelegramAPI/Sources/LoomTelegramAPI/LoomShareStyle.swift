import LoomCore

public struct LoomShareStyle: Equatable {
    public enum Symbol: Equatable {
        case text(String)
        case custom(Int64)

        public var value: Value {
            switch self {
            case let .text(text): return ["text": .string(text)]
            case let .custom(id): return ["id": .string(String(id))]
            }
        }
    }

    public let kind: String
    public let colorId: Int32?, backdropId: Int32?
    public let themeId: String?
    public let giftId: Int64?
    public let emoji: [Symbol]
    public let gifts: [Int64]
    public let placeholder: Bool, loaded: Bool, ready: Bool, animated: Bool
    public let removeFee: Bool, expires: Bool

    public init?(_ value: Value) {
        guard case let .record(fields) = value, let kind = fields["kind"]?.asString, ["color", "gift", "emoji"].contains(kind),
              let symbols = fields["emoji"]?.asList, symbols.count <= 6,
              let ids = fields["gifts"]?.asList, ids.count <= 100000 else { return nil }
        self.kind = kind
        emoji = symbols.compactMap { value -> Symbol? in
            guard case let .record(item) = value else { return nil }
            if let text = item["text"]?.asString, !text.isEmpty, text.utf8.count <= 128 { return .text(text) }
            if let key = item["id"]?.asString, let id = Int64(key), id != 0 { return .custom(id) }
            return nil
        }
        gifts = ids.compactMap { $0.asString.flatMap { Int64($0) } }
        giftId = fields["giftId"]?.asString.flatMap { Int64($0) }
        colorId = fields["colorId"]?.asInt.flatMap(Int32.init(exactly:))
        backdropId = fields["backdropId"]?.asInt.flatMap(Int32.init(exactly:))
        themeId = fields["themeId"]?.asString
        guard emoji.count == symbols.count, gifts.count == ids.count, (themeId?.utf8.count ?? 0) <= 256,
              kind != "gift" || giftId != nil else { return nil }
        placeholder = fields["placeholder"] == true
        loaded = fields["loaded"] == true
        ready = fields["ready"] == true
        animated = fields["animated"] == true
        removeFee = fields["removeFee"] == true
        expires = fields["expires"] == true
    }
}
