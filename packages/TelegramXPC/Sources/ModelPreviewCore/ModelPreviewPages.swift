import Foundation
@_exported import LoomModelPayload
import PlatformServices
import TelegramRust

package enum ModelPreviewRules {
    package static func ask(_ operation: UInt8, _ body: some Sequence<UInt8> = [], words: [UInt64] = [], on object: UInt64 = 0) -> [UInt8]? {
        var input = [operation]
        for word in words { input.append(littleEndian: word) }
        input.append(contentsOf: body)
        return telegram_helper_rules(object, input, input.count).bytes
    }

    package static func number(_ bytes: some Sequence<UInt8>) -> Int {
        Int(bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) })
    }
}

public enum ModelPreviewTrust: UInt32, CaseIterable {
    case standard = 1, plugin = 2

    package static let gltfFormats: Set<String> = ["gltf", "glb"]

    public var limits: ModelPreviewLimits { self == .plugin ? .plugin : .standard }
    package func allows(_ format: String) -> Bool { ModelPreviewRules.ask(62, format.utf8, on: UInt64(rawValue)) == [1] }
}

package struct ModelPreviewRequest {
    package static let open: UInt16 = 1, upload: UInt16 = 2, download: UInt16 = 3
    package static let messages = IsolatedMessageLimits.channels(maximumMessageBytes: ModelPreviewPages.size + ModelPreviewPages.headerBytes)
    package static let helper: IsolatedHelper = {
        var limits = IsolatedLimits()
        limits.idleTime = 60
        return IsolatedHelper(name: "ModelPreviewService", operations: [], limits: limits, messages: messages)
    }()

    package let trust: ModelPreviewTrust
    package let format: String
    package let count: Int
    package let maximumReplyBytes: Int
    package let encoded: Data

    package init?(trust: ModelPreviewTrust, format: String, count: Int) {
        guard let count = UInt32(exactly: count) else { return nil }
        var writer = IsolatedWriter()
        writer.put(trust.rawValue)
        writer.put(format)
        writer.put(count)
        self.init(writer.data)
    }

    private init?(_ wire: Data) {
        var reader = IsolatedReader(wire)
        guard let answer = ModelPreviewRules.ask(48, wire), let trust = try? ModelPreviewTrust(rawValue: reader.integer()),
              let format = try? reader.string(maximum: 4), let count = try? reader.integer(UInt32.self) else { return nil }
        self.trust = trust
        self.format = format
        self.count = Int(count)
        maximumReplyBytes = ModelPreviewRules.number(answer)
        encoded = wire
    }

    package static func read(_ data: Data) -> Self? { Self(data) }
}

package struct ModelPreviewPages {
    package static let size = 1 << 20
    package static let headerBytes = 3 * MemoryLayout<UInt32>.size
    private var bytes = Data()
    package private(set) var total: Int?
    package private(set) var isOverBudget = false
    private let maximum: Int
    private let ticket: ModelPreviewRemote.Ticket?

    package init(inputCount: Int) {
        maximum = inputCount
        total = inputCount
        ticket = nil
    }

    package init(maximum: Int, ticket: ModelPreviewRemote.Ticket) {
        self.maximum = maximum
        self.ticket = ticket
    }

    package var received: Int { bytes.count }
    package var complete: Data? { received == total ? bytes : nil }

    package static func page(_ data: Data, at offset: Int) -> Data { page(data.dropFirst(offset).prefix(size), at: offset, of: data.count) }

    package static func page(_ part: Data, at offset: Int, of count: Int) -> Data {
        var writer = IsolatedWriter(capacity: part.count + headerBytes)
        writer.put(UInt32(offset))
        writer.put(UInt32(count))
        writer.put(part)
        return writer.data
    }

    package mutating func append(_ data: Data) -> Bool {
        let part = data.dropFirst(Self.headerBytes)
        let words: [UInt64] = [ticket?.number ?? 0, UInt64(received), UInt64(clamping: maximum), total.map { UInt64($0) } ?? .max, UInt64(part.count)]
        guard let answer = ModelPreviewRules.ask(49, data.prefix(Self.headerBytes), words: words, on: ticket?.admission ?? 0), answer[0] != 0 else { return false }
        isOverBudget = answer[0] == 2
        guard !isOverBudget else { return false }
        let count = ModelPreviewRules.number(answer.dropFirst())
        total = count
        if bytes.isEmpty { bytes.reserveCapacity(count) }
        bytes.append(part)
        return true
    }

    package static func next(at offset: Int, done: Int, of total: Int?) -> (length: Int, mayGo: Bool)? {
        let words = [UInt64(offset), UInt64(done)] + (total.map { [UInt64($0)] } ?? [])
        return ModelPreviewRules.ask(50, words: words).map { (ModelPreviewRules.number($0.prefix(4)), $0[4] == 1) }
    }
}
