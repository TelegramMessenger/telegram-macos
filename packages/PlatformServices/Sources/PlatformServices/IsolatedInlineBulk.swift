import Foundation

public struct IsolatedInlineBulk {
    public static let maximumBytes = IsolatedFrame.maximumPayloadBytes - (1 << 20)
    public let head: Data
    private let bytes: Data

    public init?(_ message: IsolatedMessage) {
        guard message.attachments.isEmpty, let parts = IsolatedReader.read(message.data, { reader -> (Data, Data) in
            let head = try reader.slice(maximum: message.data.count)
            try reader.check(try reader.bool())
            return (head, try reader.slice(maximum: message.data.count))
        }) else { return nil }
        (head, bytes) = parts
    }

    public var count: Int { bytes.count }
    public func copyBytes() -> Data? { bytes.subdata(in: bytes.startIndex ..< bytes.endIndex) }

    public static func message(head: Data, bulk: Data) -> IsolatedMessage {
        var writer = IsolatedWriter(capacity: head.count + bulk.count + 9)
        writer.put(head)
        writer.put(true)
        writer.put(bulk)
        return IsolatedMessage(writer.data)
    }
}

#if !os(macOS)
public typealias IsolatedBulkMessage = IsolatedInlineBulk

public extension IsolatedMessage {
    static let maximumInlineBytes = IsolatedInlineBulk.maximumBytes

    init?(bulk bytes: Data) {
        guard bytes.count <= Self.maximumInlineBytes else { return nil }
        self.init(bytes)
    }

    init(head: Data, bulk: Data) { self = IsolatedInlineBulk.message(head: head, bulk: bulk) }

    var bulkCount: Int? { attachments.isEmpty && data.count <= Self.maximumInlineBytes ? data.count : nil }
    func copyBulk() -> Data? { bulkCount.map { _ in data } }
}
#endif
