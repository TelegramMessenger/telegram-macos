import Foundation

public final class TelegramSelfTest {
    public struct Step {
        public let action: String
        public let ok: Bool
        public let detail: String
        public let seconds: Double
    }

    public static let marker = "[agent-harness selftest]"
    public static let folderTitle = "Selftest"
    public static let groupBot = "grouphelpbot"

    public struct Failure: Error {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    public typealias Caller = (String, [String: Any]) -> Result<Any, Failure>

    private let call: Caller
    private let report: (Step) -> Void
    public private(set) var steps: [Step] = []
    private var createdMessages: [Int] = []

    public init(call: @escaping Caller, report: @escaping (Step) -> Void = { _ in }) {
        self.call = call
        self.report = report
    }

    public var failures: [Step] {
        return steps.filter { !$0.ok }
    }

    @discardableResult
    func run(_ action: String, _ params: [String: Any] = [:], check: (Any) -> String? = { _ in nil }) -> Any? {
        let started = Date()
        let result = call(action, params)
        let step: Step
        switch result {
        case let .success(value):
            let problem = check(value)
            step = Step(action: action, ok: problem == nil, detail: problem ?? TelegramSelfTest.summary(value), seconds: Date().timeIntervalSince(started))
        case let .failure(failure):
            step = Step(action: action, ok: false, detail: failure.message, seconds: Date().timeIntervalSince(started))
        }
        steps.append(step)
        report(step)
        if case let .success(value) = result, step.ok {
            return value
        }
        return nil
    }

    static func summary(_ value: Any) -> String {
        if let object = value as? [String: Any] {
            let parts = object.keys.sorted().prefix(6).map { key -> String in
                switch object[key] {
                case let list as [Any]:
                    return "\(key): \(list.count)"
                case let text as String:
                    return "\(key): \(text.prefix(30))"
                case let number as NSNumber:
                    return "\(key): \(number)"
                default:
                    return key
                }
            }
            return parts.joined(separator: ", ")
        }
        if let list = value as? [Any] {
            return "\(list.count) items"
        }
        return String(describing: value).prefix(60).description
    }

    static func list(_ value: Any, _ key: String) -> [[String: Any]] {
        return (value as? [String: Any])?[key] as? [[String: Any]] ?? []
    }

    static func needs(_ key: String) -> (Any) -> String? {
        return { value in
            (value as? [String: Any])?[key] == nil ? "missing \(key)" : nil
        }
    }

    var pollInterval: TimeInterval = 1

    func savedMessage(containing text: String) -> Int? {
        for _ in 0 ..< 15 {
            guard case let .success(value) = call("read_messages", ["chat": "me", "limit": 10]) else {
                return nil
            }
            if let message = TelegramSelfTest.list(value, "messages").last(where: { ($0["text"] as? String)?.contains(text) == true }), message["sending"] as? Bool != true {
                return message["id"] as? Int
            }
            Thread.sleep(forTimeInterval: pollInterval)
        }
        steps.append(Step(action: "read_messages", ok: false, detail: "no sent message containing “\(text)”", seconds: 0))
        report(steps[steps.count - 1])
        return nil
    }

