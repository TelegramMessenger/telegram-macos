import Foundation

public enum TelegramIntent: Equatable {
    case lastMessages(chat: String, count: Int)
    case unread
    case unreadCount
    case search(query: String, chat: String?)
    case listChats
    case unreadIn(chat: String)
    case day(chat: String, date: String)
    case sentBy(sender: String, chat: String, count: Int)
    case media(chat: String, type: String, count: Int)

    public var json: [String: Any] {
        switch self {
        case let .lastMessages(chat, count):
            return ["action": "messages", "chat": chat, "count": count]
        case .unread:
            return ["action": "unread"]
        case .unreadCount:
            return ["action": "unread_count"]
        case let .search(query, chat):
            return ["action": "search", "query": query, "chat": chat ?? NSNull()]
        case .listChats:
            return ["action": "list_chats"]
        case let .unreadIn(chat):
            return ["action": "messages", "chat": chat, "unread": true]
        case let .day(chat, date):
            return ["action": "messages", "chat": chat, "day": date]
        case let .sentBy(sender, chat, count):
            return ["action": "messages", "chat": chat, "from": sender, "count": count]
        case let .media(chat, type, count):
            return ["action": "messages", "chat": chat, "type": type, "count": count]
        }
    }

    public var isBare: Bool {
        switch self {
        case .unread, .unreadCount, .listChats:
            return true
        case .lastMessages, .search, .unreadIn, .day, .sentBy, .media:
            return false
        }
    }
}

public struct TelegramFastReply: Equatable {
    public var text: String
    public var note: String
    public var actions: Int
}

public enum TelegramFastPathOutcome: Equatable {
    case answered(TelegramFastReply)
    case declined(String)
}

public enum TelegramFastPath {
    public static let defaultMessages = 20
    public static let maximumMessages = 200
    public static let maximumSearch = 50
    static let maximumPages = 20
    static let maximumText = 600
    static let maximumChatName = 64
    static let maximumQueryWords = 5

    public typealias Call = (_ action: String, _ params: [String: Any]) -> ActionOutcome

