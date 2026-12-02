import Foundation

public enum LoomDeveloperKind: String, CaseIterable {
    case addon
    case screen
    case demo

    static let screenPrefix = "screen:"
    static let demoPrefix = "demo:"

    public static func of(_ key: String) -> LoomDeveloperKind {
        if key.hasPrefix(screenPrefix) { return .screen }
        if key.hasPrefix(demoPrefix) { return .demo }
        return .addon
    }

    public func key(_ id: String) -> String {
        switch self {
        case .addon: return id
        case .screen: return Self.screenPrefix + id
        case .demo: return Self.demoPrefix + id
        }
    }

    public static func id(_ key: String) -> String {
        switch of(key) {
        case .addon: return key
        case .screen: return String(key.dropFirst(screenPrefix.count))
        case .demo: return String(key.dropFirst(demoPrefix.count))
        }
    }
}

public protocol LoomDeveloperKindRunner: AnyObject {
    var kind: LoomDeveloperKind { get }
    var phase: LoomDeveloperRunner.Phase { get }
    var runningKey: String? { get }
    var log: [LoomDeveloperLogLine] { get }
    var diagnostics: [LoomDeveloperDiagnostic] { get }
    var onChange: (() -> Void)? { get set }
    func check(_ key: String)
    func run(_ key: String)
    func stop()
    func clearLog()
    func assistantContext(_ key: String, file: String, dirty: Bool) -> String?
}

extension LoomDeveloperKindRunner {
    public func phase(of key: String) -> LoomDeveloperRunner.Phase {
        runningKey == key ? phase : .stopped
    }
}

struct LoomDeveloperLog {
    private(set) var lines: [LoomDeveloperLogLine] = []
    private static let limit = 200

    mutating func append(_ text: String, error: Bool = false) {
        lines.append(LoomDeveloperLogLine(time: Date(), text: text, isError: error))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
    }

    mutating func clear() {
        lines = []
    }
}
