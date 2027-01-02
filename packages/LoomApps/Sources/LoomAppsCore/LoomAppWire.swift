import Foundation
import LoomApp
import LoomStore
import TelegramRust

public enum LoomAppMessage: String, CaseIterable {
    case hello, document, diagnostic, emit, complete, reply, theme, probe, tap, quit
    case ready, subscribe, unsubscribe, call, cancel, probeResult, log

    public var fromTelegram: Bool { LoomAppWire.codes[self].map { $0 < 10 } == true }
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
    public func bool(_ key: String) -> Bool? { if case let .bool(value)? = fields[key] { return value } else { return nil } }

    public func pack(op: UInt8) -> [UInt8]? {
        guard let code = LoomAppWire.codes[message],
              let encoded = LoomStoreCodec.encode(.record(LoomRecord(fields)), limit: LoomAppWire.maximumHeaderBytes) else { return nil }
        var input: [UInt8] = [op, code]
        input.append(counted: encoded)
        return input
    }
}

enum LoomAppWireError: Error, Equatable { case tooLarge, malformed }

enum LoomAppWire {
    static let maximumHeaderBytes = 4 << 20
    static let maximumBlobBytes = 4 << 20
    static let maximumFieldCount = 16
    static let codes = Dictionary(uniqueKeysWithValues: LoomAppMessage.allCases.enumerated().map { ($1, UInt8($0)) })

    static func pack(_ frame: LoomAppFrame, op: UInt8) -> [UInt8]? { frame.pack(op: op).map { $0 + frame.blob } }

    static func encode(_ frame: LoomAppFrame) -> Data? {
        pack(frame, op: 0).flatMap { LoomAppManifest.answer(4, $0).map(Data.init) }
    }

    static func decode(header: Data, blob: Data) throws -> LoomAppFrame {
        var input: [UInt8] = [1]
        input.append(counted: header)
        input.append(contentsOf: blob)
        guard let frame = try readFrames(LoomAppManifest.answer(4, input)).first else { throw LoomAppWireError.malformed }
        return frame
    }

    static func readFrames(_ bytes: [UInt8]?) throws -> [LoomAppFrame] {
        guard let bytes else { throw LoomAppWireError.malformed }
        var reader = TelegramRustReader(bytes)
        guard let status = reader.u8() else { throw LoomAppWireError.malformed }
        if status == 1 { throw LoomAppWireError.tooLarge }
        guard status == 0, let count = reader.count() else { throw LoomAppWireError.malformed }
        return try (0 ..< count).map { _ in
            guard let code = reader.u8(), Int(code) < LoomAppMessage.allCases.count,
                  let encoded = reader.slice(), case let .record(fields)? = LoomStoreCodec.decode(Data(encoded)),
                  let blob = reader.slice() else { throw LoomAppWireError.malformed }
            return LoomAppFrame(LoomAppMessage.allCases[Int(code)], fields.dictionary, blob: Data(blob))
        }
    }
}

final class LoomAppFrameReader {
    private let handle: UInt64 = {
        guard let id = telegram_loom_app_manifest(4, [2], 1).object else { preconditionFailure() }
        return id
    }()

    deinit { _ = loom_bridge_free(handle) }
    func append(_ data: Data) throws -> [LoomAppFrame] { try LoomAppWire.readFrames(LoomAppManifest.answer((handle << 3) | 4, Array(data))) }
}
