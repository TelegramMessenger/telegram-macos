import LoomCore

public protocol LoomAttachmentDraft: AnyObject {
    func observeDraft(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void
    func prepareSend(event: String, call: LoomCall)
    func send(event: String, silent: Bool, schedule: String, asSpoiler: Bool?, viaName: String, call: LoomCall)
}

public struct LoomAttachmentDelivery {
    public let album: Bool
    public let leading: Bool
    public let parts: [(range: Range<Int>, caption: Bool)]

    public init?(_ value: Value, count: Int) {
        guard count >= 0, case let .record(fields) = value, case let .bool(album)? = fields["album"],
              case let .bool(leading)? = fields["leading"], let size = fields["stride"]?.asInt, size > 0,
              album ? size <= 10 : size >= count, let selection = fields["captionItem"] else { return nil }
        let item = selection.asInt
        guard selection == .null || item.map({ (0 ..< count).contains($0) }) == true else { return nil }
        self.album = album
        self.leading = leading
        self.parts = stride(from: 0, to: max(1, count), by: size).map { offset in
            let range = offset ..< (offset + min(size, count - offset))
            return (range, item.map(range.contains) ?? true)
        }
    }
}
