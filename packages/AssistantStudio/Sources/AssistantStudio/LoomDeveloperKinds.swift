import Foundation

public enum LoomDeveloperKind: String, CaseIterable {
    case addon, screen, demo, skin, file

    public static func of(_ key: String) -> LoomDeveloperKind {
        allCases.first { $0 != .addon && key.hasPrefix($0.rawValue + ":") } ?? .addon
    }

    public func key(_ id: String) -> String { self == .addon ? id : rawValue + ":" + id }

    public static func id(_ key: String) -> String {
        let kind = of(key)
        return kind == .addon ? key : String(key.dropFirst(kind.rawValue.count + 1))
    }
}

public protocol LoomDeveloperKindRunner: AnyObject {
    var phase: LoomDeveloperRunner.Phase { get }
    var runningKey: String? { get }
    var log: [LoomDeveloperLogLine] { get }
    var diagnostics: [LoomDeveloperDiagnostic] { get }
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

    mutating func append(_ text: String, error: Bool = false, project: String? = nil) {
        lines.append(LoomDeveloperLogLine(time: Date(), text: text, isError: error, projectKey: project))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
    }

    mutating func clear() {
        lines = []
    }
}