    public static func intent(_ raw: String) -> TelegramIntent? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200, !text.contains("\n"), !text.hasPrefix("/") else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "?!.…").union(.whitespaces))
        for pattern in lastMessagesPatterns {
            if let groups = match(pattern, trimmed), groups.count == 4 {
                let count = groups.prefix(2).compactMap { $0.flatMap { Int($0) } }.first
                guard let chat = chatName(groups[3]) else {
                    return nil
                }
                let singular = ["message", "msg", "сообщение"].contains(groups[2]?.lowercased() ?? "")
                let wanted = count ?? (singular ? 1 : defaultMessages)
                guard wanted >= 1, wanted <= maximumMessages else {
                    return nil
                }
                return .lastMessages(chat: chat, count: wanted)
            }
        }
        if unreadCountPatterns.contains(where: { match($0, trimmed) != nil }) {
            return .unreadCount
        }
        if unreadPatterns.contains(where: { match($0, trimmed) != nil }) {
            return .unread
        }
        if listChatsPatterns.contains(where: { match($0, trimmed) != nil }) {
            return .listChats
        }
        for (pattern, queryFirst) in scopedSearchPatterns {
            if let groups = match(pattern, trimmed), groups.count == 2, let first = groups[0], let second = groups[1] {
                guard let query = searchQuery(queryFirst ? first : second, quoted: queryFirst || isQuoted(second)), let chat = chatName(queryFirst ? second : first) else {
                    return nil
                }
                return .search(query: query, chat: chat)
            }
        }
        for pattern in globalSearchPatterns {
            if let groups = match(pattern, trimmed), let raw = groups.first ?? nil {
                guard let query = searchQuery(raw, quoted: isQuoted(raw)), isQuoted(raw) || !names(scopeMarkers, in: query) else {
                    return nil
                }
                return .search(query: query, chat: nil)
            }
        }
        return nil
    }

    public static func run(_ intent: TelegramIntent, call: Call, timeZone: TimeZone = .current, page: (String) -> Void = { _ in }) -> TelegramFastPathOutcome {
        switch intent {
        case let .lastMessages(chat, count):
            return lastMessages(chat: chat, count: count, call: call, timeZone: timeZone, page: page)
        case .unread:
            return unread(call: call, timeZone: timeZone)
        case .unreadCount:
            switch call("unread_count", [:]) {
            case let .failure(message):
                return failed(message, actions: 1)
            case let .success(data):
                guard let object = json(data) as? [String: Any] else {
                    return .declined("unexpected unread_count result")
                }
                let messages = (object["messages"] as? NSNumber)?.intValue ?? 0
                let chats = (object["chats"] as? NSNumber)?.intValue ?? 0
                let text = messages == 0 ? CoreL10n.tr("telegramReply.no.unread.messages") : CoreL10n.tr("telegramReply.unreadSummary", CoreL10n.tr("telegramReply.unreadMessages", messages), CoreL10n.tr("telegramReply.inChats", chats)) //TODOLANG
                return .answered(TelegramFastReply(text: text + footer, note: "The user asked how many unread messages they have; Dictator answered from Telegram directly: \(messages) in \(chats) chats.", actions: 1))
            }
        case let .search(query, chat):
            return search(query: query, chat: chat, call: call, timeZone: timeZone)
        case let .unreadIn(chat):
            return unreadIn(chat: chat, call: call, timeZone: timeZone, page: page)
        case let .day(chat, date):
            return day(chat: chat, date: date, call: call, timeZone: timeZone)
        case let .sentBy(sender, chat, count):
            return filtered(chat: chat, count: count, params: ["from": sender], what: "from \(sender)", call: call, timeZone: timeZone)
        case let .media(chat, type, count):
            return filtered(chat: chat, count: count, params: ["type": type], what: mediaNames[type] ?? type, call: call, timeZone: timeZone)
        case .listChats:
            switch call("list_chats", ["limit": 30]) {
            case let .failure(message):
                return failed(message, actions: 1)
            case let .success(data):
                let chats = json(data) as? [[String: Any]] ?? []
                guard !chats.isEmpty else {
                    return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.no.chats.found") + footer, note: "The user asked for their chats; Dictator found none.", actions: 1)) //TODOLANG
                }
                let lines = chats.map { chat -> String in
                    let unread = (chat["unread"] as? NSNumber)?.intValue ?? 0
                    return "• **\(escape(chat["title"] as? String ?? CoreL10n.tr("telegramReply.chat")))**" + (unread > 0 ? " · \(unread) unread" : "") //TODOLANG
                }
                return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.your.recent.chats") + lines.joined(separator: "\n") + footer, note: "The user asked for their recent chats; Dictator listed \(chats.count) from Telegram directly.", actions: 1)) //TODOLANG
            }
        }
    }

    static let footer = CoreL10n.tr("telegramReply.read.straight.from.telegram.ask.me.to.summarize") //TODOLANG

    static func failed(_ message: String, actions: Int) -> TelegramFastPathOutcome {
        guard message.hasPrefix("The user declined") else {
            return .declined(message)
        }
        return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.not.read.you.declined.it.in.telegram"), note: "The user asked to read their Telegram and declined the request in Telegram, so nothing was read.", actions: actions)) //TODOLANG
    }

    struct Collected {
        var title: String
        var chatId: Any?
        var messages: [[String: Any]]
        var endReached: Bool
        var actions: Int
    }

    enum Collection {
        case read(Collected)
        case failed(TelegramFastPathOutcome)
    }

    static func collect(chat: String, count: Int, call: Call, page: (String, Int) -> Void = { _, _ in }) -> Collection {
        var collected: [[String: Any]] = []
        var seen = Set<Int>()
        var before: Int?
        var title = chat
        var chatId: Any?
        var actions = 0
        var endReached = false
        paging: while collected.count < count, actions < maximumPages {
            var params: [String: Any] = ["chat": chat, "limit": count - collected.count]
            if let before {
                params["before"] = before
            }
            actions += 1
            switch call("read_messages", params) {
            case let .failure(message):
                if collected.isEmpty {
                    return .failed(failed(message, actions: actions))
                }
                break paging
            case let .success(data):
                guard let object = json(data) as? [String: Any], let messages = object["messages"] as? [[String: Any]] else {
                    if collected.isEmpty {
                        return .failed(.declined("unexpected read_messages result"))
                    }
                    break paging
                }
                if actions == 1 {
                    let resolved = (object["chat"] as? [String: Any])?["title"] as? String ?? ""
                    guard resembles(resolved, chat) else {
                        return .failed(.declined("Telegram found a chat with another title"))
                    }
                    title = resolved
                    chatId = (object["chat"] as? [String: Any])?["id"]
                }
                let fresh = messages.filter { message in
                    guard let id = (message["id"] as? NSNumber)?.intValue else { return false }
                    return seen.insert(id).inserted
                }
                if fresh.isEmpty {
                    endReached = true
                    break paging
                }
                collected.append(contentsOf: fresh)
                before = fresh.compactMap { ($0["id"] as? NSNumber)?.intValue }.min()
                if collected.count < count {
                    page(title, collected.count)
                }
            }
        }
        let ordered = collected.sorted { (($0["id"] as? NSNumber)?.intValue ?? 0) < (($1["id"] as? NSNumber)?.intValue ?? 0) }
        return .read(Collected(title: title, chatId: chatId, messages: ordered, endReached: endReached, actions: actions))
    }

    static func lastMessages(chat: String, count: Int, call: Call, timeZone: TimeZone, page: (String) -> Void) -> TelegramFastPathOutcome {
        let collection = collect(chat: chat, count: count, call: call) { title, shown in
            page(header(title: title, shown: shown, wanted: count, partial: true))
        }
        guard case let .read(read) = collection else {
            if case let .failed(outcome) = collection {
                return outcome
            }
            return .declined("unexpected read_messages result")
        }
        let title = read.title
        let endReached = read.endReached
        let actions = read.actions
        let ordered = read.messages
        let body = ordered.isEmpty ? CoreL10n.tr("telegramReply.no.messages") : render(ordered, timeZone: timeZone) //TODOLANG
        let shown = ordered.count
        let first = (ordered.first?["id"] as? NSNumber)?.intValue
        let last = (ordered.last?["id"] as? NSNumber)?.intValue
        let range = first.flatMap { first in last.map { " (message ids \(first)–\($0))" } } ?? ""
        let note = "The user asked for the last \(count) messages in “\(title)”; Dictator showed them \(shown) message\(shown == 1 ? "" : "s")\(range) straight from Telegram, without you. If they ask about them, read them with your tools."
        return .answered(TelegramFastReply(text: header(title: title, shown: shown, wanted: count, partial: false, endReached: endReached) + "\n\n" + body + footer, note: note, actions: actions))
    }

    static let mediaNames = ["photo": "photos", "video": "videos", "file": "files", "link": "links", "voice": CoreL10n.tr("telegramReply.voice.messages"), "music": "music", "gif": CoreL10n.tr("telegramReply.gifs"), "poll": "polls", "pinned": CoreL10n.tr("telegramReply.pinned.messages")] //TODOLANG

    static func unreadIn(chat: String, call: Call, timeZone: TimeZone, page: (String) -> Void) -> TelegramFastPathOutcome {
        switch call("read_messages", ["chat": chat, "limit": 30]) {
        case let .failure(message):
            return failed(message, actions: 1)
        case let .success(data):
            guard let object = json(data) as? [String: Any], let messages = object["messages"] as? [[String: Any]], let found = object["chat"] as? [String: Any] else {
                return .declined("unexpected read_messages result")
            }
            let title = found["title"] as? String ?? ""
            guard resembles(title, chat) else {
                return .declined("Telegram found a chat with another title")
            }
            let unread = (found["unread"] as? NSNumber)?.intValue ?? 0
            guard unread > 0 else {
                return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.no.unread.messages.in", CoreL10n.argument(escape(title))) + footer, note: "The user asked for the unread messages in “\(title)”; there were none.", actions: 1)) //TODOLANG
            }
            let wanted = min(unread, maximumMessages)
            if wanted <= messages.count {
                let ordered = messages.sorted { (($0["id"] as? NSNumber)?.intValue ?? 0) < (($1["id"] as? NSNumber)?.intValue ?? 0) }.suffix(wanted)
                let reply = "**“\(escape(title))”: \(unread) unread**\n\n" + render(Array(ordered), timeZone: timeZone) + footer //TODOLANG
                return .answered(TelegramFastReply(text: reply, note: "The user asked for the unread messages in “\(title)”; Dictator showed them \(ordered.count) straight from Telegram, without you.", actions: 1))
            }
            switch collect(chat: chat, count: wanted, call: call, page: { found, shown in page(header(title: found, shown: shown, wanted: wanted, partial: true)) }) {
            case let .failed(outcome):
                return outcome
            case let .read(read):
                let more = unread > read.messages.count ? CoreL10n.tr("telegramReply.the.latest", CoreL10n.argument(read.messages.count)) : "" //TODOLANG
                let reply = "**“\(escape(title))”: \(unread) unread**\(more)\n\n" + render(read.messages, timeZone: timeZone) + footer //TODOLANG
                return .answered(TelegramFastReply(text: reply, note: "The user asked for the unread messages in “\(title)”; Dictator showed them \(read.messages.count) straight from Telegram, without you.", actions: read.actions + 1))
            }
        }
    }

    static func day(chat: String, date: String, call: Call, timeZone: TimeZone) -> TelegramFastPathOutcome {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let format = DateFormatter()
        format.timeZone = timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        guard let start = format.date(from: date) else {
            return .declined("not a day")
        }
        var collected: [[String: Any]] = []
        var seen = Set<Int>()
        var before: Int?
        var title = chat
        var actions = 0
        var complete = false
        while actions < 4, collected.count < maximumMessages {
            var params: [String: Any] = ["chat": chat, "limit": 100]
            if let before {
                params["before"] = before
            } else {
                params["date"] = date
            }
            actions += 1
            guard case let .success(data) = call("read_messages", params), let object = json(data) as? [String: Any], let messages = object["messages"] as? [[String: Any]] else {
                if collected.isEmpty {
                    return .declined("read_messages failed")
                }
                break
            }
            if actions == 1 {
                let resolved = (object["chat"] as? [String: Any])?["title"] as? String ?? ""
                guard resembles(resolved, chat) else {
                    return .declined("Telegram found a chat with another title")
                }
                title = resolved
            }
            let fresh = messages.filter { message in
                guard let id = (message["id"] as? NSNumber)?.intValue else { return false }
                return seen.insert(id).inserted
            }
            if fresh.isEmpty {
                complete = true
                break
            }
            let onDay = fresh.filter { message in self.date(message).map { calendar.isDate($0, inSameDayAs: start) } ?? false }
            collected += onDay
            before = fresh.compactMap { ($0["id"] as? NSNumber)?.intValue }.min()
            if fresh.contains(where: { message in self.date(message).map { $0 < start } ?? false }) {
                complete = true
                break
            }
        }
        let ordered = collected.sorted { (($0["id"] as? NSNumber)?.intValue ?? 0) < (($1["id"] as? NSNumber)?.intValue ?? 0) }
        let shownDay = DateFormatter()
        shownDay.timeZone = timeZone
        shownDay.locale = Locale(identifier: "en_US_POSIX")
        shownDay.dateFormat = "EEE d MMM yyyy"
        let label = shownDay.string(from: start)
        guard !ordered.isEmpty else {
            return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.no.messages.in.on", CoreL10n.argument(escape(title)), CoreL10n.argument(label)) + footer, note: "The user asked for the messages in “\(title)” on \(date); there were none.", actions: actions)) //TODOLANG
        }
        let more = complete ? "" : CoreL10n.tr("telegramReply.the.latest.of.that.day", CoreL10n.argument(ordered.count)) //TODOLANG
        let reply = "**“\(escape(title))” on \(label): \(ordered.count) message\(ordered.count == 1 ? "" : "s")**\(more)\n\n" + render(ordered, timeZone: timeZone, days: false) + footer //TODOLANG
        return .answered(TelegramFastReply(text: reply, note: "The user asked for the messages in “\(title)” on \(date); Dictator showed them \(ordered.count) straight from Telegram, without you.", actions: actions))
    }

    static func filtered(chat: String, count: Int, params extra: [String: Any], what: String, call: Call, timeZone: TimeZone) -> TelegramFastPathOutcome {
        var params: [String: Any] = ["chat": chat, "query": "", "limit": min(count, maximumSearch)]
        params.merge(extra) { _, new in new }
        switch call("search_messages", params) {
        case let .failure(message):
            return failed(message, actions: 1)
        case let .success(data):
            let results = ((json(data) as? [String: Any])?["results"] as? [[String: Any]] ?? []).sorted { (($0["id"] as? NSNumber)?.intValue ?? 0) < (($1["id"] as? NSNumber)?.intValue ?? 0) }
            guard !results.isEmpty else {
                return .declined("nothing found")
            }
            let found = (results.first?["chat"] as? [String: Any])?["title"] as? String ?? chat
            guard resembles(found, chat) else {
                return .declined("Telegram found a chat with another title")
            }
            let lines = results.map { line($0, timeZone: timeZone, withDay: true) }
            let reply = "**“\(escape(found))”, \(escape(what)): \(results.count)**\n\n" + lines.joined(separator: "\n") + footer //TODOLANG
            return .answered(TelegramFastReply(text: reply, note: "The user asked for \(what) in “\(found)”; Dictator showed them \(results.count) straight from Telegram, without you.", actions: 1))
        }
    }

    static func header(title: String, shown: Int, wanted: Int, partial: Bool, endReached: Bool = false) -> String {
        if partial {
            return CoreL10n.tr("telegramReply.reading.of", CoreL10n.argument(title), CoreL10n.argument(shown), CoreL10n.argument(wanted)) //TODOLANG
        }
        let lead = CoreL10n.tr("telegramReply.lastMessages", shown, escape(title)) //TODOLANG
        if shown < wanted {
            return lead + (endReached ? CoreL10n.tr("telegramReply.that.s.all.there.is") : CoreL10n.tr("telegramReply.of.the.asked.ask.me.for.the.rest", CoreL10n.argument(shown), CoreL10n.argument(wanted))) //TODOLANG
        }
        return lead
    }

    static func resembles(_ title: String, _ requested: String) -> Bool {
        let request = requested.trimmingCharacters(in: .whitespaces)
        if request.hasPrefix("@") || request.lowercased().contains("t.me/") || request.allSatisfy({ $0.isNumber || $0 == "-" }) || (request.hasPrefix("+") && request.dropFirst().allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" })) {
            return !title.isEmpty
        }
        let found = skeleton(title)
        let wanted = skeleton(request)
        return !found.isEmpty && !wanted.isEmpty && (found.contains(wanted) || wanted.contains(found))
    }

    static let lookalikes: [Character: Character] = [
        "а": "a", "в": "b", "е": "e", "ё": "e", "з": "3", "и": "u", "й": "u", "к": "k", "м": "m", "н": "h", "о": "o",
        "п": "n", "р": "p", "с": "c", "т": "t", "у": "y", "х": "x", "ь": "b", "ч": "4", "ш": "w", "г": "r", "л": "n"
    ]

    static func skeleton(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var result = ""
        for character in folded {
            if let mapped = lookalikes[character] {
                result.append(mapped)
            } else if character.isLetter || character.isNumber {
                result.append(character)
            }
        }
        return result
    }

    static func unread(call: Call, timeZone: TimeZone) -> TelegramFastPathOutcome {
        switch call("unread_chats", ["limit": 15, "messages": 3]) {
        case let .failure(message):
            return failed(message, actions: 1)
        case let .success(data):
            guard let object = json(data) as? [String: Any] else {
                return .declined("unexpected unread_chats result")
            }
            let chats = object["chats"] as? [[String: Any]] ?? []
            guard !chats.isEmpty else {
                return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.nothing.unread") + footer, note: "The user asked for their unread chats; Dictator found none.", actions: 1)) //TODOLANG
            }
            var parts: [String] = []
            for chat in chats {
                let unread = (chat["unread"] as? NSNumber)?.intValue ?? 0
                var block = CoreL10n.tr("telegramReply.chat.unread", CoreL10n.argument(escape(chat["title"] as? String ?? CoreL10n.tr("telegramReply.chat"))), CoreL10n.argument(unread)) //TODOLANG
                let messages = (chat["messages"] as? [[String: Any]] ?? []).sorted { (($0["id"] as? NSNumber)?.intValue ?? 0) < (($1["id"] as? NSNumber)?.intValue ?? 0) }
                if !messages.isEmpty {
                    block += "\n" + render(messages, timeZone: timeZone, days: false)
                }
                parts.append(block)
            }
            let note = "The user asked what's unread; Dictator showed \(chats.count) unread chats with their latest messages straight from Telegram, without you."
            return .answered(TelegramFastReply(text: CoreL10n.tr("telegramReply.unread.heading") + parts.joined(separator: "\n\n") + footer, note: note, actions: 1)) //TODOLANG
        }
    }

    static func search(query: String, chat: String?, call: Call, timeZone: TimeZone) -> TelegramFastPathOutcome {
        var params: [String: Any] = ["query": query, "limit": 20]
        if let chat {
            params["chat"] = chat
        }
        switch call("search_messages", params) {
        case let .failure(message):
            return failed(message, actions: 1)
        case let .success(data):
            let results = (json(data) as? [String: Any])?["results"] as? [[String: Any]] ?? []
            let scope = chat.map { " in “\(escape($0))”" } ?? ""
            guard !results.isEmpty else {
                return .declined("the search found nothing")
            }
            let lines = results.map { result -> String in
                let where_ = chat == nil ? ((result["chat"] as? [String: Any])?["title"] as? String).map { "\(escape($0)) › " } ?? "" : ""
                return where_ + line(result, timeZone: timeZone, withDay: true)
            }
            let note = "The user searched their messages for “\(query)”\(chat.map { " in “\($0)”" } ?? ""); Dictator showed \(results.count) results straight from Telegram, without you."
            return .answered(TelegramFastReply(text: "**\(results.count) result\(results.count == 1 ? "" : "s") for “\(escape(query))”\(scope)**\n\n" + lines.joined(separator: "\n") + footer, note: note, actions: 1)) //TODOLANG
        }
    }

    static func render(_ messages: [[String: Any]], timeZone: TimeZone, days: Bool = true) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let dayFormat = DateFormatter()
        dayFormat.timeZone = timeZone
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.dateFormat = "EEE d MMM yyyy"
        var lines: [String] = []
        var lastDay: DateComponents?
        for message in messages {
            if days, let date = date(message) {
                let day = calendar.dateComponents([.year, .month, .day], from: date)
                if day != lastDay {
                    lines.append((lines.isEmpty ? "" : "\n") + "__\(dayFormat.string(from: date))__")
                    lastDay = day
                }
            }
            lines.append(line(message, timeZone: timeZone, withDay: false))
        }
        return lines.joined(separator: "\n")
    }

    static func line(_ message: [String: Any], timeZone: TimeZone, withDay: Bool) -> String {
        let format = DateFormatter()
        format.timeZone = timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = withDay ? "d MMM HH:mm" : "HH:mm"
        let time = date(message).map { "`\(format.string(from: $0))` " } ?? ""
        let outgoing = message["outgoing"] as? Bool == true
        let from = outgoing ? CoreL10n.tr("telegramReply.you") : (message["from"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? CoreL10n.tr("telegramReply.someone") //TODOLANG
        var text = (message["text"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            text = message["has_media"] as? Bool == true ? "[media]" : "[empty]" //TODOLANG
        }
        if text.count > maximumText {
            text = String(text.prefix(maximumText)) + "…"
        }
        let forwarded = (message["forwarded_from"] as? String).map { " ↪︎ \(escape($0))" } ?? ""
        return "\(time)**\(escape(from))**\(forwarded): \(escape(text))"
    }

    static func date(_ message: [String: Any]) -> Date? {
        guard let raw = message["date"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: raw)
    }

    static func json(_ data: Data) -> Any? {
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static let markers = ["**", "__", "~~", "||", "``", "](", "$$", "\\(", "\\["]

    static func escape(_ text: String) -> String {
        return text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let token = String(word)
            guard markers.contains(where: { token.contains($0) }) else {
                return token
            }
            if (token.hasPrefix("https://") || token.hasPrefix("http://")) && !token.contains("`") {
                return "`" + token + "`"
            }
            var escaped = token
            for mark in markers {
                let split = String(mark.prefix(1)) + "\u{2060}" + String(mark.dropFirst())
                while escaped.contains(mark) {
                    escaped = escaped.replacingOccurrences(of: mark, with: split)
                }
            }
            return escaped
        }.joined(separator: " ")
    }

    static let quoteMarks = "\"'“”«»„`"

    static func isQuoted(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 2, quoteMarks.contains(trimmed.first!), quoteMarks.contains(trimmed.last!) else {
            return false
        }
        return !trimmed.dropFirst().dropLast().contains(where: { quoteMarks.contains($0) })
    }

    static func searchQuery(_ raw: String, quoted: Bool) -> String? {
        let query = clean(raw)
        guard !query.isEmpty else {
            return nil
        }
        if quoted {
            return query.contains(where: { quoteMarks.contains($0) }) ? nil : query
        }
        guard query.split(separator: " ").count <= maximumQueryWords, !hasSecondClause(query), !names(questionMarkers, in: query) else {
            return nil
        }
        return query
    }

    static func names(_ markers: [String], in text: String) -> Bool {
        let lowered = " " + text.lowercased() + " "
        return markers.contains { lowered.contains($0) }
    }

    static let questionMarkers = [" why ", " how ", " when ", " where ", " who ", " what ", " which ", " is it ", " was it ", " did ", " почему ", " зачем ", " как ", " когда ", " где ", " кто ", " что ", " ли "]
    static let scopeMarkers = [" in ", " в чате ", " в группе ", " в канале "]
    static let selfNames: Set<String> = ["me", "my", "myself", "self", "i", "я", "меня", "мне", "себя", "мои", "моих"]

    static func clean(_ raw: String?) -> String {
        let quotes = CharacterSet(charactersIn: "\"'“”«»„`")
        return (raw ?? "").trimmingCharacters(in: quotes.union(.whitespaces))
    }

    static func chatName(_ raw: String?) -> String? {
        var name = clean(raw)
        for suffix in [" chat", " group", " channel", " чате", " чата", " группе", " канале"] where name.lowercased().hasSuffix(suffix) && name.count > suffix.count + 1 {
            name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        name = clean(name)
        guard !name.isEmpty, name.count <= maximumChatName, !hasSecondClause(name), !name.contains(":"), !name.contains("?"), !selfNames.contains(name.lowercased()) else {
            return nil
        }
        if name.allSatisfy(\.isNumber), name.count < 5 {
            return nil
        }
        return name
    }

    static func hasSecondClause(_ text: String) -> Bool {
        return names(clauseMarkers, in: text)
    }

    static let clauseMarkers = [" and ", " then ", " & ", ",", ";", " but ", " summar", " translat", " reply", " answer", " send", " write", " delete", " forward", " и ", " а потом ", " потом ", " затем ", " перескаж", " сократи", " переведи", " ответь", " отправь", " напиши", " удали", " перешли"]

    static func match(_ pattern: NSRegularExpression, _ text: String) -> [String?]? {
        let range = NSRange(text.startIndex..., in: text)
        guard let result = pattern.firstMatch(in: text, range: range) else {
            return nil
        }
        return (1 ..< result.numberOfRanges).map { index in
            let groupRange = result.range(at: index)
            guard groupRange.location != NSNotFound, let swiftRange = Range(groupRange, in: text) else {
                return nil
            }
            return String(text[swiftRange])
        }
    }

    static func regex(_ pattern: String) -> NSRegularExpression {
        return try! NSRegularExpression(pattern: "^" + pattern + "$", options: [.caseInsensitive])
    }

    static let fetch = #"(?:please\s+)?(?:(?:can|could)\s+you\s+)?(?:(?:(?:give|show|get|read|fetch|list|display|pull)(?:\s+me)?|send\s+me)\s+)?(?:the\s+)?"#
    static let fetchRU = #"(?:пожалуйста\s+)?(?:(?:покажи|дай|выведи|прочитай|прочти|скинь|пришли)(?:\s+мне)?\s+)?"#

    static let lastMessagesPatterns: [NSRegularExpression] = [
        regex(fetch + #"(?:(\d{1,3})\s+)?(?:last|latest|recent|newest)\s+(?:(\d{1,3})\s+)?(messages?|msgs?)\s+(?:in|from|of|at)\s+(?:the\s+)?(?:chat\s+|group\s+|channel\s+)?(.+)"#),
        regex(fetchRU + #"(?:(\d{1,3})\s+)?(?:последние|последних|последнее|недавние)\s+(?:(\d{1,3})\s+)?(сообщени[йяе]|смс)\s+(?:в|из|от|с)\s+(?:(?:чате|чата|чат|группе|группы|канале|канала)\s+)?(.+)"#)
    ]

    static let unreadPatterns: [NSRegularExpression] = [
        regex(#"(?:(?:show|list|give|get)(?:\s+me)?\s+)?(?:my\s+)?(?:the\s+)?unread(?:\s+(?:chats|messages))?"#),
        regex(#"what(?:'s|’s|\s+is)\s+unread"#),
        regex(#"what\s+did\s+i\s+miss"#),
        regex(#"(?:покажи\s+)?(?:мои\s+)?непрочитанн(?:ые|ое)(?:\s+(?:чаты|сообщения))?"#),
        regex(#"что\s+я\s+пропустил[аи]?"#)
    ]

    static let unreadCountPatterns: [NSRegularExpression] = [
        regex(#"how\s+many\s+unread(?:\s+(?:messages|chats))?(?:\s+do\s+i\s+have)?"#),
        regex(#"сколько\s+(?:у\s+меня\s+)?непрочитанных(?:\s+(?:сообщений|чатов))?"#)
    ]

    static let listChatsPatterns: [NSRegularExpression] = [
        regex(#"(?:(?:list|show)(?:\s+me)?\s+)?my\s+(?:recent\s+)?chats"#),
        regex(#"(?:list|show)(?:\s+me)?\s+(?:recent\s+)?chats"#),
        regex(#"(?:покажи\s+)?(?:мои\s+)?(?:последние\s+)?чаты"#),
        regex(#"список\s+чатов"#)
    ]

    static let scopedSearchPatterns: [(NSRegularExpression, Bool)] = [
        (regex(#"(?:search|find|look\s+for)\s+(?:messages\s+)?(?:about\s+|for\s+|with\s+)?["“«'](.+?)["”»']\s+in\s+(?:the\s+)?(?:chat\s+|group\s+|channel\s+)?(.+)"#), true),
        (regex(#"search\s+in\s+(?:the\s+)?(?:chat\s+|group\s+|channel\s+)?(.+?)\s+for\s+(.+)"#), false),
        (regex(#"(?:найди|поищи|ищи)\s+(?:сообщения\s+)?(?:про\s+|о\s+|об\s+)?["“«'](.+?)["”»']\s+в\s+(?:чате\s+|группе\s+|канале\s+)?(.+)"#), true)
    ]

    static let globalSearchPatterns: [NSRegularExpression] = [
        regex(#"search\s+(?:my\s+)?messages\s+(?:for|about)\s+(.+)"#),
        regex(#"(?:найди|поищи)\s+(?:в\s+)?(?:моих\s+)?сообщени(?:ях|я)\s+(?:про|о|об)\s+(.+)"#)
    ]
}
