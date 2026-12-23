import Foundation
import PlatformServices

package enum WidgetEngineWire {
    package static let maximumPayloadBytes = 32 << 20
    package static let input: UInt16 = 1, ping: UInt16 = 2
    private static let onlyPeer = 1

    fileprivate static func body(capacity: Int = 0, _ write: (inout IsolatedWriter) -> Void) -> Data {
        var writer = IsolatedWriter(capacity: capacity)
        write(&writer)
        return writer.data
    }

    package static func encode(_ message: WidgetEngineMessage<WidgetEngineConfiguration>) -> Data { encode(.message(message)) }
    package static func encode(_ call: WidgetEngineCall) -> Data { encode(.call(id: onlyPeer, call)) }
    package static func encodeOpen(features: String, backend: String) -> Data { encode(.open(.engine(features: features, backend: backend), client: onlyPeer)) }
    package static func input(_ data: Data) -> WidgetEngineInput? { IsolatedReader.read(data) { try WidgetEngineInput(&$0) } }
    private static func encode(_ input: WidgetEngineInput) -> Data { IsolatedWriter.payload([input]) }

    package static func encode(flag: Bool) -> Data { body { $0.put(flag) } }
    package static func flag(_ data: Data) -> Bool? { IsolatedReader.read(data) { try $0.bool() } }
    package static func encode(text: String?) -> Data { body(capacity: 5 + (text?.utf8.count ?? 0)) { $0.put(text) { $0.put($1) } } }
    package static func text(_ data: Data) -> String?? { IsolatedReader.read(data) { try $0.optional { try $0.text() } } }

    package static func encode(answer json: String, binary: Data?) -> Data {
        body(capacity: 9 + json.utf8.count + (binary?.count ?? 0)) {
            $0.put(json)
            $0.put(binary) { $0.put($1) }
        }
    }

    package static func answer(_ data: Data) -> (json: String, binary: Data?)? {
        IsolatedReader.read(data) { (try $0.text(), try $0.optional { try $0.payload() }) }
    }
}

private extension IsolatedReader {
    mutating func text() throws -> String { try string(maximum: WidgetEngineWire.maximumPayloadBytes) }
    mutating func payload() throws -> Data { try bytes(maximum: WidgetEngineWire.maximumPayloadBytes) }
    mutating func identifier() throws -> Int { Int(try integer(Int64.self)) }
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
            (kind.rawValue, WidgetEngineWire.body(capacity: capacity, write))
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
        guard let kind = Kind(rawValue: kind), let event = IsolatedReader.read(body, { try Self.read(kind, &$0) }) else { return nil }
        self = event
    }

    private static func read(_ kind: Kind, _ reader: inout IsolatedReader) throws -> WidgetEngineEvent {
        switch kind {
        case .taskStarted: return .taskStarted
        case .taskCompleted: return .taskCompleted
        case .ops: return .ops(try reader.text(), canvas: try reader.optional { try $0.payload() })
        case .binaryOps: return .binaryOps(words: try reader.payload(), strings: try reader.payload(), canvas: try reader.optional { try $0.payload() })
        case .listen: return .listen(try reader.text())
        case .preventDefault: return .preventDefault(try reader.text())
        case .anim: return .anim(try reader.text())
        case .requestsFrame: return .requestsFrame
        case .log: return .log(try reader.text(), text: try reader.text())
        case .diag: return .diag(try reader.text(), detail: try reader.text())
        case .bridge: return .bridge(try reader.text(), args: try reader.payload())
        case .copyText: return .copyText(try reader.text())
        case .request: return .request(try reader.identifier(), data: try reader.text(), wallet: try reader.bool())
        case .wallet: return .wallet(try reader.identifier(), payload: try reader.payload())
        case .storage: return .storage(try reader.payload())
        case .resizeAnchor: return .resizeAnchor(try reader.text())
        case .watchesPublicData: return .watchesPublicData(try reader.bool())
        case .loaded: return .loaded
        case .stats: return .stats(try reader.payload())
        case .died: return .died(try reader.text())
        }
    }
}

package enum WidgetValidatorCall: UInt16 {
    case open = 1, send, call

    package static func encodeOpen(theme: String, shared: Bool, icons: Bool) -> Data {
        WidgetEngineWire.body { $0.put(theme); $0.put(shared); $0.put(icons) }
    }

    package static func decodeOpen(_ body: Data) -> (theme: String, shared: Bool, icons: Bool)? {
        IsolatedReader.read(body) { (try $0.string(maximum: 4096), try $0.bool(), try $0.bool()) }
    }
}