    public func runReads() {
        run("unread_count", check: TelegramSelfTest.needs("messages"))
        run("list_chats", ["limit": 5]) { ($0 as? [Any]) == nil ? "expected a list" : nil }
        run("list_chats", ["archived": true, "limit": 3])
        run("search_chats", ["query": "a"])
        run("unread_chats", ["limit": 2, "messages": 1], check: TelegramSelfTest.needs("chats"))
        run("list_folders", check: TelegramSelfTest.needs("folders"))
        run("chat_info", ["chat": "me"], check: TelegramSelfTest.needs("title"))
        run("read_messages", ["chat": "me", "limit": 3], check: TelegramSelfTest.needs("messages"))
        run("search_messages", ["query": "a", "limit": 3], check: TelegramSelfTest.needs("results"))
        run("search_messages", ["type": "photo", "limit": 3], check: TelegramSelfTest.needs("results"))
        run("search_public", ["query": "telegram", "limit": 3], check: TelegramSelfTest.needs("results"))
        run("resolve_link", ["link": "https://t.me/telegram"], check: TelegramSelfTest.needs("chat"))
        if let value = run("read_messages", ["chat": "@telegram", "limit": 1]), let id = TelegramSelfTest.list(value, "messages").last?["id"] as? Int {
            run("resolve_link", ["link": "https://t.me/telegram/\(id)"], check: TelegramSelfTest.needs("message"))
            run("message_context", ["chat": "@telegram", "message_id": id, "around": 2], check: TelegramSelfTest.needs("messages"))
        }
        run("list_contacts", ["limit": 5], check: TelegramSelfTest.needs("contacts"))
        run("list_blocked", ["limit": 5], check: TelegramSelfTest.needs("blocked"))
        run("news_feed", ["limit": 3], check: TelegramSelfTest.needs("posts"))
        run("search_news", ["query": "news", "limit": 3], check: TelegramSelfTest.needs("posts"))
        run("translate", ["text": "Привет, как дела?", "to": "en"], check: TelegramSelfTest.needs("text"))
        run("inline_query", ["bot": "@gif", "query": "cat"], check: TelegramSelfTest.needs("results"))
        run("list_stories", ["limit": 5], check: TelegramSelfTest.needs("stories"))
        run("my_profile", check: TelegramSelfTest.needs("first_name"))
        run("privacy_settings", check: TelegramSelfTest.needs("last_seen"))
        run("active_sessions", check: TelegramSelfTest.needs("sessions"))
    }

    public func runWrites() {
        let stamp = "\(TelegramSelfTest.marker) \(Int(Date().timeIntervalSince1970))"
        guard run("send_message", ["chat": "me", "text": "\(stamp) **hello**", "silent": true]) != nil, let id = savedMessage(containing: stamp) else {
            return
        }
        createdMessages.append(id)
        run("get_messages", ["chat": "me", "message_ids": [id]]) { value in
            TelegramSelfTest.list(value, "messages").first?["id"] as? Int == id ? nil : "message \(id) not returned"
        }
        run("edit_message", ["chat": "me", "message_id": id, "text": "\(stamp) edited"])
        run("react", ["chat": "me", "message_id": id, "emoji": "👍"])
        run("pin_message", ["chat": "me", "message_id": id, "silent": true])
        run("pin_message", ["chat": "me", "message_id": id, "unpin": true])
        run("translate", ["chat": "me", "message_ids": [id], "to": "de"], check: TelegramSelfTest.needs("messages"))
        run("mark_read", ["chat": "me"])
        run("mute_chat", ["chat": "me", "minutes": 5])
        run("mute_chat", ["chat": "me", "unmute": true])
        if case let .failure(failure) = call("pin_chat", ["chat": "me"]), failure.message.contains("at most") {
            steps.append(Step(action: "pin_chat", ok: true, detail: "skipped: \(failure.message)", seconds: 0))
            report(steps[steps.count - 1])
        } else {
            run("pin_chat", ["chat": "me", "unpin": true])
        }
        if run("forward_messages", ["from_chat": "me", "to_chat": "me", "message_ids": [id]]) != nil, let forwarded = savedMessage(containing: "\(stamp) edited"), forwarded != id {
            createdMessages.append(forwarded)
        }
        if run("send_poll", ["chat": "me", "question": "\(stamp) poll", "options": ["one", "two"]]) != nil, let poll = savedMessage(containing: "\(stamp) poll") {
            createdMessages.append(poll)
            run("vote_poll", ["chat": "me", "message_id": poll, "options": [0]])
        }
        if run("send_location", ["chat": "me", "latitude": 51.5, "longitude": -0.12, "title": "\(stamp) venue"]) != nil, let location = savedMessage(containing: "\(stamp) venue") {
            createdMessages.append(location)
        }
        if run("send_sticker", ["chat": "me", "emoji": "👍"]) != nil, let sticker = savedMessage(containing: "[sticker]") {
            createdMessages.append(sticker)
        }
        let content = Data("\(stamp)\nfile body\n".utf8)
        if run("send_file", ["chat": "me", "name": "selftest.txt", "data": content.base64EncodedString(), "caption": stamp]) != nil {
            if let file = savedMessage(containing: "selftest.txt") {
                createdMessages.append(file)
                run("download_media", ["chat": "me", "message_id": file]) { value in
                    guard let encoded = (value as? [String: Any])?["data"] as? String, let data = Data(base64Encoded: encoded) else {
                        return "no data"
                    }
                    return data == content ? nil : "downloaded \(data.count) bytes, expected \(content.count)"
                }
            }
        }
        if run("create_folder", ["title": TelegramSelfTest.folderTitle, "emoji": "🧪", "chats": ["me"]]) != nil {
            run("edit_folder", ["folder": TelegramSelfTest.folderTitle, "title": TelegramSelfTest.folderTitle + "2"])
            run("list_chats", ["folder": TelegramSelfTest.folderTitle + "2"]) { value in
                ((value as? [[String: Any]]) ?? []).contains { $0["type"] as? String == "saved" } ? nil : "Saved Messages missing from the folder"
            }
            run("mark_all_read", ["folder": TelegramSelfTest.folderTitle + "2"])
            removeFolder(TelegramSelfTest.folderTitle + "2")
        }
    }

