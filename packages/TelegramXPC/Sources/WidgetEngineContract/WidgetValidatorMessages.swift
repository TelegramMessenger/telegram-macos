import Foundation
import PlatformServices

public enum WidgetValidatorXPCInterface {
    public static let callTimeout: TimeInterval = 10
    public static let maxRequestBytes = 32 << 20
    public static let maxReplyBytes = 32 << 20
    public static let maxOpsPerBatch = 200_000
    public static let maxListEntries = 4096
    public static let maxNodes = 1_000_000
    public static let maxDiagnostics = 64
    public static let maxDiagnosticBytes = 4096
    package static let replyGrowth = 4
    package static let replySlack = (2 << 20) + (64 << 10)

    public static func encode(_ value: WidgetValidatorRequest) -> Data {
        IsolatedWriter.payload([value])
    }

    public static func decode(_: WidgetValidatorRequest.Type, from data: Data, max: Int) -> WidgetValidatorRequest? {
        data.count <= max ? WidgetRow.read(.request, data) { WidgetValidatorRequest(&$0) } : nil
    }

    public static func encode(_ reply: WidgetValidatorReply) -> Data {
        WidgetValidatorReplyWire.encode(reply)
    }

    public static func decode(_: WidgetValidatorReply.Type, from data: Data, max: Int) -> WidgetValidatorReply? {
        data.count <= max ? WidgetRow.read(.validatorReply, data) { WidgetValidatorReply(&$0) } : nil
    }

    package static func replyFits(_ reply: WidgetValidatorReply?, requestBytes: Int) -> Bool {
        guard let text = reply?.text else {
            return true
        }
        return text.utf8.count <= requestBytes * replyGrowth + replySlack
    }

    package static func clampedNodes(_ nodes: Int) -> Int {
        return min(max(0, nodes), maxNodes)
    }

    package static func clampedCpuMs(_ cpuMs: Double, elapsedMs: Double) -> Double? {
        guard cpuMs.isFinite, cpuMs > 0, elapsedMs.isFinite, elapsedMs > 0 else {
            return nil
        }
        return min(cpuMs, elapsedMs, 60_000)
    }
}

public struct WidgetValidatorRequest: Equatable {
    public enum Call: String {
        case reset
        case setTheme
        case ops
        case binary
        case query
        case queryForRenderer
        case rewriteMediaQuery
        case listen
        case preventDefault
        case anim
        case markLoaded
        case warm
        case policy
        case nativeScrolling
        case nativeModel
        case collectGarbage
        case icons

        package var needsAnswer: Bool {
            switch self {
            case .reset, .setTheme, .ops, .binary, .query, .queryForRenderer, .rewriteMediaQuery, .listen, .preventDefault, .anim: return true
            case .markLoaded, .warm, .policy, .nativeScrolling, .nativeModel, .collectGarbage, .icons: return false
            }
        }
    }

    public var call: Call
    public var text: String?
    public var texts: [String]?
    public var flag: Bool?
    public var words: Data?
    public var strings: Data?
    public var canvas: Data?

    public init(call: Call, text: String? = nil, texts: [String]? = nil, flag: Bool? = nil, words: Data? = nil, strings: Data? = nil, canvas: Data? = nil) {
        self.call = call
        self.text = text
        self.texts = texts
        self.flag = flag
        self.words = words
        self.strings = strings
        self.canvas = canvas
    }
}

extension WidgetValidatorRequest: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        writer.put([call.rawValue, text, texts, flag, words, strings, canvas])
    }

    init?(_ row: inout WidgetRow) {
        guard let call = Call(rawValue: row.text()) else { return nil }
        self.init(call: call, text: row.optional { $0.text() }, texts: row.optional { $0.list { $0.text() } }, flag: row.optional { $0.flag() },
                  words: row.optional { $0.slice() }, strings: row.optional { $0.slice() }, canvas: row.optional { $0.slice() })
    }
}

public struct WidgetValidatorReply: Codable, Equatable {
    public var text: String?
    public var canvasIds: [Int]?
    public var canvasKeys: [Int]?
    public var nodes: Int
    public var stopped: String?
    public var cpuMs: Double
    public var diagnostics: [[String]]

    public init(text: String? = nil, canvasIds: [Int]? = nil, canvasKeys: [Int]? = nil, nodes: Int = 0, stopped: String? = nil, cpuMs: Double = 0, diagnostics: [[String]] = []) {
        self.text = text
        self.canvasIds = canvasIds
        self.canvasKeys = canvasKeys
        self.nodes = nodes
        self.stopped = stopped
        self.cpuMs = cpuMs
        self.diagnostics = diagnostics
    }
    fileprivate init(_ row: inout WidgetRow) {
        (nodes, cpuMs) = (row.number(), row.double())
        (text, stopped) = (row.optional { $0.text() }, row.optional { $0.text() })
        (canvasIds, canvasKeys) = (row.optional { $0.list { $0.number() } }, row.optional { $0.list { $0.number() } })
        diagnostics = row.list { $0.list { $0.text() } }
    }
}
