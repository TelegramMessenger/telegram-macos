import Foundation
import PlatformServices

package enum WidgetEngineWire {
    package static let input: UInt16 = 1, ping: UInt16 = 2

    package static func encode(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) -> Data { encode(.message(message)) }
    package static func encode(_ call: WidgetEngineCall) -> Data { encode(.call(call)) }
    package static func encodeOpen(features: String, backend: String) -> Data { encode(.open(features: features, backend: backend)) }
    package static func input(_ data: Data) -> WidgetEngineInput? { WidgetRow.read(.input, data) { WidgetEngineInput(&$0) } }
    package static func admits(_ data: Data) -> Bool { WidgetRow.read(.input, data) { _ in true } == true }
    private static func encode(_ input: WidgetEngineInput) -> Data { IsolatedWriter.payload([input]) }

    package static func encode(flag: Bool) -> Data { IsolatedWriter.write { $0.put(flag) } }
    package static func flag(_ data: Data) -> Bool? { WidgetRow.read(.reply, data, prefix: [0]) { $0.flag() } }
    package static func encode(text: String?) -> Data { IsolatedWriter.write(capacity: 5 + (text?.utf8.count ?? 0)) { $0.put(text) { $0.put($1) } } }
    package static func text(_ data: Data) -> String?? { WidgetRow.read(.reply, data, prefix: [1]) { .some($0.optional { $0.text() }) } }

    package static func encode(answer json: String, binary: Data?) -> Data {
        IsolatedWriter.write(capacity: 9 + json.utf8.count + (binary?.count ?? 0)) {
            $0.put(json)
            $0.put(binary) { $0.put($1) }
        }
    }

    package static func answer(_ data: Data) -> (json: String, binary: Data?)? {
        WidgetRow.read(.reply, data, prefix: [2]) { ($0.text(), $0.optional { $0.data() }) }
    }
}

package enum WidgetEngineEvent: Equatable {
    package static let query: UInt16 = 100

    fileprivate enum Kind: UInt16 {
        case taskStarted = 1, taskCompleted, ops, binaryOps, listen, preventDefault, anim, requestsFrame, log, diag
        case bridge, copyText, request, wallet, storage, resizeAnchor, watchesPublicData, loaded, stats, died
    }

    case taskStarted
    case taskCompleted
    case ops(String, canvas: Data?)
    case binaryOps(words: Data, strings: Data, canvas: Data?)
    case listen(String)
    case preventDefault(String)
    case anim(String)
    case requestsFrame
    case log(String, text: String)
    case diag(String, detail: String)
    case bridge(String, args: Data)
    case copyText(String)
    case request(Int, data: String, wallet: Bool)
    case wallet(Int, payload: Data)
    case storage(Data)
    case resizeAnchor(String)
    case watchesPublicData(Bool)
    case loaded
    case stats(Data)
    case died(String)

    package var encoded: (kind: UInt16, body: Data) {
        func wire(_ kind: Kind, capacity: Int = 0, _ write: (inout IsolatedWriter) -> Void = { _ in }) -> (kind: UInt16, body: Data) {
            (kind.rawValue, IsolatedWriter.write(capacity: capacity, write))
        }
        switch self {
        case .taskStarted: return wire(.taskStarted)
        case .taskCompleted: return wire(.taskCompleted)
        case let .ops(json, canvas):
            return wire(.ops, capacity: 9 + json.utf8.count + (canvas?.count ?? 0)) { $0.put(json); $0.put(canvas) { $0.put($1) } }
        case let .binaryOps(words, strings, canvas):
            return wire(.binaryOps, capacity: 13 + words.count + strings.count + (canvas?.count ?? 0)) { $0.put(words); $0.put(strings); $0.put(canvas) { $0.put($1) } }
        case let .listen(json): return wire(.listen) { $0.put(json) }
        case let .preventDefault(json): return wire(.preventDefault) { $0.put(json) }
        case let .anim(json): return wire(.anim) { $0.put(json) }
        case .requestsFrame: return wire(.requestsFrame)
        case let .log(level, text): return wire(.log) { $0.put(level); $0.put(text) }
        case let .diag(kind, detail): return wire(.diag) { $0.put(kind); $0.put(detail) }
        case let .bridge(method, args): return wire(.bridge) { $0.put(method); $0.put(args) }
        case let .copyText(text): return wire(.copyText) { $0.put(text) }
        case let .request(id, data, wallet): return wire(.request) { $0.put(Int64(id)); $0.put(data); $0.put(wallet) }
        case let .wallet(id, payload): return wire(.wallet) { $0.put(Int64(id)); $0.put(payload) }
        case let .storage(payload): return wire(.storage) { $0.put(payload) }
        case let .resizeAnchor(edge): return wire(.resizeAnchor) { $0.put(edge) }
        case let .watchesPublicData(on): return wire(.watchesPublicData) { $0.put(on) }
        case .loaded: return wire(.loaded)
        case let .stats(values): return wire(.stats) { $0.put(values) }
        case let .died(reason): return wire(.died) { $0.put(reason) }
        }
    }

    package init?(kind: UInt16, body: Data) {
        let prefix = [UInt8(kind >> 8), UInt8(truncatingIfNeeded: kind)]
        guard let event = WidgetRow.read(.event, body, prefix: prefix, { WidgetEngineEvent(&$0) }) else { return nil }
        self = event
    }

    private init?(_ row: inout WidgetRow) {
        guard let kind = UInt16(exactly: row.word()).flatMap(Kind.init(rawValue:)) else { return nil }
        switch kind {
        case .taskStarted: self = .taskStarted
        case .taskCompleted: self = .taskCompleted
        case .ops: self = .ops(row.text(), canvas: row.optional { $0.data() })
        case .binaryOps: self = .binaryOps(words: row.data(), strings: row.data(), canvas: row.optional { $0.data() })
        case .listen: self = .listen(row.text())
        case .preventDefault: self = .preventDefault(row.text())
        case .anim: self = .anim(row.text())
        case .requestsFrame: self = .requestsFrame
        case .log: self = .log(row.text(), text: row.text())
        case .diag: self = .diag(row.text(), detail: row.text())
        case .bridge: self = .bridge(row.text(), args: row.data())
        case .copyText: self = .copyText(row.text())
        case .request: self = .request(row.number(), data: row.text(), wallet: row.flag())
        case .wallet: self = .wallet(row.number(), payload: row.data())
        case .storage: self = .storage(row.data())
        case .resizeAnchor: self = .resizeAnchor(row.text())
        case .watchesPublicData: self = .watchesPublicData(row.flag())
        case .loaded: self = .loaded
        case .stats: self = .stats(row.data())
        case .died: self = .died(row.text())
        }
    }
}

package enum WidgetValidatorCall: UInt16 {
    case open = 1, send, call

    package static func encodeOpen(theme: String, shared: Bool, icons: Bool) -> Data {
        IsolatedWriter.write { $0.put(theme); $0.put(shared); $0.put(icons) }
    }

    package static func decodeOpen(_ body: Data) -> (theme: String, shared: Bool, icons: Bool)? {
        WidgetRow.read(.validatorOpen, body) { ($0.text(), $0.flag(), $0.flag()) }
    }
}