    func created(_ value: Any?) -> String? {
        return ((value as? [String: Any])?["created"] as? [String: Any])?["id"] as? String
    }

    func confirmGone(_ id: String) {
        var gone = false
        for _ in 0 ..< 10 where !gone {
            if case let .success(value) = call("search_chats", ["query": "Selftest"]) {
                gone = !((value as? [[String: Any]]) ?? []).contains { $0["id"] as? String == id }
            }
            if !gone {
                Thread.sleep(forTimeInterval: pollInterval)
            }
        }
        steps.append(Step(action: "search_chats", ok: gone, detail: gone ? "\(id) is gone" : "\(id) is still in the chat list", seconds: 0))
        report(steps[steps.count - 1])
    }

    public func runAccountChanges() {
        run("stars_balance", check: TelegramSelfTest.needs("stars"))
        let stamp = "\(TelegramSelfTest.marker) \(Int(Date().timeIntervalSince1970))"
        if let group = created(run("create_group", ["title": "Selftest group", "forum": true, "about": stamp])) {
            run("chat_info", ["chat": group]) { value in
                let object = value as? [String: Any]
                return object?["is_owner"] as? Bool == true && object?["forum"] as? Bool == true ? nil : "expected an owned forum"
            }
            run("edit_chat", ["chat": group, "title": "Selftest group 2", "about": stamp + " edited"])
            run("invite_link", ["chat": group, "title": "selftest", "expire_hours": 1, "usage_limit": 1]) { value in
                ((value as? [String: Any])?["link"] as? String)?.contains("t.me/") == true ? nil : "no link"
            }
            if let topic = (run("create_topic", ["chat": group, "title": "Selftest topic"]) as? [String: Any])?["topic"] as? Int {
                run("list_topics", ["chat": group]) { value in
                    TelegramSelfTest.list(value, "topics").contains { $0["id"] as? Int == topic } ? nil : "topic \(topic) not listed"
                }
                run("send_message", ["chat": group, "topic": topic, "text": stamp + " in topic"])
                var found = false
                for _ in 0 ..< 10 where !found {
                    if case let .success(value) = call("read_messages", ["chat": group, "topic": topic, "limit": 5]) {
                        found = TelegramSelfTest.list(value, "messages").contains { ($0["text"] as? String)?.contains("in topic") == true && $0["sending"] as? Bool != true }
                    }
                    if !found {
                        Thread.sleep(forTimeInterval: pollInterval)
                    }
                }
                steps.append(Step(action: "read_messages", ok: found, detail: found ? "topic message delivered" : "topic message missing", seconds: 0))
                report(steps[steps.count - 1])
                run("edit_topic", ["chat": group, "topic": topic, "title": "Selftest topic 2"])
                run("edit_topic", ["chat": group, "topic": topic, "closed": true])
                run("edit_topic", ["chat": group, "topic": topic, "closed": false])
            }
            if run("add_members", ["chat": group, "users": ["@" + TelegramSelfTest.groupBot]]) != nil {
                run("chat_members", ["chat": group]) { value in
                    TelegramSelfTest.list(value, "members").contains { ($0["username"] as? String)?.lowercased() == "@" + TelegramSelfTest.groupBot } ? nil : "the bot is not a member"
                }
                run("remove_member", ["chat": group, "user": "@" + TelegramSelfTest.groupBot])
            }
            run("clear_history", ["chat": group])
            if run("delete_chat", ["chat": group, "for_everyone": true]) != nil {
                confirmGone(group)
            }
        }
        if let channel = created(run("create_channel", ["title": "Selftest channel", "about": stamp])) {
            run("send_message", ["chat": channel, "text": stamp, "silent": true])
            if run("delete_chat", ["chat": channel, "for_everyone": true]) != nil {
                confirmGone(channel)
            }
        }
        for candidate in ["@durov", "@telegram", "@tginfo", "@contest"] {
            guard case let .success(info) = call("chat_info", ["chat": candidate]), (info as? [String: Any])?["is_member"] as? Bool == false else {
                continue
            }
            if run("join_chat", ["chat": candidate]) != nil {
                var member = false
                for _ in 0 ..< 8 where !member {
                    if case let .success(value) = call("chat_info", ["chat": candidate]), (value as? [String: Any])?["is_member"] as? Bool == true {
                        member = true
                    } else {
                        Thread.sleep(forTimeInterval: pollInterval)
                    }
                }
                steps.append(Step(action: "chat_info", ok: member, detail: member ? "member after joining" : "not a member after joining", seconds: 0))
                report(steps[steps.count - 1])
                run("leave_chat", ["chat": candidate])
            }
            break
        }
        if let blocked = run("list_blocked", ["limit": 200]), !TelegramSelfTest.list(blocked, "blocked").contains(where: { ($0["username"] as? String)?.lowercased() == "@gif" }) {
            run("block_user", ["user": "@gif"])
            run("list_blocked", ["limit": 200]) { value in
                TelegramSelfTest.list(value, "blocked").contains { ($0["username"] as? String)?.lowercased() == "@gif" } ? nil : "@gif not in the blocked list"
            }
            run("block_user", ["user": "@gif", "unblock": true])
        }
        if let profile = run("my_profile") as? [String: Any] {
            run("update_profile", ["bio": profile["bio"] as? String ?? ""])
        }
    }

