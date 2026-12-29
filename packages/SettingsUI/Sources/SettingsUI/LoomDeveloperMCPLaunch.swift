import Foundation
import LoomDeveloperClient
import PlatformServices

public enum LoomDeveloperMCPLaunch {
    public static let argument = "--loom-mcp"
    static let serverName = "telegram"
    public private(set) static var claudeAdded = false

    public static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count >= 2, arguments[1] == argument else { return }
        DeveloperMCP.serve(name: nil)
        exit(0)
    }

    static var executable: String { Bundle.main.executablePath ?? "/Applications/Telegram.app/Contents/MacOS/Telegram" }

    static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func command(for client: String) -> String? {
        let path = quoted(executable)
        switch client {
        case "claudeCode": return "claude mcp add \(serverName) -- \(path) \(argument)"
        case "codex": return "codex mcp add \(serverName) -- \(path) \(argument)"
        case "json":
            let entry: [String: Any] = ["mcpServers": [serverName: ["command": executable, "args": [argument]]]]
            guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .sortedKeys]) else { return nil }
            return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        default: return nil
        }
    }

    public static func copy(_ client: String) -> Bool {
        guard let text = command(for: client) else { return false }
        return Platform.current.pasteboard.copy(text)
    }

    static var claudeDesktopConfig: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Claude", isDirectory: true)
            .appendingPathComponent("claude_desktop_config.json")
    }

    static var claudeDesktopInstalled: Bool {
        guard let folder = claudeDesktopConfig?.deletingLastPathComponent() else { return false }
        if FileManager.default.fileExists(atPath: folder.path) { return true }
        return Platform.current.workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
    }

    public enum ClaudeDesktopResult {
        case added, alreadyAdded, notInstalled, unreadable, failed

        var feedback: (code: String, toast: String) {
            switch self {
            case .added: return ("added", "setupAdded")
            case .alreadyAdded: return ("already", "setupAlreadyAdded")
            case .notInstalled: return ("missing", "setupMissing")
            case .unreadable, .failed: return ("failed", "setupFailed")
            }
        }
    }

    public static func addToClaudeDesktop() -> ClaudeDesktopResult {
        let config = claudeDesktopInstalled ? claudeDesktopConfig : nil
        let result = config.map(addToClaudeDesktop(config:)) ?? .notInstalled
        claudeAdded = result == .added || result == .alreadyAdded
        return result
    }

    static func addToClaudeDesktop(config url: URL) -> ClaudeDesktopResult {
        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url), data.count <= 4 << 20 else { return .unreadable }
            if !data.isEmpty {
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unreadable }
                root = object
            }
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        if root["mcpServers"] != nil && root["mcpServers"] as? [String: Any] == nil { return .unreadable }
        let entry: [String: Any] = ["command": executable, "args": [argument]]
        let names = [serverName, "\(serverName)-loom"]
        let ours = names.first { (servers[$0] as? [String: Any])?["args"] as? [String] == [argument] }
        guard let name = ours ?? names.first(where: { servers[$0] == nil }) else { return .failed }
        if let existing = servers[name] as? [String: Any], existing["command"] as? String == executable {
            return .alreadyAdded
        }
        servers[name] = entry
        root["mcpServers"] = servers
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return .failed }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return .added
        } catch {
            return .failed
        }
    }
}
