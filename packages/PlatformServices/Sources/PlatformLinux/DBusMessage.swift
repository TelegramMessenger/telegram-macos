import Foundation

public struct DBusMessage: Equatable {
    public enum Kind: UInt8 {
        case call = 1
        case reply = 2
        case error = 3
        case signal = 4
    }

    public var kind: Kind
    public var serial: UInt32 = 0
    public var expectsReply = true
    public var path: String?
    public var interface: String?
    public var member: String?
    public var errorName: String?
    public var replySerial: UInt32?
    public var destination: String?
    public var sender: String?
    public var body: [DBusValue] = []

    public init(_ kind: Kind) { self.kind = kind }

    private static let maximumSize = 1 << 27

    public func encoded() -> [UInt8] {
        var fields: [DBusValue] = []
        func add(_ code: UInt8, _ value: DBusValue?) {
            if let value = value { fields.append(.structure([.byte(code), .variant(value)])) }
        }
        add(1, path.map(DBusValue.objectPath))
        add(2, interface.map(DBusValue.string))
        add(3, member.map(DBusValue.string))
        add(4, errorName.map(DBusValue.string))
        add(5, replySerial.map(DBusValue.uint32))
        add(6, destination.map(DBusValue.string))
        add(7, sender.map(DBusValue.string))
        if !body.isEmpty { add(8, .signature(body.map(\.signature).joined())) }
        var content = DBusWriter()
        body.forEach { content.write($0) }
        var writer = DBusWriter()
        writer.append([UInt8(ascii: "l"), kind.rawValue, expectsReply ? 0 : 1, 1])
        writer.integer(UInt32(content.bytes.count))
        writer.integer(serial)
        writer.write(.array(of: "(yv)", fields))
        writer.align(8)
        writer.append(content.bytes)
        return writer.bytes
    }

    /// The full length of the message at the start of `bytes`, or nil until its fixed header has arrived.
    static func length(_ bytes: [UInt8]) throws -> Int? {
        guard bytes.count >= 16 else { return nil }
        var reader = DBusReader(bytes, bigEndian: try isBigEndian(bytes), position: 4)
        let body = Int(try reader.integer(UInt32.self))
        _ = try reader.integer(UInt32.self)
        let fields = Int(try reader.integer(UInt32.self))
        let length = 16 + (fields + 7) / 8 * 8 + body
        guard length <= maximumSize else { throw DBusError.malformed }
        return length
    }

    /// Returns nil for a message kind this client does not know, which the specification says to ignore.
    public static func decoded(_ bytes: [UInt8]) throws -> DBusMessage? {
        let bigEndian = try isBigEndian(bytes)
        guard bytes.count >= 16, bytes[3] == 1 else { throw DBusError.malformed }
        guard let kind = Kind(rawValue: bytes[1]) else { return nil }
        var message = DBusMessage(kind)
        message.expectsReply = bytes[2] & 1 == 0
        var reader = DBusReader(bytes, bigEndian: bigEndian, position: 8)
        message.serial = try reader.integer()
        var signature = ""
        for case let .structure(field) in try reader.values("a(yv)")[0].elements ?? [] {
            guard case let .byte(code) = field[0], case let .variant(value) = field[1] else { throw DBusError.malformed }
            switch (code, value) {
            case let (1, .objectPath(text)): message.path = text
            case let (2, .string(text)): message.interface = text
            case let (3, .string(text)): message.member = text
            case let (4, .string(text)): message.errorName = text
            case let (5, .uint32(serial)): message.replySerial = serial
            case let (6, .string(text)): message.destination = text
            case let (7, .string(text)): message.sender = text
            case let (8, .signature(text)): signature = text
            case (1...8, _): throw DBusError.malformed
            default: break
            }
        }
        try reader.align(8)
        var body = DBusReader(Array(bytes[reader.position...]), bigEndian: bigEndian)
        message.body = try body.values(signature)
        return message
    }

    private static func isBigEndian(_ bytes: [UInt8]) throws -> Bool {
        switch bytes.first {
        case UInt8(ascii: "l"): return false
        case UInt8(ascii: "B"): return true
        default: throw DBusError.malformed
        }
    }
}
