import Foundation
import LoomWireBytes
import PlatformServices

package enum WidgetEngineCallback: Equatable {
    package enum Signal: UInt8, CaseIterable {
        case taskStarted = 1, taskCompleted, requestsFrame, loaded, watchesPublicData, ignoresPublicData, staysAtTop, staysAtBottom
    }

    package enum Message: UInt8, CaseIterable {
        case listen = 1, preventDefault, anim
    }

    package enum Bridge: String, CaseIterable {
        case ready, openLink, openTelegramLink, haptic

        func accepts(_ arguments: [String]) -> Bool {
            switch self {
            case .ready: return arguments.isEmpty
            case .openLink, .openTelegramLink: return arguments.count == 1 && arguments[0].lowercased().hasPrefix("https://")
            case .haptic: return arguments == ["selection"] || arguments.count == 2 && ["impact", "notification"].contains(arguments[0])
            }
        }
    }

    package enum Wallet: String, CaseIterable {
        case sendTransaction, signData
    }

    case signal(Signal)
    case message(Message, String)
    case ops(String, canvas: Data?)
    case binaryOps(words: Data, strings: Data, canvas: Data?)
    case query(id: Int, String)
    case log(level: String, String)
    case diagnostic(kind: String, String)
    case bridge(Bridge, [String])
    case copyText(String)
    case request(id: Int, data: String, wallet: Bool)
    case wallet(id: Int, Wallet, validUntil: Int?, fields: [String: String], messages: [[String: String]], data: String)
    case storage(local: [String: String]?, session: [String: String]?)
    case stats([Double])
    case morphed(call: Int, Bool)
    case evaluated(call: Int, String?)
    case died(String)

    private enum Tag: UInt8 {
        case signal = 1, message, ops, binaryOps, query, log, diagnostic, bridge, copyText, request, wallet, storage, stats, morphed, evaluated, died
    }

    package var record: Data {
        func encode(_ tag: Tag, _ values: WidgetWireValue...) -> Data { IsolatedWriter.payload([tag.rawValue] + values) }
        switch self {
        case let .signal(signal): return encode(.signal, signal.rawValue)
        case let .message(message, json): return encode(.message, message.rawValue, json)
        case let .ops(json, canvas): return encode(.ops, json, canvas)
        case let .binaryOps(words, strings, canvas): return encode(.binaryOps, words, strings, canvas)
        case let .query(id, json): return encode(.query, id, json)
        case let .log(level, text): return encode(.log, level, text)
        case let .diagnostic(kind, detail): return encode(.diagnostic, kind, detail)
        case let .bridge(method, arguments): return encode(.bridge, method.rawValue, arguments)
        case let .copyText(text): return encode(.copyText, text)
        case let .request(id, data, wallet): return encode(.request, id, data, wallet)
        case let .wallet(id, method, validUntil, fields, messages, data): return encode(.wallet, id, method.rawValue, validUntil, fields, messages, data)
        case let .storage(local, session): return encode(.storage, local, session)
        case let .stats(values): return encode(.stats, values)
        case let .morphed(call, isApplied): return encode(.morphed, call, isApplied)
        case let .evaluated(call, value): return encode(.evaluated, call, value)
        case let .died(reason): return encode(.died, reason)
        }
    }

    package init?(_ record: Data) {
        guard record.first != Tag.wallet.rawValue || record.count <= WidgetEngineLimits.message,
              let callback = IsolatedReader.read(record, Self.read) else { return nil }
        self = callback
    }

    private static func read(_ reader: inout IsolatedReader) throws -> Self {
        typealias Limits = WidgetEngineLimits
        switch try reader.tag(Tag.self) {
        case .signal: return .signal(try reader.tag())
        case .message: return .message(try reader.tag(), try reader.json())
        case .ops:
            let json = try reader.json(maximum: Limits.batch)
            return .ops(json, canvas: try reader.optional { try $0.bytes(maximum: Limits.batch - json.utf8.count) })
        case .binaryOps:
            let words = try reader.bytes(maximum: Limits.batch), strings = try reader.bytes(maximum: Limits.batch - words.count)
            try reader.check(words.isBoundedBatch)
            return .binaryOps(words: words, strings: strings, canvas: try reader.optional { try $0.bytes(maximum: Limits.batch - words.count - strings.count) })
        case .query: return .query(id: try reader.number(), try reader.json())
        case .log: return .log(level: try reader.string(maximum: Limits.name), try reader.string(maximum: Limits.log))
        case .diagnostic: return .diagnostic(kind: try reader.string(maximum: Limits.name), try reader.string(maximum: Limits.log))
        case .bridge:
            let method = try reader.name(Bridge.self), arguments = try reader.array(maximum: 2) { try $0.string(maximum: Limits.argument) }
            try reader.check(method.accepts(arguments))
            return .bridge(method, arguments)
        case .copyText:
            let text = try reader.string(maximum: 3 * Limits.argument)
            try reader.check((1 ... Limits.argument).contains(text.utf16.count))
            return .copyText(text)
        case .request: return .request(id: try reader.number(), data: try reader.requestData(), wallet: try reader.bool())
        case .wallet:
            return .wallet(id: try reader.number(), try reader.name(), validUntil: try reader.optional { try $0.number() },
                           fields: try reader.strings(maximum: 5, value: Limits.walletField),
                           messages: try reader.array(maximum: 255) { try $0.strings(maximum: 4, value: Limits.walletField) },
                           data: try reader.requestData())
        case .storage: return .storage(local: try reader.optional { try $0.area() }, session: try reader.optional { try $0.area() })
        case .stats:
            let values = try reader.array(maximum: 10) { try $0.double() }
            try reader.check(values.count == 10)
            return .stats(values)
        case .morphed: return .morphed(call: try reader.number(), try reader.bool())
        case .evaluated: return .evaluated(call: try reader.number(), try reader.text(maximum: Limits.message))
        case .died: return .died(try reader.string(maximum: Limits.log))
        }
    }

    package var admitted: Self {
        typealias Limits = WidgetEngineLimits
        switch self {
        case let .log(level, text): return .log(level: level.cut(toBytes: Limits.name), text.cut(toBytes: Limits.log))
        case let .diagnostic(kind, detail): return .diagnostic(kind: kind.cut(toBytes: Limits.name), detail.cut(toBytes: Limits.log))
        case let .died(reason): return .died(reason.cut(toBytes: Limits.log))
        case .ops, .binaryOps: return Self(record) ?? .died("the widget callback payload was too large")
        case let .evaluated(call, _): return Self(record) ?? .evaluated(call: call, nil)
        default: return Self(record) ?? .diagnostic(kind: "protocol-violation", "a callback outside its limits")
        }
    }
}

private extension Data {
    var isBoundedBatch: Bool {
        guard count % 4 == 0, count >= 8, LoomWireBytes.word(self, at: 0, as: UInt32.self) == 0x5457_4f31 else { return false }
        let operations = LoomWireBytes.word(self, at: 4, as: UInt32.self)
        return operations <= WidgetValidatorXPCInterface.maxOpsPerBatch && operations <= (count - 8) / 8
    }
}

private extension IsolatedReader {
    mutating func requestData() throws -> String {
        let data = try string(maximum: WidgetEngineLimits.name)
        try check(!data.isEmpty)
        return data
    }

    mutating func area() throws -> [String: String] {
        let area = try strings(value: WidgetEngineLimits.field)
        try check(area.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count } <= WidgetEngineLimits.field)
        return area
    }
}