    func folderExists(_ title: String) -> Bool? {
        guard case let .success(value) = call("list_folders", [:]) else {
            return nil
        }
        return TelegramSelfTest.list(value, "folders").contains { $0["title"] as? String == title }
    }

    func removeFolder(_ title: String) {
        guard run("delete_folder", ["folder": title]) != nil else {
            return
        }
        var gone = false
        for attempt in 0 ..< 10 where !gone {
            Thread.sleep(forTimeInterval: pollInterval * 2)
            gone = folderExists(title) == false
            if !gone, attempt % 3 == 2 {
                _ = call("delete_folder", ["folder": title])
            }
        }
        steps.append(Step(action: "list_folders", ok: gone, detail: gone ? "\(title) is gone" : "\(title) came back after deleting", seconds: 0))
        report(steps[steps.count - 1])
    }

    public func runContact(_ user: String) {
        guard let info = run("chat_info", ["chat": user]) as? [String: Any] else {
            return
        }
        guard info["type"] as? String != "bot" else {
            steps.append(Step(action: "add_contact", ok: false, detail: "\(user) is a bot; Telegram can't save bots as contacts", seconds: 0))
            report(steps[steps.count - 1])
            return
        }
        guard info["is_contact"] as? Bool == false else {
            steps.append(Step(action: "add_contact", ok: false, detail: "\(user) is already a contact; pick someone who isn't", seconds: 0))
            report(steps[steps.count - 1])
            return
        }
        let title = info["title"] as? String ?? "Selftest"
        guard run("add_contact", ["user": user, "first_name": title]) != nil else {
            return
        }
        waitFor("chat_info", ["chat": user], "is a contact") { ($0 as? [String: Any])?["is_contact"] as? Bool == true }
        run("delete_contact", ["user": user])
        waitFor("chat_info", ["chat": user], "is no longer a contact") { ($0 as? [String: Any])?["is_contact"] as? Bool == false }
    }

    public func runCall(_ user: String) {
        run("call", ["user": user])
    }

    func waitFor(_ action: String, _ params: [String: Any], _ what: String, _ check: (Any) -> Bool) {
        var ok = false
        for _ in 0 ..< 10 where !ok {
            if case let .success(value) = call(action, params), check(value) {
                ok = true
            } else {
                Thread.sleep(forTimeInterval: pollInterval)
            }
        }
        steps.append(Step(action: action, ok: ok, detail: ok ? what : "never \(what)", seconds: 0))
        report(steps[steps.count - 1])
    }

    public func cleanUp() {
        guard !createdMessages.isEmpty else {
            return
        }
        run("delete_messages", ["chat": "me", "message_ids": createdMessages])
        createdMessages = []
    }
}
