import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LocalAgentTool: Equatable {
    public let name: String
    public let group: String
    public let title: String
    public let subtitle: String
    public let rule: LocalAgentRule
    public var parameters: [String] = []
    public var required: [String] = []

    public var signature: String {
        let names = parameters.map { required.contains($0) ? $0 + "*" : $0 }
        return name + "(" + names.joined(separator: ", ") + ")"
    }
}

public enum LocalAgentCatalog {
    private struct Loaded {
        let tools: [LocalAgentTool]
        let rules: [String: LocalAgentRule]
        let stamp: String
        let checkedAt: Double
    }

    private static let state = Atomic<Loaded?>(value: nil)
    static let recheckInterval: Double = 30

    public static let assistantLoomTools: Set<String> = ["loom_docs", "loom_strings", "loom_list_screens", "loom_read_screen", "loom_read_components", "loom_check", "loom_render", "loom_write_screen", "loom_edit_screen", "loom_revert_screen", "loom_version", "loom_pending_changes"]

    public static var tools: [LocalAgentTool] {
        return current().tools
    }

    public static var defaultRules: [String: LocalAgentRule] {
        return current().rules
    }

    private static func current() -> Loaded {
        return refresh(now: CFAbsoluteTimeGetCurrent(), url: { catalogURL() })
    }

    static func reset() {
        _ = state.swap(nil)
    }

    @discardableResult
    static func refresh(now: Double, url: () -> URL?) -> (tools: [LocalAgentTool], stamp: String) {
        let loaded: Loaded = refresh(now: now, url: url)
        return (loaded.tools, loaded.stamp)
    }

    private static func refresh(now: Double, url: () -> URL?) -> Loaded {
        if let loaded = state.with({ $0 }), now - loaded.checkedAt < recheckInterval {
            return loaded
        }
        let source = url()
        let stamp = catalogStamp(source)
        let fresh: () -> Loaded = {
            let tools = load(from: source)
            return Loaded(tools: tools, rules: Dictionary(tools.map { ($0.name, $0.rule) }, uniquingKeysWith: { first, _ in first }), stamp: stamp, checkedAt: now)
        }
        var result: Loaded?
        _ = state.modify { previous in
            if let previous, previous.stamp == stamp {
                result = Loaded(tools: previous.tools, rules: previous.rules, stamp: stamp, checkedAt: now)
            } else {
                result = fresh()
            }
            return result
        }
        return result ?? fresh()
    }

    static func catalogStamp(_ url: URL?) -> String {
        guard let url else {
            return "none"
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let info = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        let version = (NSDictionary(contentsOf: info)?["CFBundleVersion"] as? String) ?? ""
        return "\(url.path)|\(size)|\(modified)|\(version)"
    }

    static func catalogURL(dictator: URL? = DictatorInstaller.lookup()?.url) -> URL? {
        var candidates: [URL] = []
        if let dictator {
            candidates.append(dictator.appendingPathComponent("Contents/Resources/telegram-tools.json"))
        }
        #if DEBUG
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/telegram-tools.json"))
        #endif
        return candidates.first(where: { FileManager.default.isReadableFile(atPath: $0.path) })
    }

    static func load(from url: URL?) -> [LocalAgentTool] {
        guard let url,
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tools = object["tools"] as? [[String: Any]] else {
            return []
        }
        return tools.compactMap { tool in
            guard let name = tool["name"] as? String, let rule = (tool["rule"] as? String).flatMap(LocalAgentRule.init(rawValue:)) else {
                return nil
            }
            if !newsFeedApiIsAvailable, ["news_feed", "search_news", "news_feedback", "news_interests"].contains(name) {
                return nil
            }
            if name.hasPrefix("loom_"), LocalAgentHooks.shared?.loomTool == nil || !assistantLoomTools.contains(name) {
                return nil
            }
            if name.hasPrefix("addon_"), !AppActions.isRegistered(.localAgentAddonTool) {
                return nil
            }
            let parameters = (tool["parameters"] as? [String: Any]).map { Array($0.keys).sorted() } ?? []
            let required = tool["required"] as? [String] ?? []
            return LocalAgentTool(name: name, group: tool["group"] as? String ?? "", title: tool["title"] as? String ?? name, subtitle: tool["subtitle"] as? String ?? "", rule: rule, parameters: required + parameters.filter { !required.contains($0) }, required: required)
        }
    }
}
