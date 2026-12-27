import LoomCore

public struct PreviewSenderDelivery: Equatable {
    public struct Part: Equatable {
        public let items: Range<Int>, isAlbum: Bool, paid: [Range<Int>]
    }

    public let leading: Bool, parts: [Part]

    init?(_ value: Value, count: Int, isPaid: Bool) {
        guard count >= 0, case let .record(fields) = value, case let .bool(album)? = fields["album"],
              case let .bool(leading)? = fields["leading"], let size = fields["stride"]?.asInt, size > 0,
              album && isPaid ? size <= 10 : size >= count else { return nil }
        self.leading = leading
        parts = stride(from: 0, to: max(1, count), by: size).map { offset in
            let items = offset ..< (offset + min(size, count - offset))
            return Part(items: items, isAlbum: album && !isPaid, paid: isPaid ? (album ? [items] : items.map { $0 ..< $0 + 1 }) : [])
        }
    }
}
