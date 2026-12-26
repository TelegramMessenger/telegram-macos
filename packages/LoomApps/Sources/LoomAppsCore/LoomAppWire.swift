import Foundation
import LoomCore
import LoomStore

public enum LoomAppMessage: String, CaseIterable {
    case hello
    case document
    case diagnostic
    case emit
    case complete
    case reply
    case theme
    case probe
    case tap
    case quit
    case ready
    case subscribe
    case unsubscribe
    case call
    case cancel
    case probeResult
    case log

    public var fromTelegram: Bool {
        switch self {
        case .hello, .document, .diagnostic, .emit, .complete, .reply, .theme, .probe, .tap, .quit: return true
        case .ready, .subscribe, .unsubscribe, .call, .cancel, .probeResult, .log: return false
        }
    }
}

public struct LoomAppFrame: Equatable {
    public let message: LoomAppMessage
    public let fields: [String: Value]
    public let blob: Data

    public init(_ message: LoomAppMessage, _ fields: [String: Value] = [:], blob: Data = Data()) {
        self.message = message
        self.fields = fields
        self.blob = blob
    }

    public func int(_ key: String) -> Int? { fields[key]?.asInt }
    public func string(_ key: String) -> String? { fields[key]?.asString }
    public func list(_ key: String) -> [Value]? { fields[key]?.asList }

    public func bool(_ key: String) -> Bool? {
        guard case let .bool(value)? = fields[key] else { return nil }
        return value
    }
}

enum LoomAppWireError: Error, Equatable {
    case tooLarge
    case malformed
}

enum LoomAppWire {
    static let maximumHeaderBytes = 4 << 20
    static let maximumBlobBytes = 4 << 20
    static let maximumFieldCount = 16
    private static let prefixBytes = 8

    static func encode(_ frame: LoomAppFrame) -> Data? {
        guard frame.fields.count <= maximumFieldCount, frame.blob.count <= maximumBlobBytes else { return nil }
        let header = Value.record(["m": .string(frame.message.rawValue), "f": .record(LoomRecord(frame.fields))])
        guard let bytes = LoomStoreCodec.encode(header, limit: maximumHeaderBytes) else { return nil }
        var out = Data(capacity: prefixBytes + bytes.count + frame.blob.count)
        append(UInt32(bytes.count), to: &out)
        append(UInt32(frame.blob.count), to: &out)
        out.append(bytes)
        out.append(frame.blob)
        return out
    }

    static func decode(header: Data, blob: Data) throws -> LoomAppFrame {
        guard let value = LoomStoreCodec.decode(header), case let .record(record) = value, record.count == 2,
              let name = record["m"]?.asString, let message = LoomAppMessage(rawValue: name),
              case let .record(fields)? = record["f"], fields.count <= maximumFieldCount else { throw LoomAppWireError.malformed }
        return LoomAppFrame(message, fields.dictionary, blob: blob)
    }

    static func word(_ data: Data, at index: Int) -> Int {
        Int(data[index]) | Int(data[index + 1]) << 8 | Int(data[index + 2]) << 16 | Int(data[index + 3]) << 24
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        for shift in stride(from: 0, to: 32, by: 8) {
            data.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }
}

struct LoomAppFrameReader {
    private var buffer = Data()

    mutating func append(_ data: Data) throws -> [LoomAppFrame] {
        buffer.append(data)
        var frames: [LoomAppFrame] = []
        var cursor = buffer.startIndex
        while buffer.endIndex - cursor >= 8 {
            let headerLength = LoomAppWire.word(buffer, at: cursor)
            let blobLength = LoomAppWire.word(buffer, at: cursor + 4)
            guard headerLength > 0, headerLength <= LoomAppWire.maximumHeaderBytes,
                  blobLength >= 0, blobLength <= LoomAppWire.maximumBlobBytes else {
                buffer = Data()
                throw LoomAppWireError.tooLarge
            }
            let total = 8 + headerLength + blobLength
            guard buffer.endIndex - cursor >= total else { break }
            let headerEnd = cursor + 8 + headerLength
            let blob = blobLength == 0 ? Data() : buffer.subdata(in: headerEnd..<(cursor + total))
            guard let frame = try? LoomAppWire.decode(header: buffer[(cursor + 8)..<headerEnd], blob: blob) else {
                buffer = Data()
                throw LoomAppWireError.malformed
            }
            frames.append(frame)
            cursor += total
        }
        if cursor > buffer.startIndex {
            buffer = cursor < buffer.endIndex ? Data(buffer[cursor...]) : Data()
        }
        return frames
    }
}
