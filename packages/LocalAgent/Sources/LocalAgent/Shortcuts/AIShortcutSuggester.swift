import Foundation
import Localization

public struct AIShortcutTemplate: Equatable {
    public let id: String
    public let title: String
    public let icon: String
    public let script: String
    public let keywords: [String]

    public var shortcut: AIShortcut {
        return AIShortcut(id: "template-" + id, title: title, icon: icon, script: script, created: 0)
    }

    public var needsChat: Bool {
        return AIShortcutScript.needsChat(script)
    }
}

public enum AIShortcutSuggester {
    public static let scopeThreshold = 2
    public static let globalThreshold = 4
    public static let repeatThreshold = 2
    public static let maxSuggestions = 3

    public static let templates: [AIShortcutTemplate] = [
        AIShortcutTemplate(id: "summary", title: strings().aiShortcutSuggesterSummary, icon: "📝", script: "run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 30} -> messages\nwrite: Summarize these recent messages from {{chat}}: the key points, decisions, and anything waiting for my answer. Keep it short. Messages: {{messages}}", keywords: ["summar", "summary", "tl;dr", "tldr", "recap", "резюм", "кратко", "сводк", "суммар", "саммари", "о чем", "о чём", "итог"]),
        AIShortcutTemplate(id: "missed", title: strings().aiShortcutSuggesterWhatDidIMiss, icon: "👀", script: "ask: What did I miss in {{chat}}? Only messages since I last read it, most important first.", keywords: ["what did i miss", "catch me up", "catch up", "unread", "что пропустил", "что нового", "непрочит", "что я пропустил"]),
        AIShortcutTemplate(id: "reply", title: strings().aiShortcutSuggesterDraftReply, icon: "✍️", script: "ask: Draft a reply to the latest message in {{chat}} in my usual style, and show it with show_review so I can send it with one tap.", keywords: ["draft", "reply to", "write a reply", "answer him", "answer her", "ответь", "напиши ответ", "черновик", "что ответить"]),
        AIShortcutTemplate(id: "translate", title: strings().aiShortcutSuggesterTranslate, icon: "🌐", script: "run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 10} -> messages\nwrite: Translate the text of these latest messages from {{chat}} into the language of my own (outgoing) messages, or English if there are none. One line per message as `Name: translation`; keep names as they are. Messages: {{messages}}", keywords: ["translat", "перевед", "перевод", "переведи"]),
        AIShortcutTemplate(id: "tasks", title: strings().aiShortcutSuggesterActionItems, icon: "✅", script: "run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 30} -> messages\nwrite: List the action items, deadlines and open questions in these messages from {{chat}}, with who owns each. Say so in one line if there are none. Messages: {{messages}}", keywords: ["action item", "todo", "to-do", "tasks", "deadline", "задач", "дедлайн", "что нужно сделать"]),
        AIShortcutTemplate(id: "links", title: strings().aiShortcutSuggesterLinksAndFiles, icon: "🔗", script: "run: search_messages {\"chat\": \"{{chat_id}}\", \"type\": \"link\", \"limit\": 30} -> links\nrequire: No links in this chat yet.\nwrite: Group these links from {{chat}} by topic, one line each with what it is: {{links}}", keywords: ["links", "link", "ссылк", "files shared", "файлы"]),
        AIShortcutTemplate(id: "factcheck", title: strings().aiShortcutSuggesterFactCheck, icon: "🔎", script: "run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 10} -> messages\nask: Fact-check the claims in these latest messages from {{chat}}. Be quick: in your first turn call web_search once per checkable claim, all together (they run in parallel); only if snippets are not enough, web_extract the 2-4 best sources together in one more turn; then answer. No skills, no more rounds. Give one line per claim: ✅ true, ❌ false, ⚠️ misleading or ❓ unverified, a short reason and a source link. Skip opinions and small talk; say so in one line if nothing is checkable. Messages: {{messages}}", keywords: ["fact-check", "fact check", "factcheck", "is it true", "is this true", "фактчек", "факт-чек", "проверь факт", "правда ли", "это правда", "фейк"]),
    ]

    public static func template(_ id: String) -> AIShortcutTemplate? {
        return templates.first { $0.id == id }
    }

    public static func intents(in text: String) -> [String] {
        let lowered = text.lowercased()
        return templates.filter { template in template.keywords.contains { lowered.contains($0) } }.map(\.id)
    }

    public static func normalize(_ text: String) -> String? {
        let lowered = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
        let words = lowered.split(whereSeparator: \.isWhitespace)
        let joined = words.joined(separator: " ")
        guard words.count >= 2, joined.count >= 6, joined.count <= 200 else {
            return nil
        }
        return joined
    }

    public static func repeatId(_ normalized: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in normalized.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return "repeat-" + String(hash, radix: 36)
    }

    static let replayableActions: Set<String> = ["unread_count", "unread_chats", "list_chats", "search_chats", "muted_chats", "list_folders", "saved_tags", "chat_info", "read_messages", "get_messages", "search_messages", "list_topics", "quick_replies", "sticker_sets", "boost_status", "chat_stats", "recent_calls", "chat_members", "list_contacts", "list_blocked", "news_feed", "search_news", "search_posts", "list_stories", "my_profile", "stars_balance", "stars_history", "active_sessions", "my_boosts", "list_shortcuts"]
    static let replayableWithoutParameters: Set<String> = ["quick_reaction", "notification_settings", "privacy_settings", "app_appearance", "app_language"]

    public static func replayStep(action: String, params: [String: Any]) -> AIShortcutStore.Step? {
        let name = LocalAgentActionDispatcher.actionName(action)
        let params = params.filter { $0.key != "offset" }
        guard replayableActions.contains(name) || replayableWithoutParameters.contains(name) && params.isEmpty else {
            return nil
        }
        guard let data = try? JSONSerialization.data(withJSONObject: params, options: LocalAgentCompatibility.jsonWritingOptions) else {
            return nil
        }
        let json = String(decoding: data, as: UTF8.self)
        guard !json.contains("{{"), !json.contains("\n"), json.count <= 300 else {
            return nil
        }
        return AIShortcutStore.Step(action: name, params: json)
    }

    public static func replayScript(prompt: String, steps: [AIShortcutStore.Step]) -> String? {
        guard !steps.isEmpty, steps.count <= AIShortcutStore.maxObservedSteps else {
            return nil
        }
        let request = prompt.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "{{", with: "{ {")
        var lines = steps.enumerated().map { index, step in "run: \(step.action) \(step.params) -> data\(index + 1)" }
        let data = steps.indices.map { "{{data\($0 + 1)}}" }.joined(separator: " ")
        lines.append(L10n.aiShortcutSuggesterBriefReply(request, data))
        let script = lines.joined(separator: "\n")
        return AIShortcutScript.check(script, tools: LocalAgentCatalog.tools) == nil ? script : nil
    }

    public static func repeatTitle(_ prompt: String) -> String {
        let words = prompt.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        guard let first = trimmed.first else {
            return strings().aiShortcutSuggesterAgain
        }
        let title = first.uppercased() + trimmed.dropFirst()
        return title.count > 28 ? String(title.prefix(27)) + "…" : title
    }
}
