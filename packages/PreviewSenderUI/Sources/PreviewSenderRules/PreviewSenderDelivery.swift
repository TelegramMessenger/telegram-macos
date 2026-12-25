import LoomCore

public struct PreviewSenderDelivery: Equatable {
    public struct Part: Equatable {
        public let items: Range<Int>, takesCaption: Bool, isAlbum: Bool, paid: [Range<Int>], spoilers: Set<Int>
    }

    public let leading: Bool, parts: [Part]

    init?(_ value: Value, count: Int, isPaid: Bool, spoilers: [Bool]) {
        guard count >= 0, case let .record(fields) = value, case let .bool(album)? = fields["album"],
              case let .bool(leading)? = fields["leading"], let size = fields["stride"]?.asInt, size > 0,
              album ? size <= 10 : size >= count, let selection = fields["captionItem"] else { return nil }
        let item = selection.asInt
        guard selection == .null || item.map({ (0 ..< count).contains($0) }) == true else { return nil }
        self.leading = leading
        parts = stride(from: 0, to: max(1, count), by: size).map { offset in
            let items = offset ..< (offset + min(size, count - offset))
            let hidden = items.filter { spoilers.indices.contains($0) && spoilers[$0] }.map { $0 - offset }
            return Part(items: items, takesCaption: item.map(items.contains) ?? true, isAlbum: album && !isPaid,
                        paid: isPaid ? (album ? [items] : items.map { $0 ..< $0 + 1 }) : [], spoilers: Set(hidden))
        }
    }
}
