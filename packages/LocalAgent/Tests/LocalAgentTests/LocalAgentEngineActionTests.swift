import XCTest
@testable import LocalAgent

final class EngineEnvironment: LocalAgentEnvironment {
    let passcodeGate = LocalAgentPasscodeGate(locked: false)
    let me = LocalAgentChat(id: "9", title: "Saved Messages", kind: .saved, username: nil, unread: 0)
    let alice = LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: 0)
    let group = LocalAgentChat(id: "-100", title: "Team", kind: .group, username: "team", unread: 0)
    let bot = LocalAgentChat(id: "7", title: "GIF", kind: .bot, username: "gif", unread: 0)
    let channel = LocalAgentChat(id: "-1001234", title: "Private", kind: .channel, username: nil, unread: 0)
    var stored: [LocalAgentMessage] = (1 ... 30).map { LocalAgentMessage(id: Int32($0), date: 0, from: "Alice", outgoing: false, text: "message \($0)") }
    var calls: [String] = []
    var confirmations: [LocalAgentConfirmation] = []
    var approve = true
    var sentFile: LocalAgentFile?
    var sentPoll: LocalAgentPoll?
    var readOnly: Set<String> = []

    func postingProblem(_ chat: LocalAgentChat) -> String? {
        return readOnly.contains(chat.id) ? "can't post in \(chat.title)" : nil
    }

    var titleFallback: [String: LocalAgentChat] = [:]

    func resolveChat(_ reference: String) -> LocalAgentChat? {
        let name = reference.hasPrefix("@") ? String(reference.dropFirst()).lowercased() : reference
        return [me, alice, group, bot, channel].first { $0.id == reference || $0.username == name || (reference == "me" && $0.kind == .saved) } ?? titleFallback[reference]
    }

    func recentChats(limit: Int) -> [LocalAgentChat] {
        return [me, alice, group]
    }

    func messages(in chat: LocalAgentChat, limit: Int) -> [LocalAgentMessage] {
        return Array(stored.suffix(limit))
    }

    func unreadCount() -> (messages: Int32, chats: Int32) {
        return (0, 0)
    }

    func openChat(_ chat: LocalAgentChat) -> Bool {
        return true
    }

    func draft(_ text: String, in chat: LocalAgentChat) -> Bool {
        return true
    }

    func send(_ text: String, to chat: LocalAgentChat) -> Bool {
        return true
    }

    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome {
        confirmations.append(confirmation)
        return approve ? .approved : .declined
    }

    func channel(internalId: Int64) -> LocalAgentChat? {
        return internalId == 1234 ? channel : nil
    }

    func inviteInfo(_ hash: String) -> Result<[String: Any], LocalAgentActionError> {
        return .success(["invite": true, "title": "Invite \(hash)"])
    }

    func joinInvite(_ hash: String) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("join invite \(hash)")
        return .success(["joined": true])
    }

    func translate(_ texts: [String], to language: String) -> [String]? {
        return texts.map { "\(language): \($0)" }
    }

    func sendPoll(_ poll: LocalAgentPoll, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        sentPoll = poll
        return true
    }

    func sendFile(_ file: LocalAgentFile, caption: String?, to chat: LocalAgentChat, topic: Int64?) -> String? {
        sentFile = file
        return nil
    }

    func downloadMedia(_ messageId: Int32, in chat: LocalAgentChat, maxBytes: Int) -> Result<LocalAgentFile, LocalAgentActionError> {
        return .success(LocalAgentFile(name: "a.txt", data: Data("hi".utf8), kind: .document, mimeType: "text/plain"))
    }

    func addMembers(_ users: [LocalAgentChat], to chat: LocalAgentChat) -> String? {
        calls.append("add \(users.map { $0.id }) to \(chat.id)")
        return nil
    }

    func deleteChat(_ chat: LocalAgentChat, forEveryone: Bool) -> String? {
        calls.append("delete \(chat.id) \(forEveryone)")
        return nil
    }

    func createTopic(in chat: LocalAgentChat, title: String) -> Result<Int64, LocalAgentActionError> {
        calls.append("topic \(title)")
        return .success(77)
    }

    func editTopic(_ topic: Int64, in chat: LocalAgentChat, title: String?, closed: Bool?) -> String? {
        calls.append("edit topic \(topic) \(title ?? "-") \(closed.map { "\($0)" } ?? "-")")
        return nil
    }

    func starsBalance() -> Int64? {
        return 42
    }

    func clearHistory(_ chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        calls.append("clear \(chat.id)")
        return true
    }

    func setAdmin(_ user: LocalAgentChat, in chat: LocalAgentChat, rights: [String], rank: String?) -> String? {
        calls.append("admin \(user.id) in \(chat.id): \(rights.joined(separator: ",")) \(rank ?? "-")")
        return nil
    }

    func restrict(_ user: LocalAgentChat, in chat: LocalAgentChat, deny: [String], untilDate: Int32?) -> String? {
        calls.append("restrict \(user.id) in \(chat.id): \(deny.joined(separator: ",")) \(untilDate == nil ? "forever" : "until")")
        return nil
    }

    func setChatPermissions(_ chat: LocalAgentChat, deny: [String]?, slowModeSeconds: Int?) -> String? {
        calls.append("permissions \(chat.id): \(deny?.joined(separator: ",") ?? "-") \(slowModeSeconds.map { "\($0)" } ?? "-")")
        return nil
    }

    func messageLink(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        return chat.kind == .channel ? "https://t.me/c/1234/\(messageId)" : nil
    }

    func commonGroups(with user: LocalAgentChat, limit: Int) -> [LocalAgentChat]? {
        return [group]
    }

    func setUsername(_ username: String?, for chat: LocalAgentChat?) -> String? {
        calls.append("username \(chat?.id ?? "me") \(username ?? "-")")
        return nil
    }

    func openInApp(_ link: String) -> Bool {
        calls.append("open \(link)")
        return true
    }

    func scheduledMessages(in chat: LocalAgentChat) -> [LocalAgentMessage]? {
        return [LocalAgentMessage(id: 2, date: 1_800_000_000, from: "me", outgoing: true, text: "Call Anna")]
    }

    func manageScheduled(_ ids: [Int32], in chat: LocalAgentChat, sendNow: Bool) -> String? {
        calls.append("scheduled \(chat.id) \(ids) \(sendNow ? "now" : "cancel")")
        return nil
    }

    func markUnread(_ chat: LocalAgentChat) -> Bool {
        calls.append("unread \(chat.id)")
        return true
    }

    func setAutoDelete(_ chat: LocalAgentChat, seconds: Int) -> String? {
        calls.append("auto-delete \(chat.id) \(seconds)")
        return nil
    }

    func postStory(_ image: LocalAgentFile, caption: String, privacy: String, hours: Int) -> String? {
        calls.append("story \(image.name) \(privacy) \(hours) \(caption)")
        return nil
    }

    func notificationSettings() -> [String: Any]? {
        return ["groups": ["enabled": true, "previews": true]]
    }

    func setNotifications(scope: String?, enabled: Bool?, previews: Bool?, contactsJoined: Bool?) -> String? {
        calls.append("notifications \(scope ?? "-") \(enabled.map { "\($0)" } ?? "-") \(previews.map { "\($0)" } ?? "-") \(contactsJoined.map { "\($0)" } ?? "-")")
        return nil
    }

    func stickerSets(emoji: Bool) -> [[String: Any]]? {
        return [["title": emoji ? "Emoji" : "Cats", "name": emoji ? "emo" : "cats"]]
    }

    func stickerSetInfo(_ name: String, emoji: Bool) -> Result<[String: Any], LocalAgentActionError> {
        return .success(["sticker_set": ["name": name, "emoji": emoji]])
    }

    func addStickerSet(_ name: String) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("add set \(name)")
        return .success(["added": name])
    }

    func removeStickerSet(_ name: String, archive: Bool) -> String? {
        calls.append("remove set \(name) \(archive)")
        return nil
    }

    func setEmojiStatus(set: String?, emoji: String?, id: Int64?, hours: Int?) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("status \(set ?? "-") \(emoji ?? "-") \(id.map(String.init) ?? "-") \(hours.map(String.init) ?? "-")")
        return .success([:])
    }

    func chatThemes(for chat: LocalAgentChat?) -> [String: Any]? {
        calls.append("themes \(chat?.title ?? "-")")
        return ["themes": ["🏠"]]
    }

    func setChatTheme(_ chat: LocalAgentChat, emoji: String?) -> String? {
        calls.append("theme \(chat.title) \(emoji ?? "-")")
        return nil
    }

    func setBirthday(day: Int, month: Int, year: Int?) -> String? {
        calls.append("birthday \(day).\(month).\(year.map(String.init) ?? "-")")
        return nil
    }

    func removeBirthday() -> String? {
        calls.append("birthday removed")
        return nil
    }

    var appearance: [String: Any] = ["mode": "day", "font_size": 13, "bubbles": true]

    func appAppearance() -> [String: Any]? {
        return appearance
    }

    func storyViewers(_ id: Int32, limit: Int) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("viewers \(id) \(limit)")
        return id == 1 ? .success(["story": 1, "views": 2, "viewers": [["name": "Alice", "reaction": "❤️"]]]) : .failure(.failed("no story"))
    }

    func reactToStory(_ id: Int32, of chat: LocalAgentChat, emoji: String?) -> String? {
        calls.append("story reaction \(chat.title) \(id) \(emoji ?? "-")")
        return nil
    }

    func profileGifts(_ chat: LocalAgentChat, limit: Int) -> (total: Int, gifts: [[String: Any]])? {
        calls.append("gifts \(chat.title) \(limit)")
        return (3, [["kind": "regular", "title": "Bear", "stars": 15]])
    }

    func shareContact(_ user: LocalAgentChat, to chat: LocalAgentChat) -> String? {
        calls.append("contact \(user.title) to \(chat.title)")
        return user.username == "alice" ? nil : "no phone"
    }

    var language = "en"

    func appLanguage() -> [String: Any]? {
        return ["language": language, "available": [["code": "en"], ["code": "ru"]]]
    }

    func setAppLanguage(_ code: String) -> String? {
        calls.append("language \(code)")
        guard code == "en" || code == "ru" else {
            return "no such language"
        }
        language = code
        return nil
    }

    var cutComments = false

    func comments(on post: Int32, in chat: LocalAgentChat, limit: Int, before: Int32?) -> Result<LocalAgentComments, LocalAgentActionError> {
        calls.append("comments \(chat.title) \(post) \(limit) \(before.map(String.init) ?? "-")")
        guard chat.kind == .channel else {
            return .failure(.failed("no comments"))
        }
        return .success(LocalAgentComments(discussion: group, thread: 77, total: 2, messages: [LocalAgentMessage(id: 78, date: 0, from: "Bob", outgoing: false, text: "first"), LocalAgentMessage(id: 79, date: 0, from: "Eve", outgoing: false, text: "second")], olderNotLoaded: cutComments))
    }

    func sendDice(_ emoji: String, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        calls.append("dice \(emoji) \(chat.title)")
        return true
    }

    func transcribe(_ messageId: Int32, in chat: LocalAgentChat) -> Result<String, LocalAgentActionError> {
        calls.append("transcribe \(chat.title) \(messageId)")
        return messageId == 1 ? .success("call me back") : .failure(.invalid("Message \(messageId) is not a voice or video message."))
    }

    func similarChannels(to chat: LocalAgentChat, limit: Int) -> (total: Int, channels: [(chat: LocalAgentChat, subscribers: Int)])? {
        calls.append("similar \(chat.title) \(limit)")
        return (12, [(chat: LocalAgentChat(id: "-1005", title: "Tech", kind: .channel, username: "tech", unread: 0), subscribers: 900), (chat: LocalAgentChat(id: "-1006", title: "Spam", kind: .channel, username: "spam", unread: 0), subscribers: 5)])
    }

    func sendChecklist(_ checklist: LocalAgentChecklist, to chat: LocalAgentChat, topic: Int64?) -> Bool {
        calls.append("checklist \(chat.title) \(checklist.title) \(checklist.items.joined(separator: "|")) \(checklist.othersCanAdd) \(checklist.othersCanComplete)")
        return true
    }

    func updateChecklist(_ messageId: Int32, in chat: LocalAgentChat, done: [Int], undone: [Int], add: [String]) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("tick \(messageId) \(done) \(undone) \(add)")
        return .success(["message_id": Int(messageId)])
    }

    func closePoll(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        calls.append("close \(chat.title) \(messageId)")
        return messageId == 3 ? nil : "that message is not a poll"
    }

    func savedTags() -> [LocalAgentSavedTag]? {
        return [LocalAgentSavedTag(emoji: "👍", title: "Ideas", count: 4), LocalAgentSavedTag(emoji: "🔥", title: nil, count: 1)]
    }

    func nameSavedTag(emoji: String, title: String?) -> String? {
        calls.append("name \(emoji) \(title ?? "-")")
        return nil
    }

    var searchFilters: [LocalAgentSearchFilter] = []
    var searchScopes: [String] = []

    func searchMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        searchFilters.append(filter)
        searchScopes.append(chat?.id ?? "all")
        return []
    }

    var exportDirectory: URL?
    var screen: LocalAgentScreen?

    func currentScreen() -> LocalAgentScreen? {
        return screen
    }

    func profilePhoto(_ chat: LocalAgentChat) -> Result<LocalAgentFile, LocalAgentActionError> {
        calls.append("photo \(chat.title)")
        return chat.kind == .group ? .failure(.failed("no photo")) : .success(LocalAgentFile(name: "avatar.jpg", data: Data([1, 2, 3]), kind: .photo, mimeType: "image/jpeg"))
    }

    func relationship(with chat: LocalAgentChat) -> [String: Any] {
        return chat.kind == .user ? ["is_contact": true, "common_groups": 2] : [:]
    }
    var history: [LocalAgentMessage] = []
    var pageProblems: [String: LocalAgentActionError] = [:]

    func recentMessages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<[LocalAgentMessage], LocalAgentActionError> {
        let page = before.map { String($0) } ?? "-"
        if let problem = pageProblems[page] {
            calls.append("failed page \(page)")
            return .failure(problem)
        }
        return .success(messages(in: chat, limit: limit, before: before, topic: topic))
    }

    var cutPages: [String: Int] = [:]
    var strays: [Int32: Int32] = [:]

    func page(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<LocalAgentHistoryPage, LocalAgentActionError> {
        let stored = cutPages[before.map { String($0) } ?? "-"]
        return recentMessages(in: chat, limit: limit, before: before, topic: topic).map { messages in
            LocalAgentHistoryPage(messages: stored.map { Array(messages.suffix($0)) } ?? messages, olderNotLoaded: stored != nil)
        }
    }

    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?) -> [LocalAgentMessage] {
        guard chat.title == "Team" else {
            return Array(stored.suffix(limit))
        }
        calls.append("page \(limit) \(before.map(String.init) ?? "-")")
        let before = before.map { strays[$0] ?? $0 }
        return Array(history.filter { before == nil || $0.id < before! }.suffix(limit))
    }

    var topicHistory: [Int64: [LocalAgentMessage]] = [:]

    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> [LocalAgentMessage] {
        guard let topic, let history = topicHistory[topic] else {
            return topic == nil ? messages(in: chat, limit: limit, before: before) : []
        }
        calls.append("topic \(topic) page \(limit) \(before.map(String.init) ?? "-")")
        return Array(history.filter { before == nil || $0.id < before! }.suffix(limit))
    }

    func messages(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> [LocalAgentMessage]? {
        calls.append("forward \(limit) \(after.map(String.init) ?? "-")")
        if let after, !history.contains(where: { $0.id == after }) {
            return nil
        }
        return Array(history.filter { after == nil || $0.id > after! }.prefix(limit))
    }

    func summarize(_ messageId: Int32, in chat: LocalAgentChat, language: String?) -> Result<String, LocalAgentActionError> {
        calls.append("summarize \(messageId) \(language ?? "-")")
        return .success("A short summary")
    }

    var starsLedger = [LocalAgentStarsTransaction(id: "t0", date: 1_700_000_000, nanos: -5 * LocalAgentStarsTransaction.nanosPerUnit, counterparty: LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: nil), kind: "paid reaction")]
    var starsLoaded: [Int] = []
    var starsTimeouts: [TimeInterval] = []
    var countFilters: [LocalAgentSearchFilter] = []
    var countOverride: ((LocalAgentSearchFilter) -> Int)?
    var searchWorks = true
    var basicGroups: Set<String> = []
    var countCalls = 0
    var failCountAt: Int?
    var probes = 0
    var countTimeouts: [TimeInterval] = []
    var senderScan = LocalAgentSenderScan(senders: [], total: 0)
    var memberFacts = LocalAgentPeopleFacts()
    var trustFacts = LocalAgentPeopleFacts()
    var audienceResult = LocalAgentAudience(kind: "channel", periodStart: 0, periodEnd: 0, graphs: [:])
    var audienceRequests: [[String]] = []
    var shares: [LocalAgentPublicShare] = []
    var giveawayFacts = LocalAgentPeopleFacts()
    var giftFacts = LocalAgentPeopleFacts()
    var collectible: LocalAgentCollectible?
    var authorFacts = LocalAgentPeopleFacts()
    var twoStep: LocalAgentTwoStepStatus?
    var earningsAccessByChat: [String: LocalAgentEarningsAccess] = [:]
    var notOwned: Set<String> = []
    var earningsChecks: [String] = []

    func earningsAccess(of owner: LocalAgentChat) -> Result<LocalAgentEarningsAccess, LocalAgentActionError> {
        earningsChecks.append(owner.id)
        if notOwned.contains(owner.id) {
            return .failure(.invalid("\(owner.title) is not a bot the user owns"))
        }
        return .success(earningsAccessByChat[owner.id] ?? LocalAgentEarningsAccess(stars: true, ton: true))
    }

    func starsTransactions(of owner: LocalAgentChat?, ton: Bool, direction: String, timeout: TimeInterval, enough: ([LocalAgentStarsTransaction]) -> Bool) -> Result<LocalAgentStarsTransactions, LocalAgentActionError> {
        calls.append("stars \(owner?.id ?? "me") \(ton ? "ton" : "stars") \(direction)")
        starsTimeouts.append(timeout)
        let ledger = starsLedger.filter { direction == "all" || (direction == "incoming") == ($0.nanos > 0) }
        var loaded: [LocalAgentStarsTransaction] = []
        while loaded.count < ledger.count {
            loaded += ledger[loaded.count ..< min(ledger.count, loaded.count + (loaded.isEmpty ? 25 : 50))]
            if enough(loaded) {
                break
            }
        }
        starsLoaded.append(loaded.count)
        return .success(LocalAgentStarsTransactions(items: loaded, more: loaded.count < ledger.count))
    }

    var replies = [LocalAgentQuickReply(id: 1, shortcut: "hours", preview: "We open at 9", messages: 2)]
    var businessHours: LocalAgentBusinessHours?
    var autoMessages: [String] = []

    func quickReplies() -> [LocalAgentQuickReply]? {
        return replies
    }

    func createQuickReply(shortcut: String, text: String) -> Result<LocalAgentQuickReply, LocalAgentActionError> {
        let reply = LocalAgentQuickReply(id: Int32(replies.count + 10), shortcut: shortcut, preview: text, messages: 1)
        replies.append(reply)
        calls.append("create /\(shortcut) \(text)")
        return .success(reply)
    }

    func deleteQuickReply(_ reply: LocalAgentQuickReply) -> Bool {
        replies.removeAll { $0.id == reply.id }
        calls.append("delete /\(reply.shortcut)")
        return true
    }

    func businessSettings() -> [String: Any]? {
        return ["hours": "off"]
    }

    func setBusinessHours(_ hours: LocalAgentBusinessHours?) -> String? {
        businessHours = hours
        calls.append("hours \(hours?.readable.joined(separator: ",") ?? "off")")
        return nil
    }

    func setBusinessLocation(address: String?, latitude: Double?, longitude: Double?) -> String? {
        calls.append("location \(address ?? "off") \(latitude.map { "\($0)" } ?? "-")")
        return nil
    }

    func setAutoMessage(greeting: Bool, _ message: LocalAgentAutoMessage?, quickReplyId: Int32?) -> String? {
        autoMessages.append("\(greeting ? "greeting" : "away") \(quickReplyId.map { "\($0)" } ?? "off") \(message?.recipients.joined(separator: "+") ?? "") \(message.map { greeting ? "\($0.inactivityDays)" : "\($0.schedule) \($0.onlyWhenOffline)" } ?? "")")
        return nil
    }

    func setBusinessIntro(title: String?, text: String?) -> String? {
        calls.append("intro \(title ?? "-") \(text ?? "-")")
        return nil
    }

    var links = [LocalAgentBusinessLink(url: "https://t.me/m/abc123", text: "Hi, I'd like to order", title: "Orders", views: 4)]

    func businessLinks() -> [LocalAgentBusinessLink]? {
        return links
    }

    func saveBusinessLink(url: String?, text: String, title: String?) -> Result<LocalAgentBusinessLink, LocalAgentActionError> {
        let link = LocalAgentBusinessLink(url: url ?? "https://t.me/m/new\(links.count)", text: text, title: title, views: 0)
        links.removeAll { $0.url == link.url }
        links.append(link)
        calls.append("link \(link.url) \(text) \(title ?? "-")")
        return .success(link)
    }

    var directMessages = LocalAgentDirectMessages(enabled: false, stars: 0)
    var posts = [LocalAgentSuggestedPost(id: 42, from: "Bob", text: "Review of our app", price: 500, currency: "Stars", publishAt: nil)]

    func directMessages(_ channel: LocalAgentChat) -> LocalAgentDirectMessages? {
        return channel.kind == .channel ? directMessages : nil
    }

    func setDirectMessages(_ channel: LocalAgentChat, enabled: Bool, stars: Int64) -> String? {
        directMessages = LocalAgentDirectMessages(enabled: enabled, stars: stars)
        calls.append("dm \(enabled) \(stars)")
        return nil
    }

    func suggestedPosts(_ channel: LocalAgentChat, limit: Int) -> [LocalAgentSuggestedPost]? {
        return directMessages.enabled ? Array(posts.prefix(limit)) : nil
    }

    func reviewSuggestedPost(_ id: Int32, in channel: LocalAgentChat, approve: Bool, comment: String?, publishAt: Int32?) -> String? {
        posts.removeAll { $0.id == id }
        calls.append("review \(id) \(approve) \(comment ?? "-")")
        return nil
    }

    func setPrivacy(_ key: String, audience: String) -> String? {
        calls.append("privacy \(key) \(audience)")
        return nil
    }

    func adminLog(_ chat: LocalAgentChat, query: String?, limit: Int) -> [[String: Any]]? {
        guard chat.kind == .group else {
            return nil
        }
        let events: [[String: Any]] = [["by": "Bob", "action": "deleted a message: “spam”"], ["by": "Carol", "action": "joined"]]
        return Array(events.filter { query == nil || ($0["action"] as? String)?.contains(query!) == true }.prefix(limit))
    }

    func setChatOptions(_ chat: LocalAgentChat, historyForNewMembers: Bool?, signatures: Bool?) -> String? {
        calls.append("options \(historyForNewMembers.map(String.init) ?? "-") \(signatures.map(String.init) ?? "-")")
        return nil
    }

    var openMiniApps = [LocalAgentMiniApp(id: 1, kind: "website", title: "Docs", url: "https://example.org/docs?token=abc#tgWebAppData=x", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: false), LocalAgentMiniApp(id: 2, kind: "mini_app", title: "Shop", url: "https://shop.example/app", bot: "shopbot", mainButton: "Pay $5", secondaryButton: nil, hasBackButton: true, hasSettings: false, isFront: true)]
    var miniAppLabel = "Next"

    func miniApps() -> [LocalAgentMiniApp]? {
        return openMiniApps
    }

    func runInMiniApp(_ id: Int, script: String, arguments: [String: Any], pageWorld: Bool) -> Result<Any?, LocalAgentActionError> {
        if script == LocalAgentMiniAppScript.label {
            return .success("{\"label\":\"\(miniAppLabel)\",\"role\":\"button\"}")
        }
        let kind = script == LocalAgentMiniAppScript.read ? "read" : script == LocalAgentMiniAppScript.click ? "click" : script == LocalAgentMiniAppScript.type ? "type" : script == LocalAgentMiniAppScript.scroll ? "scroll" : "script"
        calls.append("miniapp \(id) \(kind)\(pageWorld ? " page" : "")")
        return .success(kind == "script" ? "{\"answer\":42}" : "{\"title\":\"Shop\",\"page\":\"[1 button \\\"Next\\\"]\"}")
    }

    func pressInMiniApp(_ id: Int, control: String) -> Bool {
        calls.append("press \(id) \(control)")
        return true
    }

    func readMiniAppText(_ id: Int, limit: Int) -> String? {
        calls.append("miniapp \(id) text \(limit)")
        return "# Article\nFirst paragraph."
    }

    var folderLinkList = [LocalAgentFolderLink(title: "Work", link: "https://t.me/addlist/abc", chats: ["-100"], isRevoked: false)]

    func folders() -> [LocalAgentFolder]? {
        return [LocalAgentFolder(id: 4, title: "Work", emoji: nil, includes: [], chats: 3)]
    }

    func chats(inFolder id: Int32, limit: Int) -> [LocalAgentChat]? {
        return [LocalAgentChat(id: "5", title: "Alice", kind: .user, username: nil, unread: 0), LocalAgentChat(id: "-100", title: "Team", kind: .group, username: nil, unread: 0), LocalAgentChat(id: "-1001234", title: "News", kind: .channel, username: "news", unread: 0)]
    }

    func folderLinks(_ folder: LocalAgentFolder) -> [LocalAgentFolderLink]? {
        return folderLinkList
    }

    func shareFolder(_ folder: LocalAgentFolder, title: String, chats: [LocalAgentChat]) -> Result<LocalAgentFolderLink, LocalAgentActionError> {
        calls.append("share \(folder.id) \(title) \(chats.map(\.id).joined(separator: ","))")
        return .success(LocalAgentFolderLink(title: title, link: "https://t.me/addlist/new", chats: chats.map(\.id), isRevoked: false))
    }

    func revokeFolderLink(_ folder: LocalAgentFolder, link: String) -> String? {
        calls.append("revoke \(link)")
        return nil
    }

    func myStories(archive: Bool, limit: Int) -> (stories: [[String: Any]], total: Int)? {
        return ([["id": 3, "on_profile": !archive]], 1)
    }

    func setStoriesOnProfile(_ ids: [Int32], onProfile: Bool) -> String? {
        calls.append("profile \(ids.map(String.init).joined(separator: ",")) \(onProfile)")
        return nil
    }

    var chatLinks = [LocalAgentInviteLink(link: "https://t.me/+primary", isPermanent: true, joined: 40), LocalAgentInviteLink(link: "https://t.me/+abc", title: "Ads", usageLimit: 10, joined: 3)]
    var revokedLinks = [LocalAgentInviteLink(link: "https://t.me/+old", isRevoked: true, joined: 1)]

    func inviteLinks(_ chat: LocalAgentChat, revoked: Bool) -> (links: [LocalAgentInviteLink], total: Int)? {
        let links = revoked ? revokedLinks : chatLinks
        return (links, links.count)
    }

    func editInviteLink(_ chat: LocalAgentChat, link: String, title: String?, expireDate: Int32?, usageLimit: Int32?, approval: Bool?) -> Result<LocalAgentInviteLink, LocalAgentActionError> {
        calls.append("edit \(link) \(title ?? "-") \(expireDate.map { $0 == 0 ? "never" : "later" } ?? "-") \(usageLimit.map(String.init) ?? "-") \(approval.map(String.init) ?? "-")")
        return .success(LocalAgentInviteLink(link: link, title: title, needsApproval: approval ?? false))
    }

    func revokeInviteLink(_ chat: LocalAgentChat, link: String) -> Result<LocalAgentInviteLink?, LocalAgentActionError> {
        calls.append("revoke \(link)")
        return .success(link.hasSuffix("primary") ? LocalAgentInviteLink(link: "https://t.me/+fresh", isPermanent: true) : nil)
    }

    func deleteRevokedInviteLinks(_ chat: LocalAgentChat, link: String?) -> String? {
        calls.append("delete \(link ?? "all")")
        return nil
    }

    func inviteLinkJoins(_ chat: LocalAgentChat, link: String, limit: Int) -> [(user: LocalAgentChat, date: Int32)]? {
        return [(LocalAgentChat(id: "11", title: "Carol", kind: .user, username: nil, unread: 0), 1_700_000_000)]
    }

    func report(_ subject: LocalAgentReportSubject, option: Data?, comment: String?) -> Result<LocalAgentReportStep, LocalAgentActionError> {
        calls.append("report \(subject.describe) \(option.map { String(decoding: $0, as: UTF8.self) } ?? "-") \(comment ?? "-")")
        switch option.map({ String(decoding: $0, as: UTF8.self) }) {
        case .none:
            return .success(.options(title: "Report", options: [("Spam", Data("spam".utf8)), ("Other", Data("other".utf8))]))
        case "spam":
            return .success(.options(title: "Spam", options: [("Phishing", Data("phish".utf8)), ("Ads", Data("ads".utf8))]))
        case "other":
            return .success(.comment(optional: false, option: Data("note".utf8)))
        default:
            return .success(.reported)
        }
    }

    func liveLocations(in chat: LocalAgentChat) -> [LocalAgentLiveLocation]? {
        return [LocalAgentLiveLocation(person: LocalAgentChat(id: "5", title: "Alice", kind: .user, username: nil, unread: 0), messageId: 9, latitude: 52.5, longitude: 13.4, accuracy: 20, updated: 1_700_000_000, until: Int32.max)]
    }

    var forum = LocalAgentForumMode(isForum: false, tabs: false)

    func inactiveChats() -> [LocalAgentInactiveChat]? {
        return [LocalAgentInactiveChat(chat: LocalAgentChat(id: "-1001234", title: "News", kind: .channel, username: "news", unread: 0), lastActive: 1_600_000_000, members: 900), LocalAgentInactiveChat(chat: LocalAgentChat(id: "-100", title: "Team", kind: .group, username: nil, unread: 0), lastActive: 1_500_000_000, members: nil)]
    }

    func forumMode(_ chat: LocalAgentChat) -> LocalAgentForumMode? {
        return forum
    }

    func setForumMode(_ chat: LocalAgentChat, mode: LocalAgentForumMode) -> String? {
        forum = mode
        calls.append("forum \(mode.isForum) \(mode.tabs)")
        return nil
    }

    var settingValues: [String: Any] = ["power.saving": false, "calls.microphone": "default"]
    var translation: LocalAgentChatTranslation? = LocalAgentChatTranslation(from: "ru", to: "en", enabled: false, tone: "neutral", barHidden: false, premium: true)

    func appSettings() -> [LocalAgentAppSettingValue]? {
        return [LocalAgentAppSettingValue(key: "power.saving", group: "Power saving", title: "Power saving mode", value: settingValues["power.saving"]!, options: nil), LocalAgentAppSettingValue(key: "calls.microphone", group: "Calls", title: "Microphone", value: settingValues["calls.microphone"]!, options: ["default", "MacBook Microphone"])]
    }

    func setAppSettings(_ values: [String: Any]) -> String? {
        settingValues.merge(values) { $1 }
        calls.append("settings " + values.keys.sorted().map { "\($0)=\(values[$0]!)" }.joined(separator: " "))
        return nil
    }

    func chatTranslation(_ chat: LocalAgentChat) -> LocalAgentChatTranslation? {
        return chat.id == "5" ? nil : translation
    }

    func setChatTranslation(_ chat: LocalAgentChat, enabled: Bool?, to: String?, tone: String?, hideBar: Bool?) -> String? {
        calls.append("translation \(enabled.map(String.init) ?? "-") \(to ?? "-") \(tone ?? "-") \(hideBar.map(String.init) ?? "-")")
        if let current = translation {
            translation = LocalAgentChatTranslation(from: current.from, to: to ?? current.to, enabled: enabled ?? current.enabled, tone: tone ?? current.tone, barHidden: hideBar ?? current.barHidden, premium: current.premium)
        }
        return nil
    }

    var poll = ["Yes", "No"]

    func reschedule(_ ids: [Int32], in chat: LocalAgentChat, at date: Int32) -> String? {
        calls.append("reschedule \(ids.map(String.init).joined(separator: ","))")
        return nil
    }

    func pollOptions(_ id: Int32, in chat: LocalAgentChat) -> [String]? {
        return id == 50 ? poll : nil
    }

    func addPollOption(_ id: Int32, in chat: LocalAgentChat, text: String) -> String? {
        poll.append(text)
        return nil
    }

    func deletePollOption(_ id: Int32, in chat: LocalAgentChat, index: Int) -> String? {
        poll.remove(at: index)
        return nil
    }

    func saveMedia(_ id: Int32, in chat: LocalAgentChat, as kind: String, remove: Bool) -> String? {
        calls.append("save \(id) \(kind) \(remove)")
        return nil
    }

    func deleteMemberMessages(_ member: LocalAgentChat, in chat: LocalAgentChat) -> String? {
        calls.append("wipe \(member.id) \(chat.id)")
        return nil
    }

    func topicAction(_ topic: Int64, in chat: LocalAgentChat, action: String) -> String? {
        calls.append("topic \(topic) \(action)")
        return nil
    }

    func sendAsOptions(_ chat: LocalAgentChat) -> (current: String?, options: [(chat: LocalAgentChat, premium: Bool)])? {
        return ("1", [(LocalAgentChat(id: "1", title: "Me", kind: .user, username: nil, unread: 0), false), (LocalAgentChat(id: "-1001234", title: "News", kind: .channel, username: "news", unread: 0), false)])
    }

    func setSendAs(_ chat: LocalAgentChat, as identity: LocalAgentChat) -> String? {
        calls.append("sendas \(identity.id)")
        return nil
    }

    func nameColor(of chat: LocalAgentChat?) -> LocalAgentNameColor? {
        return LocalAgentNameColor(color: 5, profileColor: nil, nameOptions: (0...8).map { LocalAgentColorOption(id: Int32($0), colors: ["#FF0000"]) }, profileOptions: [LocalAgentColorOption(id: 2, colors: ["#00FF00"])])
    }

    func setNameColor(of chat: LocalAgentChat?, color: Int32, profileColor: Int32?) -> String? {
        calls.append("color \(chat?.id ?? "me") \(color) \(profileColor.map(String.init) ?? "none")")
        return nil
    }

    func affiliatePrograms(for owner: LocalAgentChat?, suggested: Bool, sort: String) -> [LocalAgentAffiliateProgram]? {
        calls.append("affiliates \(suggested) \(sort)")
        return suggested ? [LocalAgentAffiliateProgram(bot: bot, commissionPermille: 150, durationMonths: nil, dailyRevenuePerUser: 0.5)] : [LocalAgentAffiliateProgram(bot: bot, commissionPermille: 150, durationMonths: 12, link: "https://t.me/gif?start=_tgr_x", joined: 3, earned: 40)]
    }

    func joinAffiliateProgram(for owner: LocalAgentChat?, bot: LocalAgentChat) -> Result<LocalAgentAffiliateProgram, LocalAgentActionError> {
        calls.append("join \(bot.id)")
        return .success(LocalAgentAffiliateProgram(bot: bot, commissionPermille: 150, durationMonths: nil, link: "https://t.me/gif?start=_tgr_y"))
    }

    func leaveAffiliateProgram(for owner: LocalAgentChat?, link: String) -> String? {
        calls.append("leave \(link)")
        return nil
    }

    func storyAlbums() -> [(id: Int64, title: String, stories: [Int32])]? {
        return [(id: 11, title: "Trips", stories: [1, 2])]
    }

    func editStoryAlbum(_ operation: LocalAgentStoryAlbumEdit) -> Result<Int64, LocalAgentActionError> {
        calls.append("album \(operation)")
        return .success(12)
    }

    func mainProfileTab(of chat: LocalAgentChat?) -> String?? {
        return .some("posts")
    }

    func setMainProfileTab(of chat: LocalAgentChat?, tab: String) -> String? {
        calls.append("tab \(chat?.id ?? "me") \(tab)")
        return nil
    }

    func suggestBirthday(to chat: LocalAgentChat, day: Int32, month: Int32, year: Int32?) -> String? {
        calls.append("birthday \(chat.id) \(day).\(month).\(year.map(String.init) ?? "-")")
        return nil
    }

    func revenue(of chat: LocalAgentChat?, ton: Bool) -> [String: Any]?? {
        return ton ? .some(nil) : .some(["balance": 12.0])
    }

    func notificationSounds() -> [LocalAgentNotificationSound]? {
        return [LocalAgentNotificationSound(id: 99, title: "Ping", duration: 2)]
    }

    func useNotificationSound(_ id: Int64, in chat: LocalAgentChat) -> String? {
        calls.append("sound \(chat.id) \(id)")
        return nil
    }

    func uploadNotificationSound(_ file: LocalAgentFile) -> Result<LocalAgentNotificationSound, LocalAgentActionError> {
        calls.append("upload \(file.name) \(file.data.count)")
        return .success(LocalAgentNotificationSound(id: 100, title: file.name, duration: nil))
    }

    func setContactPhoto(_ chat: LocalAgentChat, file: LocalAgentFile?, mode: LocalAgentContactPhotoMode) -> String? {
        calls.append("contact photo \(chat.id) \(mode.rawValue) \(file?.name ?? "-")")
        return nil
    }

    func ownStickerSets() -> [LocalAgentOwnStickerSet]? {
        return [LocalAgentOwnStickerSet(title: "Cats", shortName: "cats_by_me", count: 3, emoji: false)]
    }

    func editStickerSet(_ edit: LocalAgentStickerSetEdit) -> Result<LocalAgentOwnStickerSet?, LocalAgentActionError> {
        switch edit {
        case let .create(title, shortName, emoji, sticker, emojis):
            calls.append("create \(title) \(shortName ?? "-") \(emoji) \(sticker.name) \(emojis.joined())")
            return .success(LocalAgentOwnStickerSet(title: title, shortName: shortName ?? "auto", count: 1, emoji: emoji))
        case let .add(shortName, sticker, emojis):
            calls.append("add \(shortName) \(sticker.name) \(emojis.joined())")
        case let .rename(shortName, title):
            calls.append("rename \(shortName) \(title)")
        case let .delete(shortName):
            calls.append("delete \(shortName)")
        }
        return .success(nil)
    }

    func checkChatImport(_ header: String, into chat: LocalAgentChat) -> Result<(kind: String, title: String?, warning: String?), LocalAgentActionError> {
        return header.hasPrefix("[") ? .success(("private", "Bob", nil)) : .success(("group", "Family", "Old messages keep their dates."))
    }

    func importChat(_ file: LocalAgentFile, into chat: LocalAgentChat) -> String? {
        calls.append("import \(chat.id) \(file.name) \(file.data.count)")
        return nil
    }

    func networkUsage() -> LocalAgentNetworkUsage? {
        return LocalAgentNetworkUsage(categories: ["photos": (2_000_000, 1_000), "calls": (500, 700)], since: 1_700_000_000)
    }

    func resetNetworkUsage() -> String? {
        calls.append("network reset")
        return nil
    }

    func ownedBots() -> [LocalAgentOwnedBot]? {
        return [LocalAgentOwnedBot(chat: LocalAgentChat(id: "77", title: "Gram Helper", kind: .bot, username: "gram_helper_bot", unread: 0), about: "Helps with Gram")]
    }

    func editBot(_ bot: LocalAgentChat, _ edit: LocalAgentBotEdit) -> String? {
        calls.append("bot \(bot.id) \(edit)".replacingOccurrences(of: "LocalAgent.", with: ""))
        return nil
    }

    func communities() -> [LocalAgentChat]? {
        return [LocalAgentChat(id: "-1009", title: "Makers", kind: .group, username: nil, unread: 0)]
    }

    func communityChats(_ community: LocalAgentChat) -> [(chat: LocalAgentChat, visible: Bool?)]? {
        return [(chat: LocalAgentChat(id: "-100", title: "Team", kind: .group, username: nil, unread: 0), visible: true)]
    }

    func editCommunity(_ edit: LocalAgentCommunityEdit) -> Result<LocalAgentChat?, LocalAgentActionError> {
        calls.append("community \(edit)".replacingOccurrences(of: "LocalAgent.", with: ""))
        return .success(nil)
    }

    var macLocationResult: LocalAgentMacLocationResult = .found(LocalAgentMacLocation(latitude: 51.5, longitude: -0.12, accuracy: 35))

    func macLocation() -> LocalAgentMacLocationResult {
        calls.append("mac location")
        return macLocationResult
    }

    var personalChannel: String? = nil

    func profileMusic() -> LocalAgentProfileMusic? {
        return LocalAgentProfileMusic(top: "Queen – Bohemian Rhapsody", count: 3)
    }

    func setProfileMusic(chat: LocalAgentChat, messageId: Int32, remove: Bool) -> Result<String, LocalAgentActionError> {
        calls.append("music \(remove ? "remove" : "add") \(chat.id) \(messageId)")
        return .success("Queen – Bohemian Rhapsody")
    }

    func personalChannels() -> LocalAgentPersonalChannels? {
        return LocalAgentPersonalChannels(current: personalChannel, channels: [(LocalAgentChat(id: "-1001", title: "Gram News", kind: .channel, username: "gramnews", unread: 0), 1200)])
    }

    func setPersonalChannel(_ channel: LocalAgentChat?) -> String? {
        personalChannel = channel?.id
        calls.append("personal \(channel?.id ?? "none")")
        return nil
    }

    func qrCode(_ link: String) -> Data? {
        calls.append("qr \(link)")
        return Data([0x89, 0x50, 0x4E, 0x47])
    }

    func followLiveLocation(in chat: LocalAgentChat, until: Date?) -> String? {
        calls.append("follow \(chat.id) \(until == nil ? "forever" : "until")")
        return nil
    }

    func startLiveLocation(latitude: Double, longitude: Double, seconds: Int32, in chat: LocalAgentChat) -> String? {
        calls.append("live \(chat.id) \(latitude),\(longitude) \(seconds)")
        return nil
    }

    func updateLiveLocation(in chat: LocalAgentChat, latitude: Double?, longitude: Double?, stop: Bool) -> String? {
        calls.append(stop ? "live stop \(chat.id)" : "live move \(chat.id) \(latitude!),\(longitude!)")
        return nil
    }

    func dismissChatBar(_ chat: LocalAgentChat) -> String? {
        calls.append("bar \(chat.id)")
        return nil
    }

    var chatSettingValues: [String: Any] = ["notify_previews": "default", "protect_content": false, "reactions": "all", "join_requests": false]

    func chatSettings(_ chat: LocalAgentChat) -> [String: Any]? {
        return chat.id == "5" ? ["notify_previews": "default", "protect_content": false] : chatSettingValues
    }

    func setChatSetting(_ chat: LocalAgentChat, key: String, value: Any) -> String? {
        chatSettingValues[key] = value
        calls.append("chatset \(key)=\(LocalAgentChatSetting.shown(value))")
        return nil
    }

    func convertToSupergroup(_ chat: LocalAgentChat) -> Result<LocalAgentChat, LocalAgentActionError> {
        calls.append("convert \(chat.id)")
        return .success(LocalAgentChat(id: "-1009", title: chat.title, kind: .group, username: nil, unread: 0))
    }

    func startVoiceChat(_ chat: LocalAgentChat, title: String?, liveStream: Bool, scheduleAt: Int32?) -> String? {
        calls.append("voice \(chat.id) \(liveStream) \(scheduleAt != nil)")
        return nil
    }

    var cache = LocalAgentCacheSettings(keepMedia: ["private": Int32.max, "groups": 7 * 24 * 60 * 60, "channels": 24 * 60 * 60, "stories": Int32.max], limitGigabytes: 16)
    var downloads: [String: Any] = ["enabled": true]

    func storageUsage(chat: LocalAgentChat?) -> LocalAgentStorageUsage? {
        if chat != nil {
            return LocalAgentStorageUsage(categories: ["videos": 2_000_000], chats: [], freeSpace: 0)
        }
        let chats = [(LocalAgentChat(id: "5", title: "Alice", kind: .user, username: nil, unread: 0), Int64(1_000)), (LocalAgentChat(id: "-1001234", title: "News", kind: .channel, username: "news", unread: 0), Int64(9_000_000))]
        return LocalAgentStorageUsage(categories: ["photos": 3_000_000, "videos": 6_001_000, "stickers": 0], chats: chats.map { (chat: $0.0, size: $0.1) }, freeSpace: 50_000_000_000)
    }

    func clearCache(categories: [String], chat: LocalAgentChat?) -> String? {
        calls.append("clear \(categories.joined(separator: ",")) \(chat?.id ?? "all")")
        return nil
    }

    func cacheSettings() -> LocalAgentCacheSettings? {
        return cache
    }

    func setCacheSettings(_ settings: LocalAgentCacheSettings) -> String? {
        cache = settings
        calls.append("cache")
        return nil
    }

    func autoDownload() -> [String: Any]? {
        return downloads
    }

    func setAutoDownload(enabled: Bool?, rules: [LocalAgentAutoDownloadRule]) -> String? {
        if let enabled {
            downloads["enabled"] = enabled
        }
        calls.append("download \(enabled.map(String.init) ?? "-") " + rules.map { "\($0.media):\($0.privateChats.map(String.init) ?? "-"),\($0.groups.map(String.init) ?? "-"),\($0.channels.map(String.init) ?? "-"),\($0.maxMegabytes.map(String.init) ?? "-")" }.joined(separator: " "))
        return nil
    }

    var boosts: [LocalAgentBoost]? = nil
    var joinRequests = [LocalAgentJoinRequest(user: LocalAgentChat(id: "11", title: "Carol", kind: .user, username: nil, unread: 0), date: 1_700_000_000, about: "Friend of Bob"), LocalAgentJoinRequest(user: LocalAgentChat(id: "12", title: "Dan", kind: .user, username: "dan", unread: 0), date: 1_700_000_100, about: nil)]

    func joinRequests(_ chat: LocalAgentChat, query: String?, limit: Int) -> (requests: [LocalAgentJoinRequest], total: Int)? {
        guard chat.kind == .group else {
            return nil
        }
        let matching = joinRequests.filter { query == nil || $0.user.title.localizedCaseInsensitiveContains(query!) }
        return (Array(matching.prefix(limit)), matching.count)
    }

    func reviewJoinRequests(_ chat: LocalAgentChat, userId: String?, approve: Bool) -> String? {
        calls.append("join \(userId ?? "all") \(approve)")
        joinRequests.removeAll { userId == nil || $0.user.id == userId }
        return nil
    }

    func myBoosts() -> [LocalAgentBoost]? {
        return boosts
    }

    func giveBoosts(_ slots: [Int32], to chat: LocalAgentChat) -> String? {
        boosts = boosts?.map { slots.contains($0.slot) ? LocalAgentBoost(slot: $0.slot, chat: chat, expires: $0.expires, cooldownUntil: Int32.max) : $0 }
        calls.append("boost \(chat.id) \(slots.map(String.init).joined(separator: ","))")
        return nil
    }

    func deleteBusinessLink(url: String) -> Bool {
        links.removeAll { $0.url == url }
        calls.append("unlink \(url)")
        return true
    }

    func sendQuickReply(_ reply: LocalAgentQuickReply, to chat: LocalAgentChat) -> Bool {
        calls.append("quick \(reply.id) \(chat.title)")
        return true
    }

    func startBot(_ bot: LocalAgentChat, payload: String?) -> Bool {
        calls.append("start \(bot.title) \(payload ?? "-")")
        return true
    }

    func setAppAppearance(mode: String?, fontSize: Int?, bubbles: Bool?) -> String? {
        calls.append("appearance \(mode ?? "-") \(fontSize.map(String.init) ?? "-") \(bubbles.map { "\($0)" } ?? "-")")
        if let mode {
            appearance["mode"] = mode
        }
        return nil
    }

    func wallpapers() -> [[String: Any]]? {
        return [["slug": "abc"]]
    }

    func setChatWallpaper(_ chat: LocalAgentChat, slug: String?, colors: [UInt32], forBoth: Bool) -> String? {
        calls.append("wallpaper \(chat.title) \(slug ?? "-") \(colors) \(forBoth)")
        return nil
    }

    func boostStatus(_ chat: LocalAgentChat) -> [String: Any]? {
        calls.append("boosts \(chat.title)")
        return ["level": 1]
    }

    func chatStats(_ chat: LocalAgentChat) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("stats \(chat.title)")
        return .success(["kind": "channel"])
    }

    func recentCalls(missed: Bool, limit: Int) -> [[String: Any]]? {
        calls.append("calls \(missed) \(limit)")
        return [["name": "Alice", "result": "missed"]]
    }

    func voiceChat(_ chat: LocalAgentChat) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("voice \(chat.title)")
        return .success(["active": false])
    }

    func joinVoiceChat(_ chat: LocalAgentChat) -> String? {
        calls.append("join voice \(chat.title)")
        return nil
    }

    func messageStats(_ messageId: Int32, in chat: LocalAgentChat) -> Result<[String: Any], LocalAgentActionError> {
        calls.append("post stats \(chat.title) \(messageId)")
        return .success(["views": 1])
    }

    func deleteStory(_ id: Int32) -> String? {
        calls.append("delete story \(id)")
        return nil
    }

    func reactions(_ messageId: Int32, in chat: LocalAgentChat, limit: Int) -> Result<[String: Any], LocalAgentActionError> {
        return .success(["total": 2, "people": [["name": "Alice", "reaction": "👍"]].prefix(limit).map { $0 }])
    }

    func unpinAll(in chat: LocalAgentChat, topic: Int64?) -> String? {
        calls.append("unpin all \(chat.id) \(topic.map(String.init) ?? "-")")
        return nil
    }

    func botCommands(_ bot: LocalAgentChat) -> [(command: String, description: String)]? {
        return [(command: "search", description: "Find a GIF")]
    }

    func setPhoto(_ file: LocalAgentFile, for chat: LocalAgentChat?) -> String? {
        calls.append("photo \(chat?.id ?? "me") \(file.name) \(file.data.count)")
        return nil
    }
}

final class LocalAgentEngineActionTests: LocalAgentTestCase {
    private var environment: EngineEnvironment!
    private var dispatcher: LocalAgentActionDispatcher!

    override func setUp() {
        environment = EngineEnvironment()
        dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
    }

    func testCatalogLoadsEveryTool() {
        XCTAssertGreaterThanOrEqual(LocalAgentCatalog.tools.count, 60)
        XCTAssertEqual(Set(LocalAgentCatalog.tools.map { $0.name }).count, LocalAgentCatalog.tools.count)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["send_message"], .confirm)
        XCTAssertEqual(LocalAgentPermissions.defaultActions["read_messages"], .allow)
    }

    func testEveryCatalogToolHasADispatcherCase() {
        let full = LocalAgentPermissions(fullAccess: true)
        for tool in LocalAgentCatalog.tools {
            let result = dispatcher.perform(action: tool.name, params: [:], permissions: full)
            if case let .failure(error) = result {
                XCTAssertNotEqual(error, .notAllowed(tool.name), tool.name)
            }
        }
        XCTAssertEqual(dispatcher.perform(action: "no_such_tool", params: [:], permissions: full).failureValue, .notAllowed("no_such_tool"))
    }

    func testParseLinks() {
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("https://t.me/durov/42"), LocalAgentLink(target: .username("durov"), messageId: 42, topic: nil))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("t.me/c/1234/5/77"), LocalAgentLink(target: .channel(1234), messageId: 77, topic: 5))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("https://t.me/+AbCdEf"), LocalAgentLink(target: .invite("AbCdEf"), messageId: nil, topic: nil))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("https://t.me/joinchat/XyZ"), LocalAgentLink(target: .invite("XyZ"), messageId: nil, topic: nil))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("@team"), LocalAgentLink(target: .username("team"), messageId: nil, topic: nil))
        XCTAssertNil(LocalAgentActionDispatcher.parseLink("https://example.com/durov"))
        XCTAssertNil(LocalAgentActionDispatcher.parseLink("https://t.me/+12345"))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("https://t.me/addstickers/Animals"), LocalAgentLink(target: .stickerSet("Animals", emoji: false), messageId: nil, topic: nil))
        XCTAssertEqual(LocalAgentActionDispatcher.parseLink("t.me/addemoji/Hearts_by_x"), LocalAgentLink(target: .stickerSet("Hearts_by_x", emoji: true), messageId: nil, topic: nil))
        XCTAssertNil(LocalAgentActionDispatcher.parseLink("t.me/addstickers/"))
        XCTAssertEqual(LocalAgentActionDispatcher.appLinkUsername("t.me/storebot"), "storebot")
        XCTAssertNil(LocalAgentActionDispatcher.appLinkUsername("https://t.me/share/url?url=x"))
        XCTAssertNil(LocalAgentActionDispatcher.appLinkUsername("tg://settings"))
    }

    func testResolveLinkExplainsMissingMessagesAndStickerSets() throws {
        let missing = try XCTUnwrap(dispatcher.perform(action: "resolve_link", params: ["link": "https://t.me/team/999"]).get() as? [String: Any])
        XCTAssertTrue(missing["message"] is NSNull)
        XCTAssertTrue((missing["message_error"] as? String)?.contains("999") == true)
        let found = try XCTUnwrap(dispatcher.perform(action: "resolve_link", params: ["link": "https://t.me/team/12"]).get() as? [String: Any])
        XCTAssertEqual((found["message"] as? [String: Any])?["id"] as? Int, 12)
        XCTAssertNil(found["message_error"])
        let set = try XCTUnwrap(dispatcher.perform(action: "resolve_link", params: ["link": "t.me/addstickers/Animals"]).get() as? [String: Any])
        XCTAssertEqual((set["sticker_set"] as? [String: Any])?["name"] as? String, "Animals")
        XCTAssertNotNil(dispatcher.perform(action: "read_messages", params: ["chat": "t.me/addstickers/Animals"]).failureValue)
    }

    func testUsernameLinksNeverFallBackToAnotherChat() {
        environment.titleFallback["@Private"] = environment.channel
        guard case let .failed(message) = dispatcher.perform(action: "resolve_link", params: ["link": "https://t.me/Private/5"]).failureValue else {
            return XCTFail("a link must name the exact username")
        }
        XCTAssertTrue(message.contains("@Private"))
    }

    func testResolveLinkReturnsMessageAndPrivateChannel() throws {
        let object = try XCTUnwrap(dispatcher.perform(action: "resolve_link", params: ["link": "https://t.me/c/1234/12"]).get() as? [String: Any])
        XCTAssertEqual((object["message"] as? [String: Any])?["id"] as? Int, 12)
        let invite = try XCTUnwrap(dispatcher.perform(action: "resolve_link", params: ["link": "t.me/+hash"]).get() as? [String: Any])
        XCTAssertEqual(invite["title"] as? String, "Invite hash")
    }

    func testChatParameterAcceptsLinks() throws {
        let object = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "https://t.me/team", "limit": 2]).get() as? [String: Any])
        XCTAssertEqual((object["chat"] as? [String: Any])?["id"] as? String, "-100")
    }

    func testJoinChatByInviteAsksFirst() {
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "join_chat", params: ["chat": "https://t.me/+secret"]).failureValue, .declined)
        environment.approve = true
        XCTAssertNotNil(try? dispatcher.perform(action: "join_chat", params: ["chat": "https://t.me/+secret"]).get())
        XCTAssertEqual(environment.calls, ["join invite secret"])
    }

    func testMessageContextAndGetMessages() throws {
        let context = try XCTUnwrap(dispatcher.perform(action: "message_context", params: ["chat": "5", "message_id": 10, "around": 2]).get() as? [String: Any])
        XCTAssertEqual((context["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }, [8, 9, 10, 11, 12])
        let fetched = try XCTUnwrap(dispatcher.perform(action: "get_messages", params: ["chat": "5", "message_ids": [3, 4]]).get() as? [String: Any])
        XCTAssertEqual((fetched["messages"] as? [[String: Any]])?.count, 2)
        XCTAssertNil(fetched["not_found"])
        let partial = try XCTUnwrap(dispatcher.perform(action: "get_messages", params: ["chat": "5", "message_ids": [3, 999]]).get() as? [String: Any])
        XCTAssertEqual((partial["messages"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(partial["not_found"] as? [Int], [999])
        guard case let .failed(message) = dispatcher.perform(action: "get_messages", params: ["chat": "5", "message_ids": [999]]).failureValue else {
            return XCTFail("a message that isn't there is an error")
        }
        XCTAssertTrue(message.contains("999"))
    }

    func testTranslateTextAndMessages() throws {
        let text = try XCTUnwrap(dispatcher.perform(action: "translate", params: ["text": "hola", "to": "en"]).get() as? [String: Any])
        XCTAssertEqual(text["text"] as? String, "en: hola")
        let messages = try XCTUnwrap(dispatcher.perform(action: "translate", params: ["chat": "5", "message_ids": [1], "to": "de"]).get() as? [String: Any])
        XCTAssertEqual((messages["messages"] as? [[String: Any]])?.first?["text"] as? String, "de: message 1")
        XCTAssertNotNil(dispatcher.perform(action: "translate", params: ["text": "x"]).failureValue)
    }

    func testSendPollValidatesAndConfirms() throws {
        XCTAssertNotNil(dispatcher.perform(action: "send_poll", params: ["chat": "me", "question": "Q", "options": ["only"]]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "send_poll", params: ["chat": "me", "question": "Q", "options": ["a", "b"], "correct": 5]).failureValue)
        _ = try dispatcher.perform(action: "send_poll", params: ["chat": "me", "question": "Q", "options": ["a", "b"], "correct": 1]).get()
        XCTAssertEqual(environment.sentPoll, LocalAgentPoll(question: "Q", options: ["a", "b"], multiple: false, anonymous: true, correct: 1))
        XCTAssertEqual(environment.confirmations.count, 1)
    }

    func testSendFileDecodesDataAndPicksKind() throws {
        XCTAssertNotNil(dispatcher.perform(action: "send_file", params: ["chat": "me", "path": "/x"]).failureValue)
        _ = try dispatcher.perform(action: "send_file", params: ["chat": "me", "path": "/home/hermes/a/../photo.png", "data": Data("png".utf8).base64EncodedString()]).get()
        XCTAssertEqual(environment.sentFile, LocalAgentFile(name: "photo.png", data: Data("png".utf8), kind: .photo))
        XCTAssertEqual(environment.confirmations.last?.preview, AIAssistantRecord.IncomingFile(name: "photo.png", mimeType: "image/png", data: Data("png".utf8)), "the user sees the exact file before it's sent")
        _ = try dispatcher.perform(action: "send_file", params: ["chat": "me", "name": "note.ogg", "as": "voice", "data": Data("o".utf8).base64EncodedString()]).get()
        XCTAssertEqual(environment.sentFile?.kind, .voice)
    }

    func testSendsToChatsTheUserCantPostInAreRefusedBeforeSending() throws {
        environment.readOnly = [environment.channel.id]
        let data = Data("png".utf8).base64EncodedString()
        XCTAssertEqual(dispatcher.perform(action: "send_file", params: ["chat": "-1001234", "name": "a.png", "data": data]).failureValue?.text, "can't post in Private")
        XCTAssertEqual(dispatcher.perform(action: "send_file", params: ["chat": NSNumber(value: -1001234), "name": "a.png", "data": data]).failureValue?.text, "can't post in Private")
        XCTAssertNotNil(dispatcher.perform(action: "forward_messages", params: ["from_chat": "me", "to_chat": "-1001234", "message_ids": [1]]).failureValue)
        XCTAssertNil(environment.sentFile)
        XCTAssertTrue(environment.confirmations.isEmpty)
        _ = try dispatcher.perform(action: "send_file", params: ["chat": "me", "name": "a.png", "data": data]).get()
        XCTAssertNotNil(environment.sentFile)
    }

    func testDownloadMediaReturnsBase64() throws {
        let object = try XCTUnwrap(dispatcher.perform(action: "download_media", params: ["chat": "5", "message_id": 3]).get() as? [String: Any])
        XCTAssertEqual((object["data"] as? LocalAgentPayload)?.data(), Data("hi".utf8))
        XCTAssertEqual(object["name"] as? String, "a.txt")
    }

    func testAddMembersRejectsNonPeople() throws {
        XCTAssertNotNil(dispatcher.perform(action: "add_members", params: ["chat": "-100", "users": ["-100"]]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "add_members", params: ["chat": "5", "users": ["@alice"]]).failureValue)
        _ = try dispatcher.perform(action: "add_members", params: ["chat": "-100", "users": ["@alice"]]).get()
        XCTAssertEqual(environment.calls, ["add [\"5\"] to -100"])
    }

    func testClearHistoryAlwaysConfirmsUnderRules() {
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "clear_history", params: ["chat": "5"]).failureValue, .declined)
        XCTAssertTrue(environment.calls.isEmpty)
    }

    func testDeleteChatTopicsAndStars() throws {
        XCTAssertNotNil(dispatcher.perform(action: "delete_chat", params: ["chat": "me"]).failureValue)
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "delete_chat", params: ["chat": "-100"]).failureValue, .declined)
        environment.approve = true
        _ = try dispatcher.perform(action: "delete_chat", params: ["chat": "-100", "for_everyone": true]).get()
        let topic = try XCTUnwrap(dispatcher.perform(action: "create_topic", params: ["chat": "-100", "title": "Plans"]).get() as? [String: Any])
        XCTAssertEqual(topic["topic"] as? Int, 77)
        XCTAssertNotNil(dispatcher.perform(action: "create_topic", params: ["chat": "5", "title": "x"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "edit_topic", params: ["chat": "-100", "topic": 77]).failureValue)
        _ = try dispatcher.perform(action: "edit_topic", params: ["chat": "-100", "topic": 77, "closed": true]).get()
        XCTAssertEqual(environment.calls, ["delete -100 true", "topic Plans", "edit topic 77 - true"])
        let stars = try XCTUnwrap(dispatcher.perform(action: "stars_balance", params: [:]).get() as? [String: Any])
        XCTAssertEqual(stars["stars"] as? Int, 42)
    }

    func testModerationActionsValidateAndConfirm() throws {
        XCTAssertEqual(dispatcher.perform(action: "set_admin", params: ["chat": "-100", "user": "@alice", "rights": ["fly"]]).failureValue, .invalid("unknown right fly; use \(LocalAgentActionDispatcher.adminRights.joined(separator: ", "))"))
        XCTAssertNotNil(dispatcher.perform(action: "set_admin", params: ["chat": "5", "user": "@alice"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_admin", params: ["chat": "-100", "user": "-100"]).failureValue)
        _ = try dispatcher.perform(action: "set_admin", params: ["chat": "-100", "user": "@alice", "rights": ["pin_messages", "ban_users"], "rank": "Mod"]).get()
        _ = try dispatcher.perform(action: "set_admin", params: ["chat": "-100", "user": "@alice", "remove": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "restrict_member", params: ["chat": "-100", "user": "@alice"]).failureValue)
        _ = try dispatcher.perform(action: "restrict_member", params: ["chat": "-100", "user": "@alice", "deny": ["send_text"], "hours": 2]).get()
        _ = try dispatcher.perform(action: "restrict_member", params: ["chat": "-100", "user": "@alice", "ban": true]).get()
        _ = try dispatcher.perform(action: "restrict_member", params: ["chat": "-100", "user": "@alice", "unrestrict": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "chat_permissions", params: ["chat": "-100", "slow_mode_seconds": 7]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "chat_permissions", params: ["chat": "-100", "deny": ["read"]]).failureValue)
        _ = try dispatcher.perform(action: "chat_permissions", params: ["chat": "-100", "deny": ["send_media"], "slow_mode_seconds": 30]).get()
        _ = try dispatcher.perform(action: "chat_permissions", params: ["chat": "-100", "deny": []]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_username", params: ["username": "ab"]).failureValue)
        _ = try dispatcher.perform(action: "set_username", params: ["username": "@new_name"]).get()
        _ = try dispatcher.perform(action: "set_username", params: ["chat": "-100", "username": ""]).get()
        XCTAssertEqual(environment.calls, ["admin 5 in -100: ban_users,pin_messages Mod", "admin 5 in -100:  -", "restrict 5 in -100: send_text until", "restrict 5 in -100: read forever", "restrict 5 in -100:  forever", "permissions -100: send_media 30", "permissions -100:  -", "username me new_name", "username -100 -"])
        XCTAssertEqual(environment.confirmations.count, 9)
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "restrict_member", params: ["chat": "-100", "user": "@alice", "ban": true]).failureValue, .declined)
        XCTAssertEqual(environment.calls.count, 9)
    }

    func testScheduledMessagesUnreadMarksAndAutoDelete() throws {
        let scheduled = try XCTUnwrap(dispatcher.perform(action: "scheduled_messages", params: ["chat": "me"]).get() as? [String: Any])
        let first = try XCTUnwrap((scheduled["scheduled"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["text"] as? String, "Call Anna")
        XCTAssertEqual(first["send_at"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertNotNil(dispatcher.perform(action: "manage_scheduled", params: ["chat": "me", "message_ids": [2], "action": "edit"]).failureValue)
        _ = try dispatcher.perform(action: "manage_scheduled", params: ["chat": "me", "message_ids": [2], "action": "send_now"]).get()
        _ = try dispatcher.perform(action: "manage_scheduled", params: ["chat": "5", "message_ids": [3, 4], "action": "cancel"]).get()
        _ = try dispatcher.perform(action: "mark_unread", params: ["chat": "@alice"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "auto_delete", params: ["chat": "-100", "seconds": -1]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "auto_delete", params: ["chat": "-100"]).failureValue)
        _ = try dispatcher.perform(action: "auto_delete", params: ["chat": "-100", "seconds": 604_800]).get()
        XCTAssertEqual(environment.calls, ["scheduled 9 [2] now", "scheduled 5 [3, 4] cancel", "unread 5", "auto-delete -100 604800"])
        XCTAssertTrue(environment.confirmations.contains { $0.text.contains("after 1 week") })
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "manage_scheduled", params: ["chat": "me", "message_ids": [2], "action": "cancel"]).failureValue, .declined)
    }

    func testSetPhotoForProfileAndAdministeredChats() throws {
        let image = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        XCTAssertNotNil(dispatcher.perform(action: "set_photo", params: ["path": "/w/a.png"]).failureValue, "no data")
        XCTAssertNotNil(dispatcher.perform(action: "set_photo", params: ["path": "/w/a.pdf", "data": image]).failureValue, "not an image")
        XCTAssertNotNil(dispatcher.perform(action: "set_photo", params: ["path": "/w/a.png", "data": image, "chat": "5"]).failureValue, "a private chat has no photo to change")
        _ = try dispatcher.perform(action: "set_photo", params: ["path": "/w/a.png", "data": image]).get()
        _ = try dispatcher.perform(action: "set_photo", params: ["path": "/w/team.jpg", "data": image, "chat": "-100"]).get()
        XCTAssertEqual(environment.calls, ["photo me a.png 4", "photo -100 team.jpg 4"])
    }

    func testNotificationSettingsValidateScope() throws {
        XCTAssertNotNil(try dispatcher.perform(action: "notification_settings", params: [:]).get() as? [String: Any])
        XCTAssertNotNil(dispatcher.perform(action: "set_notifications", params: ["scope": "bots", "enabled": false]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_notifications", params: ["scope": "groups"]).failureValue)
        XCTAssertTrue("\(dispatcher.perform(action: "set_notifications", params: ["chat": "-1001234", "previews": false]).failureValue!)".contains("chat_settings"))
        _ = try dispatcher.perform(action: "set_notifications", params: ["scope": "groups", "enabled": false]).get()
        _ = try dispatcher.perform(action: "set_notifications", params: ["contacts_joined": false]).get()
        XCTAssertEqual(environment.calls, ["notifications groups false - -", "notifications - - - false"])
    }

    func testStickerSetsAcceptNamesAndLinks() throws {
        XCTAssertEqual(LocalAgentActionDispatcher.stickerSetName("https://t.me/addstickers/Cats_by_Bot"), "Cats_by_Bot")
        XCTAssertEqual(LocalAgentActionDispatcher.stickerSetName("t.me/addemoji/Emo"), "Emo")
        XCTAssertNil(LocalAgentActionDispatcher.stickerSetName("bad name!"))
        let sets = try XCTUnwrap(dispatcher.perform(action: "sticker_sets", params: ["emoji": true]).get() as? [String: Any])
        XCTAssertEqual((sets["sets"] as? [[String: Any]])?.first?["name"] as? String, "emo")
        _ = try dispatcher.perform(action: "add_sticker_set", params: ["name": "https://t.me/addstickers/Cats"]).get()
        _ = try dispatcher.perform(action: "remove_sticker_set", params: ["name": "Cats", "archive": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "remove_sticker_set", params: [:]).failureValue)
        XCTAssertEqual(environment.calls, ["add set Cats", "remove set Cats true"])
    }

    func testEmojiStatusSetsFromASetOrIdAndClears() throws {
        _ = try dispatcher.perform(action: "set_emoji_status", params: ["set": "https://t.me/addemoji/Fire", "emoji": "🔥", "hours": 1]).get()
        _ = try dispatcher.perform(action: "set_emoji_status", params: ["id": "5368324170671202286"]).get()
        _ = try dispatcher.perform(action: "set_emoji_status", params: ["clear": true, "id": "1"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_emoji_status", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_emoji_status", params: ["set": "bad name!"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_emoji_status", params: ["set": "Fire", "hours": 0]).failureValue)
        XCTAssertEqual(environment.calls, ["status Fire 🔥 - 1", "status - - 5368324170671202286 -", "status - - - -"])
    }

    func testChatThemesWallpapersAndBoosts() throws {
        XCTAssertEqual(LocalAgentActionDispatcher.wallpaperSlug("https://t.me/bg/Ab-c_1?mode=blur"), "Ab-c_1")
        XCTAssertEqual(LocalAgentActionDispatcher.colors("#FF0000, 00ff00"), [0xFF0000, 0x00FF00])
        XCTAssertNil(LocalAgentActionDispatcher.colors("red"))
        XCTAssertNil(LocalAgentActionDispatcher.colors("#000000,#000000,#000000,#000000,#000000"))
        _ = try dispatcher.perform(action: "chat_themes", params: [:]).get()
        _ = try dispatcher.perform(action: "chat_themes", params: ["chat": "5"]).get()
        _ = try dispatcher.perform(action: "set_chat_theme", params: ["chat": "5", "emoji": "🏠"]).get()
        _ = try dispatcher.perform(action: "set_chat_theme", params: ["chat": "5", "clear": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_chat_theme", params: ["chat": "5"]).failureValue)
        _ = try dispatcher.perform(action: "set_chat_wallpaper", params: ["chat": "5", "slug": "t.me/bg/abc"]).get()
        _ = try dispatcher.perform(action: "set_chat_wallpaper", params: ["chat": "5", "colors": "#000001,#000002", "for_both": true]).get()
        _ = try dispatcher.perform(action: "set_chat_wallpaper", params: ["chat": "5", "clear": true, "slug": "abc"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_chat_wallpaper", params: ["chat": "5"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_chat_wallpaper", params: ["chat": "5", "colors": "blue"]).failureValue)
        let wallpapers = try XCTUnwrap(dispatcher.perform(action: "wallpapers", params: [:]).get() as? [String: Any])
        XCTAssertEqual(wallpapers["count"] as? Int, 1)
        XCTAssertEqual(LocalAgentActionDispatcher.uniqueWallpapers([["slug": "a", "dark": false], ["slug": "b"], ["slug": "a", "dark": true], ["title": "x"]]).map { $0["slug"] as? String }, ["a", "b", nil])
        _ = try dispatcher.perform(action: "boost_status", params: ["chat": "5"]).get()
        _ = try dispatcher.perform(action: "chat_stats", params: ["chat": "5"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "chat_stats", params: [:]).failureValue)
        XCTAssertEqual(environment.calls, ["themes -", "themes Alice", "theme Alice 🏠", "theme Alice -", "wallpaper Alice abc [] false", "wallpaper Alice - [1, 2] true", "wallpaper Alice - [] false", "boosts Alice", "stats Alice"])
    }

    func testBirthday() throws {
        XCTAssertNil(LocalAgentActionDispatcher.birthday("02-30"))
        XCTAssertNil(LocalAgentActionDispatcher.birthday("1850-01-01"))
        XCTAssertNil(LocalAgentActionDispatcher.birthday("April 23"))
        _ = try dispatcher.perform(action: "update_profile", params: ["birthday": "1990-04-23"]).get()
        _ = try dispatcher.perform(action: "update_profile", params: ["birthday": "12-31"]).get()
        _ = try dispatcher.perform(action: "update_profile", params: ["birthday": ""]).get()
        XCTAssertNotNil(dispatcher.perform(action: "update_profile", params: ["birthday": "13-01"]).failureValue)
        XCTAssertEqual(environment.calls, ["birthday 23.4.1990", "birthday 31.12.-", "birthday removed"])
    }

    func testAppAppearance() throws {
        let current = try XCTUnwrap(dispatcher.perform(action: "app_appearance", params: [:]).get() as? [String: Any])
        XCTAssertEqual(current["mode"] as? String, "day")
        let changed = try XCTUnwrap(dispatcher.perform(action: "set_app_appearance", params: ["mode": "Night", "font_size": 15]).get() as? [String: Any])
        XCTAssertEqual(changed["mode"] as? String, "night")
        _ = try dispatcher.perform(action: "set_app_appearance", params: ["bubbles": false]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_app_appearance", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_appearance", params: ["mode": "sepia"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_appearance", params: ["font_size": 30]).failureValue)
        XCTAssertEqual(environment.calls, ["appearance night 15 -", "appearance - - false"])
    }

    func testStoryViewersAndReactions() throws {
        let viewers = try XCTUnwrap(dispatcher.perform(action: "story_viewers", params: ["id": 1]).get() as? [String: Any])
        XCTAssertEqual(viewers["views"] as? Int, 2)
        XCTAssertNotNil(dispatcher.perform(action: "story_viewers", params: ["id": 9]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "story_viewers", params: [:]).failureValue)
        _ = try dispatcher.perform(action: "react_story", params: ["chat": "@alice", "id": 4, "emoji": "🔥"]).get()
        _ = try dispatcher.perform(action: "react_story", params: ["chat": "@alice", "id": 4]).get()
        XCTAssertNotNil(dispatcher.perform(action: "react_story", params: ["chat": "@alice"]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 2)
        XCTAssertEqual(environment.calls, ["viewers 1 30", "viewers 9 30", "story reaction Alice 4 🔥", "story reaction Alice 4 -"])
    }

    func testProfileGifts() throws {
        let mine = try XCTUnwrap(dispatcher.perform(action: "profile_gifts", params: [:]).get() as? [String: Any])
        XCTAssertEqual(mine["total"] as? Int, 3)
        _ = try dispatcher.perform(action: "profile_gifts", params: ["chat": "@alice", "limit": 5]).get()
        XCTAssertNotNil(dispatcher.perform(action: "profile_gifts", params: ["chat": "@team"]).failureValue)
        XCTAssertEqual(environment.calls, ["gifts Saved Messages 20", "gifts Alice 5"])
    }

    func testSendContact() throws {
        _ = try dispatcher.perform(action: "send_contact", params: ["user": "@alice", "chat": "-100"]).get()
        XCTAssertEqual(dispatcher.perform(action: "send_contact", params: ["user": "me", "chat": "@alice"]).failureValue, .failed("no phone"))
        XCTAssertNotNil(dispatcher.perform(action: "send_contact", params: ["user": "@team", "chat": "@alice"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "send_contact", params: ["user": "@alice"]).failureValue)
        XCTAssertEqual(environment.calls, ["contact Alice to Team", "contact Saved Messages to Alice"])
    }

    func testAppLanguage() throws {
        XCTAssertEqual((try dispatcher.perform(action: "app_language", params: [:]).get() as? [String: Any])?["language"] as? String, "en")
        XCTAssertEqual((try dispatcher.perform(action: "set_app_language", params: ["language": "RU"]).get() as? [String: Any])?["language"] as? String, "ru")
        XCTAssertNotNil(dispatcher.perform(action: "set_app_language", params: ["language": "xx"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_language", params: [:]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 2)
        XCTAssertEqual(environment.calls, ["language ru", "language xx"])
    }

    func testCommentsWhoseOlderOnesDidNotLoadSaySo() throws {
        let whole = try XCTUnwrap(dispatcher.perform(action: "read_comments", params: ["chat": "-1001234", "message_id": 12]).get() as? [String: Any])
        XCTAssertNil(whole["older_not_loaded"])
        environment.cutComments = true
        let cut = try XCTUnwrap(dispatcher.perform(action: "read_comments", params: ["chat": "-1001234", "message_id": 12]).get() as? [String: Any])
        XCTAssertEqual(cut["older_not_loaded"] as? String, LocalAgentActionDispatcher.olderCommentsNotLoaded, "two comments of a longer thread must not read as the whole thread")
        XCTAssertEqual((cut["comments"] as? [[String: Any]])?.count, 2)
    }

    func testCommentsAndDice() throws {
        let found = try XCTUnwrap(dispatcher.perform(action: "read_comments", params: ["chat": "-1001234", "message_id": 12, "limit": 10]).get() as? [String: Any])
        XCTAssertEqual(found["total_comments"] as? Int, 2)
        XCTAssertEqual((found["comments"] as? [[String: Any]])?.map { $0["text"] as? String }, ["first", "second"])
        let reply = try XCTUnwrap(found["reply_with"] as? [String: Any])
        XCTAssertEqual(reply["chat"] as? String, "-100")
        XCTAssertEqual(reply["topic"] as? Int, 77)
        XCTAssertNotNil(dispatcher.perform(action: "read_comments", params: ["chat": "5", "message_id": 1]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "read_comments", params: ["chat": "-1001234"]).failureValue)
        let blocked = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["-100"]) })
        XCTAssertEqual(blocked.perform(action: "read_comments", params: ["chat": "-1001234", "message_id": 12]).failureValue, .blocked("Team"))

        _ = try dispatcher.perform(action: "send_dice", params: ["chat": "5"]).get()
        _ = try dispatcher.perform(action: "send_dice", params: ["chat": "5", "emoji": "🎯"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "send_dice", params: ["chat": "5", "emoji": "🍕"]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 2)
        XCTAssertEqual(environment.calls, ["comments Private 12 10 -", "comments Alice 1 30 -", "comments Private 12 30 -", "dice 🎲 Alice", "dice 🎯 Alice"])
    }

    func testTranscribeSimilarChannelsAndStartBot() throws {
        let transcript = try XCTUnwrap(dispatcher.perform(action: "transcribe_voice", params: ["chat": "5", "message_id": 1]).get() as? [String: Any])
        XCTAssertEqual(transcript["text"] as? String, "call me back")
        XCTAssertNotNil(dispatcher.perform(action: "transcribe_voice", params: ["chat": "5", "message_id": 2]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "transcribe_voice", params: ["chat": "5"]).failureValue)

        let blocked = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(blockedChats: ["@spam"]) })
        let similar = try XCTUnwrap(blocked.perform(action: "similar_channels", params: ["chat": "-1001234", "limit": 5]).get() as? [String: Any])
        XCTAssertEqual(similar["total"] as? Int, 12)
        XCTAssertEqual((similar["channels"] as? [[String: Any]])?.compactMap { $0["title"] as? String }, ["Tech"])
        XCTAssertEqual((similar["channels"] as? [[String: Any]])?.first?["subscribers"] as? Int, 900)
        XCTAssertNotNil(dispatcher.perform(action: "similar_channels", params: ["chat": "5"]).failureValue)

        _ = try dispatcher.perform(action: "start_bot", params: ["chat": "@gif"]).get()
        let started = try XCTUnwrap(dispatcher.perform(action: "start_bot", params: ["chat": "@gif", "parameter": "ref_42-x"]).get() as? [String: Any])
        XCTAssertEqual(started["parameter"] as? String, "ref_42-x")
        XCTAssertNotNil(dispatcher.perform(action: "start_bot", params: ["chat": "@gif", "parameter": "bad value!"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "start_bot", params: ["chat": "@alice"]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 2)
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "start_bot", params: ["chat": "@gif"]).failureValue, .declined)
        XCTAssertEqual(environment.calls, ["transcribe Alice 1", "transcribe Alice 2", "similar Private 5", "start GIF -", "start GIF ref_42-x"])
    }

    func testChecklistsPollsAndSavedTags() throws {
        _ = try dispatcher.perform(action: "send_checklist", params: ["chat": "me", "title": "Trip", "items": ["tickets", " ", "hotel"], "others_can_add": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "send_checklist", params: ["chat": "me", "title": "Trip", "items": []]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "send_checklist", params: ["chat": "me", "items": ["a"]]).failureValue)
        _ = try dispatcher.perform(action: "update_checklist", params: ["chat": "me", "message_id": 8, "done": [0], "add": ["visa"]]).get()
        XCTAssertNotNil(dispatcher.perform(action: "update_checklist", params: ["chat": "me", "message_id": 8]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "update_checklist", params: ["chat": "me", "message_id": 8, "done": [1], "undone": [1]]).failureValue)
        _ = try dispatcher.perform(action: "close_poll", params: ["chat": "-100", "message_id": 3]).get()
        XCTAssertEqual(dispatcher.perform(action: "close_poll", params: ["chat": "-100", "message_id": 4]).failureValue, .failed("that message is not a poll"))
        let tags = try XCTUnwrap(dispatcher.perform(action: "saved_tags", params: [:]).get() as? [String: Any])
        XCTAssertEqual((tags["tags"] as? [[String: Any]])?.first?["title"] as? String, "Ideas")
        XCTAssertNil((tags["tags"] as? [[String: Any]])?.last?["title"])
        _ = try dispatcher.perform(action: "name_saved_tag", params: ["emoji": "🔥", "title": "Urgent"]).get()
        _ = try dispatcher.perform(action: "name_saved_tag", params: ["emoji": "🔥"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "name_saved_tag", params: ["emoji": "🔥", "title": "far too long a name"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "name_saved_tag", params: [:]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 6)
        XCTAssertEqual(environment.calls, ["checklist Saved Messages Trip tickets|hotel true true", "tick 8 [0] [] [\"visa\"]", "close Team 3", "close Team 4", "name 🔥 Urgent", "name 🔥 -"])
    }

    func testStarsHistoryQuickRepliesAndTagSearch() throws {
        let history = try XCTUnwrap(dispatcher.perform(action: "stars_history", params: ["direction": "Outgoing", "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((history["transactions"] as? [[String: Any]])?.first?["kind"] as? String, "paid reaction")
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["direction": "sideways"]).failureValue)

        let replies = try XCTUnwrap(dispatcher.perform(action: "quick_replies", params: [:]).get() as? [String: Any])
        XCTAssertEqual((replies["quick_replies"] as? [[String: Any]])?.first?["shortcut"] as? String, "/hours")
        _ = try dispatcher.perform(action: "send_quick_reply", params: ["chat": "5", "shortcut": "/Hours"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "send_quick_reply", params: ["chat": "5", "shortcut": "menu"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "send_quick_reply", params: ["chat": "-100", "shortcut": "hours"]).failureValue)

        _ = try dispatcher.perform(action: "search_messages", params: ["tag": "👍"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "search_messages", params: ["tag": "👍", "chat": "5"]).failureValue)
        XCTAssertEqual(environment.searchFilters.last?.tag, "👍")
        XCTAssertEqual(environment.calls.filter { !$0.hasPrefix("search") }, ["stars me stars outgoing", "quick 1 Alice"])
    }

    func testBusinessHoursParsing() throws {
        let hours = try LocalAgentBusinessHours.parse("Mon-Fri 09:00-18:00, sat 10-14", timezone: "Europe/Berlin").get()
        XCTAssertEqual(hours.intervals.count, 6)
        XCTAssertEqual(hours.intervals.first, 540...1080)
        XCTAssertEqual(hours.intervals.last, (5 * 1440 + 600)...(5 * 1440 + 840))
        XCTAssertEqual(hours.readable.first, "mon 09:00-18:00")
        let overnight = try LocalAgentBusinessHours.parse("fri 22:00-02:00", timezone: "UTC").get()
        XCTAssertEqual(overnight.intervals, [(4 * 1440 + 1320)...(5 * 1440 + 120)])
        XCTAssertEqual(overnight.readable, ["fri 22:00-sat 02:00"])
        XCTAssertEqual(try LocalAgentBusinessHours.parse("always", timezone: "UTC").get().readable, ["open 24/7"])
        XCTAssertEqual(try LocalAgentBusinessHours.parse("sat-mon 10:00-12:00", timezone: "UTC").get().intervals.count, 3)
        XCTAssertEqual(try LocalAgentBusinessHours.parse("weekdays 8:30-12:00; weekdays 12:00-17:00", timezone: "UTC").get().intervals.count, 5)
        XCTAssertNotNil(LocalAgentBusinessHours.parse("funday 9-5", timezone: "UTC").failureValue)
        XCTAssertNotNil(LocalAgentBusinessHours.parse("mon 25:00-26:00", timezone: "UTC").failureValue)
    }

    func testBusinessSettingsFromChat() throws {
        _ = try dispatcher.perform(action: "business_settings", params: [:]).get()
        _ = try dispatcher.perform(action: "set_business_hours", params: ["hours": "mon-fri 09:00-18:00", "timezone": "Europe/Berlin"]).get()
        XCTAssertEqual(environment.businessHours?.timezone, "Europe/Berlin")
        _ = try dispatcher.perform(action: "set_business_hours", params: ["off": true]).get()
        XCTAssertNil(environment.businessHours)
        XCTAssertNotNil(dispatcher.perform(action: "set_business_hours", params: [:]).failureValue)
        _ = try dispatcher.perform(action: "set_business_location", params: ["address": "Main St 1", "latitude": 52.5, "longitude": 13.4]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_business_location", params: ["address": "x", "latitude": 52.5]).failureValue)

        _ = try dispatcher.perform(action: "set_greeting_message", params: ["text": "Hi! I'll answer soon.", "recipients": ["new_chats"], "inactivity_days": 12]).get()
        _ = try dispatcher.perform(action: "set_greeting_message", params: ["text": "Hello again"]).get()
        XCTAssertEqual(environment.replies.filter { $0.shortcut == "hello" }.count, 1)
        _ = try dispatcher.perform(action: "set_away_message", params: ["quick_reply": "/hours", "schedule": "outside_hours", "only_when_offline": true]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_away_message", params: ["quick_reply": "/nope"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_away_message", params: ["text": "a", "quick_reply": "hours"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_away_message", params: ["text": "a", "schedule": "custom", "from": "2026-11-01T10:00:00Z"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_greeting_message", params: ["text": "a", "recipients": ["friends"]]).failureValue)
        _ = try dispatcher.perform(action: "set_away_message", params: ["off": true]).get()
        XCTAssertEqual(environment.autoMessages, ["greeting 11 new_chats 14", "greeting 11  7", "away 1  outsideHours true", "away off  "])

        _ = try dispatcher.perform(action: "set_business_intro", params: ["title": "Bakery", "text": "Fresh bread daily"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "set_business_intro", params: ["title": String(repeating: "x", count: 40)]).failureValue)
        _ = try dispatcher.perform(action: "create_quick_reply", params: ["shortcut": "/menu", "text": "Today: rye"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "create_quick_reply", params: ["shortcut": "menu", "text": "again"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "create_quick_reply", params: ["shortcut": "bad name", "text": "x"]).failureValue)
        _ = try dispatcher.perform(action: "delete_quick_reply", params: ["shortcut": "menu"]).get()
        XCTAssertEqual(environment.calls, ["hours mon 09:00-18:00,tue 09:00-18:00,wed 09:00-18:00,thu 09:00-18:00,fri 09:00-18:00", "hours off", "location Main St 1 52.5", "create /hello Hi! I'll answer soon.", "delete /hello", "create /hello Hello again", "intro Bakery Fresh bread daily", "create /menu Today: rye", "delete /menu"])
    }

    func testBusinessChatLinksFromChat() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "business_links", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["links"] as? [[String: Any]])?.first?["title"] as? String, "Orders")
        let created = try XCTUnwrap(dispatcher.perform(action: "create_business_link", params: ["text": "Book a table", "title": "Booking"]).get() as? [String: Any])
        XCTAssertEqual(created["link"] as? String, "https://t.me/m/new1")
        _ = try dispatcher.perform(action: "edit_business_link", params: ["link": "abc123", "text": "Hi, I'd like to order today"]).get()
        _ = try dispatcher.perform(action: "edit_business_link", params: ["link": "booking", "text": "Book for two", "title": "Booking"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "edit_business_link", params: ["link": "t.me/m/nope", "text": "x"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "create_business_link", params: ["title": "No text"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "create_business_link", params: ["text": "x", "title": String(repeating: "t", count: 40)]).failureValue)
        _ = try dispatcher.perform(action: "delete_business_link", params: ["link": "https://t.me/m/abc123"]).get()
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("link") || $0.hasPrefix("unlink") }, ["link https://t.me/m/new1 Book a table Booking", "link https://t.me/m/abc123 Hi, I'd like to order today -", "link https://t.me/m/new1 Book for two Booking", "unlink https://t.me/m/abc123"])
    }

    func testChannelDirectMessagesAndSuggestedPosts() throws {
        XCTAssertNotNil(dispatcher.perform(action: "channel_direct_messages", params: ["chat": "-100"]).failureValue, "groups have no channel direct messages")
        let read = try XCTUnwrap(dispatcher.perform(action: "channel_direct_messages", params: ["chat": "-1001234"]).get() as? [String: Any])
        XCTAssertEqual((read["direct_messages"] as? [String: Any])?["enabled"] as? Bool, false)
        XCTAssertNotNil(dispatcher.perform(action: "suggested_posts", params: ["chat": "-1001234"]).failureValue, "nothing to review while they are off")
        XCTAssertNotNil(dispatcher.perform(action: "channel_direct_messages", params: ["chat": "-1001234", "price_stars": 20_000]).failureValue)
        _ = try dispatcher.perform(action: "channel_direct_messages", params: ["chat": "-1001234", "price_stars": 25]).get()
        XCTAssertEqual(environment.directMessages, LocalAgentDirectMessages(enabled: true, stars: 25), "a price turns them on")
        let listed = try XCTUnwrap(dispatcher.perform(action: "suggested_posts", params: ["chat": "-1001234"]).get() as? [String: Any])
        XCTAssertEqual((listed["pending"] as? [[String: Any]])?.first?["price"] as? Int64, 500)
        XCTAssertNotNil(dispatcher.perform(action: "review_suggested_post", params: ["chat": "-1001234", "id": 42, "decision": "maybe"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "review_suggested_post", params: ["chat": "-1001234", "id": 7, "decision": "approve"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "review_suggested_post", params: ["chat": "-1001234", "id": 42, "decision": "approve", "publish_at": 1]).failureValue, "the past can't be scheduled")
        _ = try dispatcher.perform(action: "review_suggested_post", params: ["chat": "-1001234", "id": 42, "decision": "decline", "comment": "Not our topic"]).get()
        _ = try dispatcher.perform(action: "channel_direct_messages", params: ["chat": "-1001234", "enabled": false]).get()
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("dm") || $0.hasPrefix("review") }, ["dm true 25", "review 42 false Not our topic", "dm false 25"])
        XCTAssertEqual(environment.confirmations.count, 3)
    }

    func testBoostsGoToFreeSlotsFirstAndNameWhereTheyMoveFrom() throws {
        XCTAssertNotNil(dispatcher.perform(action: "my_boosts", params: [:]).failureValue, "no Premium, no boosts")
        environment.boosts = [
            LocalAgentBoost(slot: 1, chat: environment.group, expires: 2_000_000_000, cooldownUntil: nil),
            LocalAgentBoost(slot: 2, chat: nil, expires: 2_000_000_000, cooldownUntil: nil),
            LocalAgentBoost(slot: 3, chat: environment.group, expires: 2_000_000_000, cooldownUntil: Int32.max),
        ]
        let listed = try XCTUnwrap(dispatcher.perform(action: "my_boosts", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["boosts"] as? [[String: Any]])?.count, 3)
        XCTAssertNotNil(dispatcher.perform(action: "give_boost", params: ["chat": "5"]).failureValue, "people can't be boosted")
        let first = try XCTUnwrap(dispatcher.perform(action: "give_boost", params: ["chat": "-1001234"]).get() as? [String: Any])
        XCTAssertEqual(first["moved_from"] as? [String], [])
        let second = try XCTUnwrap(dispatcher.perform(action: "give_boost", params: ["chat": "-1001234", "count": 5]).get() as? [String: Any])
        XCTAssertEqual(second["boosts"] as? Int, 1, "slot 3 is cooling down and slot 2 is already there")
        XCTAssertEqual(second["moved_from"] as? [String], ["Team"])
        XCTAssertTrue(environment.confirmations.last?.text.contains("moving them from “Team”") == true)
        XCTAssertNotNil(dispatcher.perform(action: "give_boost", params: ["chat": "-1001234"]).failureValue, "nothing left to move")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("boost") }, ["boost -1001234 2", "boost -1001234 1"])
    }

    func testAdminLogAndChatOptions() throws {
        XCTAssertNotNil(dispatcher.perform(action: "admin_log", params: ["chat": "5"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "admin_log", params: ["chat": "-1001234"]).failureValue, "not an admin")
        let log = try XCTUnwrap(dispatcher.perform(action: "admin_log", params: ["chat": "-100", "query": "deleted"]).get() as? [String: Any])
        XCTAssertEqual((log["events"] as? [[String: Any]])?.count, 1)
        XCTAssertNotNil(dispatcher.perform(action: "chat_options", params: ["chat": "-100"]).failureValue, "nothing to change")
        XCTAssertNotNil(dispatcher.perform(action: "chat_options", params: ["chat": "-100", "signatures": true]).failureValue, "groups have no signatures")
        _ = try dispatcher.perform(action: "chat_options", params: ["chat": "-100", "history_for_new_members": false]).get()
        _ = try dispatcher.perform(action: "chat_options", params: ["chat": "-1001234", "signatures": true]).get()
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("options") }, ["options false -", "options - true"])
        XCTAssertTrue(environment.confirmations.last?.text.contains("Posts are signed") == true)
    }

    func testPrivacyChangesAreConfirmedAndValidated() throws {
        XCTAssertNotNil(dispatcher.perform(action: "set_privacy", params: ["setting": "password", "audience": "nobody"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_privacy", params: ["setting": "last_seen", "audience": "friends"]).failureValue)
        _ = try dispatcher.perform(action: "set_privacy", params: ["setting": "calls", "audience": "contacts"]).get()
        XCTAssertEqual(environment.confirmations.last?.text, "The agent wants to change who can call you to your contacts. People you added as exceptions stay as they are.")
        environment.approve = false
        XCTAssertNotNil(dispatcher.perform(action: "set_privacy", params: ["setting": "phone_number", "audience": "everybody"]).failureValue)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("privacy") }, ["privacy calls contacts"])
    }

    func testMiniAppsAreReadAndDrivenWithSensitiveClicksConfirmed() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "mini_apps", params: [:]).get() as? [String: Any])
        let apps = try XCTUnwrap(listed["apps"] as? [[String: Any]])
        XCTAssertEqual(apps.first?["url"] as? String, "https://example.org/docs", "query and fragment carry tokens and initData")
        XCTAssertEqual(apps.last?["telegram_buttons"] as? [String], ["main: Pay $5", "back"])

        let read = try XCTUnwrap(dispatcher.perform(action: "mini_app_read", params: [:]).get() as? [String: Any])
        XCTAssertEqual((read["app"] as? [String: Any])?["app"] as? Int, 2, "the front app is the default")
        _ = try dispatcher.perform(action: "mini_app_read", params: ["app": 1]).get()
        XCTAssertNotNil(dispatcher.perform(action: "mini_app_read", params: ["app": 9]).failureValue)

        XCTAssertNotNil(dispatcher.perform(action: "mini_app_click", params: [:]).failureValue)
        let before = environment.confirmations.count
        _ = try dispatcher.perform(action: "mini_app_click", params: ["ref": 1]).get()
        XCTAssertEqual(environment.confirmations.count, before, "plain navigation clicks don't ask")
        environment.miniAppLabel = "Confirm payment"
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "mini_app_click", params: ["ref": 1]).failureValue, .declined)
        XCTAssertTrue(environment.confirmations.last?.text.contains("“Confirm payment”") == true)
        XCTAssertEqual(dispatcher.perform(action: "mini_app_button", params: ["button": "main"]).failureValue, .declined, "Pay on the main button asks")
        environment.approve = true
        _ = try dispatcher.perform(action: "mini_app_button", params: ["button": "back"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "mini_app_button", params: ["button": "secondary"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "mini_app_button", params: ["button": "close"]).failureValue)
        let closed = try XCTUnwrap(dispatcher.perform(action: "close_mini_app", params: ["app": 1]).get() as? [String: Any])
        XCTAssertNotNil(closed["closed"] as? String)
        XCTAssertNotNil(dispatcher.perform(action: "close_mini_app", params: ["app": 9]).failureValue)

        XCTAssertNotNil(dispatcher.perform(action: "mini_app_type", params: ["ref": 1]).failureValue, "text is required")
        _ = try dispatcher.perform(action: "mini_app_type", params: ["ref": 1, "text": "hello", "submit": true]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("“hello”") == true)
        XCTAssertNotNil(dispatcher.perform(action: "mini_app_scroll", params: ["direction": "sideways"]).failureValue)
        _ = try dispatcher.perform(action: "mini_app_scroll", params: ["direction": "bottom"]).get()
        let script = try XCTUnwrap(dispatcher.perform(action: "mini_app_script", params: ["script": "return 42"]).get() as? [String: Any])
        XCTAssertEqual((script["result"] as? [String: Any])?["answer"] as? Int, 42)

        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("miniapp") || $0.hasPrefix("press") }, ["miniapp 2 read", "miniapp 1 read", "miniapp 2 click", "press 2 back", "miniapp 2 read", "press 1 close", "miniapp 2 type", "miniapp 2 scroll", "miniapp 2 script page"])

        environment.openMiniApps = []
        XCTAssertTrue(dispatcher.perform(action: "mini_app_read", params: [:]).failureValue?.text.contains("open_in_app") == true)
    }

    func testInstantViewPagesAreReadOnly() throws {
        environment.openMiniApps = [LocalAgentMiniApp(id: 3, kind: "instant_view", title: "Article", url: "https://telegra.ph/a", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: true)]
        let read = try XCTUnwrap(dispatcher.perform(action: "mini_app_read", params: ["max_chars": 900]).get() as? [String: Any])
        XCTAssertEqual(read["page"] as? String, "# Article\nFirst paragraph.")
        XCTAssertEqual(read["truncated"] as? Bool, false)
        XCTAssertTrue(dispatcher.perform(action: "mini_app_click", params: ["ref": 1]).failureValue?.text.contains("only be read") == true)
        XCTAssertNotNil(dispatcher.perform(action: "mini_app_script", params: ["script": "return 1"]).failureValue)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("miniapp") }, ["miniapp 3 text 900"])
    }

    func testFolderLinksAndStoryArchive() throws {
        let links = try XCTUnwrap(dispatcher.perform(action: "folder_links", params: ["folder": "work"]).get() as? [String: Any])
        XCTAssertEqual((links["links"] as? [[String: Any]])?.first?["link"] as? String, "https://t.me/addlist/abc")
        _ = try dispatcher.perform(action: "share_folder", params: ["folder": "Work", "title": "Team"]).get()
        XCTAssertEqual(environment.calls.last, "share 4 Team -100,-1001234", "private chats are never shared")
        XCTAssertTrue(environment.confirmations.last?.text.contains("Team, News") == true)
        _ = try dispatcher.perform(action: "share_folder", params: ["folder": "4", "chats": ["@news"]]).get()
        XCTAssertEqual(environment.calls.last, "share 4 Work -1001234")
        XCTAssertNotNil(dispatcher.perform(action: "share_folder", params: ["folder": "Work", "chats": ["Alice"]]).failureValue)
        let folder = try XCTUnwrap(environment.folders()?.first)
        XCTAssertNotNil(dispatcher.perform(action: "revoke_folder_link", params: ["folder": folder.title, "link": "nope"]).failureValue)
        _ = try dispatcher.perform(action: "revoke_folder_link", params: ["folder": folder.title, "link": "abc"]).get()
        XCTAssertEqual(environment.calls.last, "revoke https://t.me/addlist/abc")

        XCTAssertNotNil(dispatcher.perform(action: "story_archive", params: ["list": "highlights"]).failureValue)
        let archive = try XCTUnwrap(dispatcher.perform(action: "story_archive", params: [:]).get() as? [String: Any])
        XCTAssertEqual(archive["total"] as? Int, 1)
        XCTAssertNotNil(dispatcher.perform(action: "show_story_on_profile", params: ["story_id": 3]).failureValue, "on_profile is required")
        XCTAssertNotNil(dispatcher.perform(action: "show_story_on_profile", params: ["on_profile": true]).failureValue)
        _ = try dispatcher.perform(action: "show_story_on_profile", params: ["story_ids": [5, 3, 3], "on_profile": true]).get()
        XCTAssertEqual(environment.calls.last, "profile 3,5 true")
        XCTAssertTrue(environment.confirmations.last?.text.contains("2 stories") == true)
    }

    func testStorageUsageCacheAndAutoDownload() throws {
        let usage = try XCTUnwrap(dispatcher.perform(action: "storage_usage", params: ["top": 1]).get() as? [String: Any])
        XCTAssertEqual(usage["total_bytes"] as? Int64, 9_001_000)
        XCTAssertNil((usage["categories"] as? [String: Any])?["stickers"], "empty categories are left out")
        let top = try XCTUnwrap(usage["chats"] as? [[String: Any]])
        XCTAssertEqual(top.count, 1)
        XCTAssertEqual(top.first?["id"] as? String, "-1001234")
        XCTAssertEqual((usage["keep_media"] as? [String: Any])?["groups"] as? String, "week")
        XCTAssertEqual(usage["max_cache_gb"] as? Int, 16)
        let chat = try XCTUnwrap(dispatcher.perform(action: "storage_usage", params: ["chat": "-1001234"]).get() as? [String: Any])
        XCTAssertEqual(chat["total_bytes"] as? Int64, 2_000_000)
        XCTAssertNil(chat["chats"])

        XCTAssertNotNil(dispatcher.perform(action: "clear_cache", params: ["categories": ["cats"]]).failureValue)
        _ = try dispatcher.perform(action: "clear_cache", params: [:]).get()
        XCTAssertEqual(environment.calls.last, "clear photos,videos,files,music,stickers,avatars,stories,misc all")
        XCTAssertTrue(environment.confirmations.last?.text.contains("all cached media") == true)
        _ = try dispatcher.perform(action: "clear_cache", params: ["categories": ["Videos"], "chat": "-1001234"]).get()
        XCTAssertEqual(environment.calls.last, "clear videos -1001234")
        XCTAssertTrue(environment.confirmations.last?.text.contains("videos of “Private” (2 MB)") == true, environment.confirmations.last?.text ?? "")

        XCTAssertNotNil(dispatcher.perform(action: "set_keep_media", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_keep_media", params: ["groups": "year"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_keep_media", params: ["max_cache_gb": 7]).failureValue)
        let unchanged = try XCTUnwrap(dispatcher.perform(action: "set_keep_media", params: ["groups": "week"]).get() as? [String: Any])
        XCTAssertEqual(unchanged["changed"] as? Bool, false)
        let kept = try XCTUnwrap(dispatcher.perform(action: "set_keep_media", params: ["private": "month", "max_cache_gb": 0]).get() as? [String: Any])
        XCTAssertEqual(kept["max_cache_gb"] as? String, "no limit")
        XCTAssertEqual(environment.cache.keepMedia["private"], 31 * 24 * 60 * 60)
        XCTAssertEqual(environment.cache.limitGigabytes, Int32.max)

        XCTAssertEqual(try dispatcher.perform(action: "auto_download", params: [:]).get() as? [String: Bool], ["enabled": true])
        XCTAssertNotNil(dispatcher.perform(action: "set_auto_download", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_auto_download", params: ["photos": ["max_mb": 5]]).failureValue, "photos have no size limit")
        XCTAssertNotNil(dispatcher.perform(action: "set_auto_download", params: ["videos": ["max_mb": 9000]]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_auto_download", params: ["files": [:]]).failureValue)
        _ = try dispatcher.perform(action: "set_auto_download", params: ["enabled": false, "videos": ["channels": false, "max_mb": 50]]).get()
        XCTAssertEqual(environment.calls.last, "download false videos:-,-,false,50")
        XCTAssertTrue(environment.confirmations.last?.text.contains("turn auto-download off; download videos off in channels, up to 50 MB") == true)
    }

    func testInviteLinksAreManaged() throws {
        XCTAssertNotNil(dispatcher.perform(action: "invite_links", params: ["chat": "5"]).failureValue, "people have no invite links")
        let listed = try XCTUnwrap(dispatcher.perform(action: "invite_links", params: ["chat": "-100"]).get() as? [String: Any])
        let links = try XCTUnwrap(listed["links"] as? [[String: Any]])
        XCTAssertEqual(links.first?["primary"] as? Bool, true)
        XCTAssertEqual(links.last?["usage_limit"] as? Int, 10)

        XCTAssertNotNil(dispatcher.perform(action: "edit_invite_link", params: ["chat": "-100", "link": "abc"]).failureValue, "something must change")
        XCTAssertNotNil(dispatcher.perform(action: "edit_invite_link", params: ["chat": "-100", "link": "nope", "title": "x"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "edit_invite_link", params: ["chat": "-100", "link": "primary", "title": "x"]).failureValue, "the primary link can't be edited")
        XCTAssertNotNil(dispatcher.perform(action: "edit_invite_link", params: ["chat": "-100", "link": "abc", "approval": true]).failureValue, "approval and a usage limit don't mix")
        let edited = try XCTUnwrap(dispatcher.perform(action: "edit_invite_link", params: ["chat": "-100", "link": "Ads", "approval": true, "usage_limit": 0, "expire_hours": 0]).get() as? [String: Any])
        XCTAssertEqual((edited["link"] as? [String: Any])?["needs_approval"] as? Bool, true)
        XCTAssertEqual(environment.calls.last, "edit https://t.me/+abc - never 0 true")
        XCTAssertTrue(environment.confirmations.last?.text.contains("make it never expire, remove the usage limit, require admin approval to join") == true)

        let replaced = try XCTUnwrap(dispatcher.perform(action: "revoke_invite_link", params: ["chat": "-100", "link": "https://t.me/+primary"]).get() as? [String: Any])
        XCTAssertEqual(replaced["new_primary_link"] as? String, "https://t.me/+fresh")
        XCTAssertTrue(environment.confirmations.last?.text.contains("replace the primary invite link") == true)
        _ = try dispatcher.perform(action: "revoke_invite_link", params: ["chat": "-100", "link": "abc"]).get()
        XCTAssertEqual(environment.calls.last, "revoke https://t.me/+abc")

        XCTAssertNotNil(dispatcher.perform(action: "delete_invite_link", params: ["chat": "-100", "link": "abc"]).failureValue, "only revoked links are deleted")
        _ = try dispatcher.perform(action: "delete_invite_link", params: ["chat": "-100", "link": "old"]).get()
        XCTAssertEqual(environment.calls.last, "delete https://t.me/+old")
        _ = try dispatcher.perform(action: "delete_invite_link", params: ["chat": "-100", "all_revoked": true]).get()
        XCTAssertEqual(environment.calls.last, "delete all")

        let joins = try XCTUnwrap(dispatcher.perform(action: "invite_link_joins", params: ["chat": "-100", "link": "abc"]).get() as? [String: Any])
        XCTAssertEqual((joins["people"] as? [[String: Any]])?.first?["title"] as? String, "Carol")
        XCTAssertNotNil(dispatcher.perform(action: "invite_link_joins", params: ["chat": "-100", "link": "old"]).failureValue)
        XCTAssertNotNil(try dispatcher.perform(action: "invite_link_joins", params: ["chat": "-100", "link": "old", "revoked": true]).get())
    }

    func testReportWalksTelegramsReasons() throws {
        let options = try XCTUnwrap(dispatcher.perform(action: "report", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual(options["reasons"] as? [String], ["Spam", "Other"])
        XCTAssertEqual(options["reported"] as? Bool, false)
        let confirmed = environment.confirmations.count
        XCTAssertEqual(environment.confirmations.count, confirmed, "listing reasons asks nothing")
        let more = try XCTUnwrap(dispatcher.perform(action: "report", params: ["chat": "-100", "reasons": ["spam"]]).get() as? [String: Any])
        XCTAssertEqual(more["reasons"] as? [String], ["Phishing", "Ads"])
        XCTAssertEqual(more["reported"] as? Bool, false)
        let done = try XCTUnwrap(dispatcher.perform(action: "report", params: ["chat": "-100", "message_ids": [7, 8], "reasons": ["Spam", "2"]]).get() as? [String: Any])
        XCTAssertEqual(done["reported"] as? Bool, true)
        XCTAssertEqual(done["reasons"] as? [String], ["Spam", "Ads"])
        XCTAssertTrue(environment.confirmations.last?.text.contains("2 messages in “Team” to Telegram's moderators for: Spam → 2") == true, environment.confirmations.last?.text ?? "")
        let needs = try XCTUnwrap(dispatcher.perform(action: "report", params: ["chat": "-100", "reasons": ["other"]]).get() as? [String: Any])
        XCTAssertEqual(needs["needs_comment"] as? Bool, true)
        _ = try dispatcher.perform(action: "report", params: ["chat": "-100", "reasons": ["other"], "comment": "scam bot"]).get()
        XCTAssertEqual(environment.calls.last, "report “Team” note scam bot")
        let wrong = try XCTUnwrap(dispatcher.perform(action: "report", params: ["chat": "-100", "reasons": ["nope"]]).get() as? [String: Any])
        XCTAssertEqual(wrong["reported"] as? Bool, false)
        XCTAssertNotNil(dispatcher.perform(action: "report", params: ["chat": "-100", "message_ids": [1], "story_ids": [2]]).failureValue)
    }

    func testLiveLocationsAreRead() throws {
        let found = try XCTUnwrap(dispatcher.perform(action: "live_locations", params: ["chat": "-100"]).get() as? [String: Any])
        let first = try XCTUnwrap((found["live_locations"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["map"] as? String, "https://maps.apple.com/?ll=52.5,13.4")
        XCTAssertEqual(first["until"] as? String, "until turned off")
        XCTAssertEqual((first["person"] as? [String: Any])?["title"] as? String, "Alice")
    }

    func testInactiveChatsAndForumMode() throws {
        let inactive = try XCTUnwrap(dispatcher.perform(action: "inactive_chats", params: [:]).get() as? [String: Any])
        XCTAssertEqual((inactive["chats"] as? [[String: Any]])?.map { $0["id"] as? String }, ["-100", "-1001234"], "oldest first")
        XCTAssertNotNil(dispatcher.perform(action: "set_forum", params: ["chat": "-1001234", "enabled": true]).failureValue, "channels have no topics")
        let current = try XCTUnwrap(dispatcher.perform(action: "set_forum", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual(current["topics"] as? Bool, false)
        XCTAssertNotNil(dispatcher.perform(action: "set_forum", params: ["chat": "-100", "layout": "grid"]).failureValue)
        _ = try dispatcher.perform(action: "set_forum", params: ["chat": "-100", "enabled": true, "layout": "tabs"]).get()
        XCTAssertEqual(environment.calls.last, "forum true true")
        XCTAssertTrue(environment.confirmations.last?.text.contains("turn on topics in “Team”, shown as tabs") == true)
        let same = try XCTUnwrap(dispatcher.perform(action: "set_forum", params: ["chat": "-100", "enabled": true]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "set_forum", params: ["chat": "-100", "enabled": false]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("merge into one chat") == true)
    }

    func testAppSettingsAndChatTranslation() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "app_settings", params: ["group": "calls"]).get() as? [String: Any])
        XCTAssertEqual((listed["settings"] as? [String: Any])?.keys.sorted(), ["Calls"])
        XCTAssertNotNil(dispatcher.perform(action: "app_settings", params: ["group": "nope"]).failureValue)
        let byKey = try XCTUnwrap(dispatcher.perform(action: "app_settings", params: ["group": "calls.microphone"]).get() as? [String: Any])
        XCTAssertEqual(((byKey["settings"] as? [String: Any])?["Calls"] as? [[String: Any]])?.compactMap { $0["key"] as? String }, ["calls.microphone"], "a full key reads one setting")
        XCTAssertNotNil(dispatcher.perform(action: "set_app_settings", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_settings", params: ["key": "power.turbo", "value": true]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_settings", params: ["key": "calls.microphone", "value": "AirPods"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "set_app_settings", params: ["key": "power.saving", "value": "maybe"]).failureValue)
        let same = try XCTUnwrap(dispatcher.perform(action: "set_app_settings", params: ["key": "power.saving", "value": false]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "set_app_settings", params: ["settings": ["power.saving": "on", "calls.microphone": "macbook microphone"]]).get()
        XCTAssertEqual(environment.calls.last, "settings calls.microphone=MacBook Microphone power.saving=true")
        XCTAssertTrue(environment.confirmations.last?.text.contains("Power saving → Power saving mode: on") == true)

        XCTAssertNotNil(dispatcher.perform(action: "chat_translation", params: ["chat": "5", "enabled": true]).failureValue, "no detected language yet")
        let state = try XCTUnwrap(dispatcher.perform(action: "chat_translation", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual(state["chat_language"] as? String, "ru")
        XCTAssertNotNil(dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "to": "english!"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "tone": "rude"]).failureValue)
        let on = try XCTUnwrap(dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "enabled": true]).get() as? [String: Any])
        XCTAssertEqual(on["translating"] as? Bool, true)
        XCTAssertTrue(environment.confirmations.last?.text.contains("translate “Team” into en") == true)
        _ = try dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "to": "de"]).get()
        XCTAssertEqual(environment.calls.last, "translation true de - -")
        environment.translation = LocalAgentChatTranslation(from: "ru", to: "en", enabled: false, tone: "neutral", barHidden: false, premium: false)
        XCTAssertNotNil(dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "enabled": true]).failureValue, "needs Premium")
        XCTAssertNotNil(try dispatcher.perform(action: "chat_translation", params: ["chat": "-100", "hide_bar": true]).get())
    }

    func testChatToolsFromTheAudit() throws {
        XCTAssertNotNil(dispatcher.perform(action: "manage_scheduled", params: ["chat": "-100", "message_ids": [3], "action": "reschedule"]).failureValue, "needs schedule_at")
        _ = try dispatcher.perform(action: "manage_scheduled", params: ["chat": "-100", "message_ids": [3, 4], "action": "reschedule", "schedule_at": Int(Date().timeIntervalSince1970) + 3600]).get()
        XCTAssertEqual(environment.calls.last, "reschedule 3,4")

        XCTAssertNotNil(dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 7, "add": "Maybe"]).failureValue, "not a poll")
        XCTAssertNotNil(dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 50]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 50, "remove": 5]).failureValue)
        let added = try XCTUnwrap(dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 50, "add": "Maybe"]).get() as? [String: Any])
        XCTAssertEqual(added["options"] as? [String], ["Yes", "No", "Maybe"])
        _ = try dispatcher.perform(action: "poll_option", params: ["chat": "-100", "message_id": 50, "remove": 1]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("remove “Yes”") == true)
        XCTAssertEqual(environment.poll, ["No", "Maybe"])

        XCTAssertNotNil(dispatcher.perform(action: "save_media", params: ["chat": "-100", "message_id": 7, "as": "photo"]).failureValue)
        _ = try dispatcher.perform(action: "save_media", params: ["chat": "-100", "message_id": 7, "as": "gif"]).get()
        XCTAssertEqual(environment.calls.last, "save 7 gif false")

        XCTAssertNotNil(dispatcher.perform(action: "delete_member_messages", params: ["chat": "-1001234", "user": "5"]).failureValue, "only in groups")
        _ = try dispatcher.perform(action: "delete_member_messages", params: ["chat": "-100", "user": "5"]).get()
        XCTAssertEqual(environment.calls.last, "wipe 5 -100")

        XCTAssertNotNil(dispatcher.perform(action: "topic_action", params: ["chat": "-100", "topic": 4, "action": "archive"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "topic_action", params: ["chat": "-100", "action": "pin"]).failureValue)
        _ = try dispatcher.perform(action: "topic_action", params: ["chat": "-100", "topic": 4, "action": "delete"]).get()
        XCTAssertEqual(environment.calls.last, "topic 4 delete")
        XCTAssertEqual(environment.confirmations.last?.title, "Delete topic?")

        let options = try XCTUnwrap(dispatcher.perform(action: "send_as", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual((options["send_as"] as? [[String: Any]])?.first?["current"] as? Bool, true)
        XCTAssertNotNil(dispatcher.perform(action: "send_as", params: ["chat": "-100", "as": "Other"]).failureValue)
        _ = try dispatcher.perform(action: "send_as", params: ["chat": "-100", "as": "@news"]).get()
        XCTAssertEqual(environment.calls.last, "sendas -1001234")

        _ = try dispatcher.perform(action: "dismiss_chat_bar", params: ["chat": "5"]).get()
        XCTAssertEqual(environment.calls.last, "bar 5")

        XCTAssertNotNil(dispatcher.perform(action: "send_message", params: ["chat": "5", "text": "hi", "quote": "part"]).failureValue, "quote needs reply_to")
    }

    func testChatSettingsFromTheAudit() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "chat_settings", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual((listed["settings"] as? [String: Any])?["reactions"] as? String, "all")
        XCTAssertNotNil(dispatcher.perform(action: "chat_settings", params: ["chat": "5", "join_requests": true]).failureValue, "not available in a private chat")
        XCTAssertNotNil(dispatcher.perform(action: "chat_settings", params: ["chat": "-100", "notify_previews": "loud"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "chat_settings", params: ["chat": "-100", "reactions": ["👍", "bad"]]).failureValue)
        let same = try XCTUnwrap(dispatcher.perform(action: "chat_settings", params: ["chat": "-100", "reactions": "all"]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "chat_settings", params: ["chat": "-100", "settings": ["reactions": ["👍", "❤"], "join_requests": "on"]]).get()
        XCTAssertEqual(environment.calls.suffix(2), ["chatset join_requests=on", "chatset reactions=👍 ❤"])
        XCTAssertTrue(environment.confirmations.last?.text.contains("admins approve new members: on") == true)

        _ = try dispatcher.perform(action: "convert_to_supergroup", params: ["chat": "-100"]).get()
        XCTAssertEqual(environment.calls.last, "convert -100")
        XCTAssertNotNil(dispatcher.perform(action: "start_voice_chat", params: ["chat": "5"]).failureValue)
        _ = try dispatcher.perform(action: "start_voice_chat", params: ["chat": "-1001234", "live_stream": true]).get()
        XCTAssertEqual(environment.calls.last, "voice -1001234 true false")
        XCTAssertNotNil(dispatcher.perform(action: "saved_messages_view", params: ["view": "grid"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "hide_ads", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "similar_bots", params: ["chat": "-100"]).failureValue, "only bots")
    }

    func testJoinRequestsAreListedAndReviewed() throws {
        XCTAssertNotNil(dispatcher.perform(action: "join_requests", params: ["chat": "5"]).failureValue, "people have no join requests")
        XCTAssertNotNil(dispatcher.perform(action: "join_requests", params: ["chat": "-1001234"]).failureValue, "not an admin there")
        let listed = try XCTUnwrap(dispatcher.perform(action: "join_requests", params: ["chat": "-100"]).get() as? [String: Any])
        XCTAssertEqual(listed["total"] as? Int, 2)
        XCTAssertEqual((listed["requests"] as? [[String: Any]])?.first?["about"] as? String, "Friend of Bob")
        let filtered = try XCTUnwrap(dispatcher.perform(action: "join_requests", params: ["chat": "-100", "query": "da"]).get() as? [String: Any])
        XCTAssertEqual(filtered["total"] as? Int, 1)
        XCTAssertNotNil(dispatcher.perform(action: "review_join_request", params: ["chat": "-100", "decision": "maybe", "user_id": "11"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "review_join_request", params: ["chat": "-100", "decision": "approve"]).failureValue, "who must be explicit")
        XCTAssertNotNil(dispatcher.perform(action: "review_join_request", params: ["chat": "-100", "decision": "approve", "user_id": "99"]).failureValue)
        let approved = try XCTUnwrap(dispatcher.perform(action: "review_join_request", params: ["chat": "-100", "decision": "approve", "user_id": "11"]).get() as? [String: Any])
        XCTAssertEqual(approved["who"] as? String, "Carol")
        XCTAssertTrue(environment.confirmations.last?.text.contains("let Carol join") == true)
        _ = try dispatcher.perform(action: "review_join_request", params: ["chat": "-100", "decision": "decline", "all": true]).get()
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("join") }, ["join 11 true", "join all false"])
        XCTAssertTrue(environment.joinRequests.isEmpty)
    }

    func testSummarizeAndExportChat() throws {
        let summary = try XCTUnwrap(dispatcher.perform(action: "summarize_message", params: ["chat": "-100", "message_id": 4, "language": "de"]).get() as? [String: Any])
        XCTAssertEqual(summary["summary"] as? String, "A short summary")

        LocalAgentActionDispatcher.historyRetryDelay = 0
        XCTAssertEqual(dispatcher.perform(action: "export_chat", params: ["chat": "-100"]).failureValue, .failed("exporting is not supported here"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        environment.exportDirectory = directory
        environment.history = (1 ... 250).map { (index: Int) -> LocalAgentMessage in
            let id = Int32(index)
            let date: Int32 = 1_700_000_000 + id * 60
            return LocalAgentMessage(id: id, date: date, from: index % 2 == 0 ? "Bob" : "You", outgoing: index % 2 == 1, text: "line \(index)\nsecond")
        }
        let exported = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 230]).get() as? [String: Any])
        XCTAssertEqual(exported["messages"] as? Int, 230)
        let markdown = try String(contentsOfFile: try XCTUnwrap(exported["file"] as? String), encoding: .utf8)
        XCTAssertTrue(markdown.hasPrefix("# Team\n"))
        XCTAssertTrue(markdown.contains("line 21\n    second"))
        XCTAssertFalse(markdown.contains("line 20\n"))
        XCTAssertLessThan(try XCTUnwrap(markdown.range(of: "line 21\n")).lowerBound, try XCTUnwrap(markdown.range(of: "line 250")).lowerBound)
        let json = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 5, "format": "json"]).get() as? [String: Any])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(json["file"] as? String)))) as? [String: Any])
        XCTAssertEqual((object["messages"] as? [[String: Any]])?.count, 5)
        XCTAssertNotNil(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "format": "pdf"]).failureValue)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("page") }, ["page 100 -", "page 100 151", "page 30 51", "page 5 -"])
        try? FileManager.default.removeItem(at: directory)
    }

    func testAnExportThatCouldNotReadTheChatSaysSoInsteadOfCallingItEmptyOrWhole() throws {
        LocalAgentActionDispatcher.historyRetryDelay = 0
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        environment.exportDirectory = directory
        environment.history = (1 ... 250).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000 + Int32($0) * 60, from: "Bob", outgoing: false, text: "line \($0)") }
        let notLoaded = LocalAgentActionError.failed(TelegramAgentEnvironment.historyNotLoaded)
        environment.pageProblems = ["-": notLoaded]
        XCTAssertEqual(dispatcher.perform(action: "export_chat", params: ["chat": "-100"]).failureValue, notLoaded, "a chat that didn't load has messages; it just wasn't read")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("failed page") }, ["failed page -"])
        environment.calls = []
        environment.pageProblems = ["151": notLoaded]
        let part = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 230]).get() as? [String: Any])
        XCTAssertEqual(part["messages"] as? Int, 100)
        XCTAssertTrue((part["incomplete"] as? String)?.contains("older ones are missing") == true, "\(part["incomplete"] ?? "nothing says the file is cut short")")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("failed page") }, ["failed page 151", "failed page 151"], "a page that failed is asked for once more")
        environment.pageProblems = [:]
        let whole = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 230]).get() as? [String: Any])
        XCTAssertEqual(whole["messages"] as? Int, 230)
        XCTAssertNil(whole["incomplete"])
        let short = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 400]).get() as? [String: Any])
        XCTAssertEqual(short["messages"] as? Int, 250)
        XCTAssertNil(short["incomplete"], "a chat that simply has fewer messages is whole")
        try? FileManager.default.removeItem(at: directory)
    }

    func testAnExportCutByMessagesThatDidNotLoadSaysSo() throws {
        LocalAgentActionDispatcher.historyRetryDelay = 0
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        environment.exportDirectory = directory
        environment.history = (1 ... 250).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000 + Int32($0) * 60, from: "Bob", outgoing: false, text: "line \($0)") }
        environment.cutPages = ["151": 0]
        let part = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 230]).get() as? [String: Any])
        XCTAssertEqual(part["messages"] as? Int, 100)
        XCTAssertEqual(part["incomplete"] as? String, "The file stops at 100 messages, older ones are missing: Telegram didn't load them in time. Export again for the rest.", "offline only what is stored is read, and the chat goes on before it")
        environment.cutPages = ["151": 30]
        let further = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 230]).get() as? [String: Any])
        XCTAssertEqual(further["messages"] as? Int, 230, "a page that came short is followed by the next one, which may have loaded")
        XCTAssertNil(further["incomplete"])
        let all = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 400]).get() as? [String: Any])
        XCTAssertEqual(all["messages"] as? Int, 250)
        XCTAssertNil(all["incomplete"], "the page that came short was followed to the first message of the chat")
        environment.cutPages = ["-": 40]
        let reached = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 40]).get() as? [String: Any])
        XCTAssertEqual(reached["messages"] as? Int, 40)
        XCTAssertNil(reached["incomplete"], "everything that was asked for is in the file")
        environment.cutPages = ["-": 0]
        XCTAssertEqual(dispatcher.perform(action: "export_chat", params: ["chat": "-100"]).failureValue, .failed(TelegramAgentEnvironment.historyNotLoaded), "nothing stored and nothing loaded is not a chat with no messages")
        try? FileManager.default.removeItem(at: directory)
    }

    func testAnUnsentMessageDoesNotCutAnExportShort() throws {
        LocalAgentActionDispatcher.historyRetryDelay = 0
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
        environment.exportDirectory = directory
        let sent = (101 ... 350).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000 + Int32($0) * 60, from: "Bob", outgoing: false, text: "line \($0)") }
        let unsent = LocalAgentMessage(id: 3, date: 1_700_000_000 + 400 * 60, from: "Me", outgoing: true, text: "never sent", details: LocalAgentMessageDetails(sending: true))
        environment.history = sent + [unsent]
        let exported = try XCTUnwrap(dispatcher.perform(action: "export_chat", params: ["chat": "-100", "limit": 400, "format": "json"]).get() as? [String: Any])
        XCTAssertEqual(exported["messages"] as? Int, 251, "its small number was taken for the oldest message, and the pages before it were never read")
        XCTAssertNil(exported["incomplete"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(exported["file"] as? String)))) as? [String: Any])
        let texts = try XCTUnwrap(object["messages"] as? [[String: Any]]).compactMap { $0["text"] as? String }
        XCTAssertEqual(texts.first, "line 101")
        XCTAssertEqual(texts.last, "never sent", "it is the newest by time, whatever its number")
        XCTAssertEqual(texts.filter { $0 == "never sent" }.count, 1)
        XCTAssertEqual(exported["to"] as? Int, Int(unsent.date))
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheFirstMessagesOfAChatTakeOneCallAndReadForward() throws {
        environment.history = (1 ... 250).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000 + Int32($0) * 60, from: "Bob", outgoing: false, text: "line \($0)") }
        let first = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "oldest": true, "limit": 3]).get() as? [String: Any])
        XCTAssertEqual((first["messages"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, ["line 1", "line 2", "line 3"])
        XCTAssertEqual(first["first"] as? Bool, true)
        XCTAssertEqual(first["next_after"] as? Int, 3)
        let next = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "after": 3, "limit": 2]).get() as? [String: Any])
        XCTAssertEqual((next["messages"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, ["line 4", "line 5"])
        XCTAssertNil(next["first"])
        let tail = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "after": 248, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((tail["messages"] as? [[String: Any]])?.count, 2)
        XCTAssertNil(tail["next_after"])
        XCTAssertNotNil(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "after": 9999]).failureValue)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("forward") || $0.hasPrefix("page") }, ["forward 3 -", "forward 2 3", "forward 5 248", "forward 20 9999"])
    }

    func testReadingForwardNeverGoesOnFromAnUnsentMessage() throws {
        let sent = (101 ... 110).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000 + Int32($0) * 60, from: "Bob", outgoing: false, text: "line \($0)") }
        environment.history = sent + [LocalAgentMessage(id: 3, date: 1_700_000_000 + 200 * 60, from: "Me", outgoing: true, text: "never sent", details: LocalAgentMessageDetails(sending: true))]
        let all = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "oldest": true, "limit": 11]).get() as? [String: Any])
        XCTAssertEqual((all["messages"] as? [[String: Any]])?.count, 11)
        XCTAssertEqual(all["next_after"] as? Int, 110, "the unsent message's number names another message on the server, or none")
    }

    func testADayInATopicIsFoundByReadingTheTopicBack() throws {
        let start: Int32 = 1_700_000_000
        environment.history = (1 ... 50).map { LocalAgentMessage(id: Int32($0), date: start + 20 * 86400 + Int32($0), from: "Bob", outgoing: false, text: "main \($0)") }
        let topic = (1 ... 250).map { LocalAgentMessage(id: Int32(1000 + $0), date: start + Int32($0) * 3600, from: "Bob", outgoing: false, text: "topic \($0)") }
        environment.topicHistory = [9: topic]
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(start + 100 * 3600)))
        let day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        let until = try XCTUnwrap(LocalAgentActionDispatcher.endOfDay(day))
        let found = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "topic": 9, "date": day, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual((found["messages"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, topic.filter { $0.date <= until }.suffix(5).map(\.text), "the day is looked for in the topic's own messages")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("page") }, [], "the chat outside the topic is never read on the way")
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("topic 9 page") }.prefix(3), ["topic 9 page 5 -", "topic 9 page 100 1246", "topic 9 page 100 1146"])
    }

    func testAFullPageThatEndsWithAnUnsentMessageStillSaysWhereToGoOn() throws {
        let start: Int32 = 1_700_000_000
        let sent = (1 ... 60).map { LocalAgentMessage(id: Int32(100 + $0), date: start + Int32($0), from: "Bob", outgoing: false, text: "line \($0)") }
        let unsent = LocalAgentMessage(id: 3, date: start + 3 * 86400, from: "Me", outgoing: true, text: "never sent", details: LocalAgentMessageDetails(sending: true))
        environment.history = sent + [unsent]
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(start)))
        let day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        let found = try XCTUnwrap(dispatcher.perform(action: "read_messages", params: ["chat": "-100", "date": day, "limit": 20]).get() as? [String: Any])
        XCTAssertEqual((found["messages"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, (42 ... 60).map { "line \($0)" }, "the message that was never sent was written after that day")
        XCTAssertEqual(found["next_before"] as? Int, 142, "the page was full, so the chat goes on before it")
    }

    func testADayIsFoundByReadingBackWhenTelegramCannotJumpToIt() throws {
        let start: Int32 = 1_700_000_000
        environment.history = (1 ... 250).map { LocalAgentMessage(id: Int32($0), date: start + Int32($0) * 3600, from: "Bob", outgoing: false, text: "line \($0)") }
        func day(_ timestamp: Int32) -> String {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        func expected(_ date: String, _ limit: Int) throws -> [String] {
            let until = try XCTUnwrap(LocalAgentActionDispatcher.endOfDay(date))
            return environment.history.filter { $0.date <= until }.suffix(limit).map(\.text)
        }
        func read(_ date: String, limit: Int = 5) -> Result<Any, LocalAgentActionError> {
            return dispatcher.perform(action: "read_messages", params: ["chat": "-100", "date": date, "limit": limit])
        }
        func texts(_ result: Result<Any, LocalAgentActionError>) throws -> [String] {
            return try XCTUnwrap((try result.get() as? [String: Any])?["messages"] as? [[String: Any]]).compactMap { $0["text"] as? String }
        }

        let far = day(start + 100 * 3600)
        XCTAssertEqual(try texts(read(far)), try expected(far, 5), "the first message after that day is found two pages back")
        XCTAssertEqual(try expected(far, 5).count, 5)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("page") }.prefix(3), ["page 5 -", "page 100 246", "page 100 146"])

        environment.calls = []
        let near = day(start + 246 * 3600 - 86400)
        XCTAssertEqual(try texts(read(near, limit: 30)), try expected(near, 30))
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("page") }.count, 2, "when the day ends inside the newest page, nothing more is read to find it: \(environment.calls)")

        XCTAssertEqual(try texts(read(day(start - 3 * 86400))), [], "the chat begins after that day: it was read back to its first message, so the day is known to be empty")

        environment.cutPages = ["146": 0]
        XCTAssertEqual(read(far).failureValue, .failed(LocalAgentActionDispatcher.dayNotFound), "the pages in between didn't load, so the day wasn't reached")
        environment.cutPages = [:]
        environment.pageProblems = ["146": .failed(TelegramAgentEnvironment.historyNotLoaded)]
        XCTAssertEqual(read(far).failureValue, .failed(LocalAgentActionDispatcher.dayNotFound))
        environment.pageProblems = [:]

        let until = try XCTUnwrap(LocalAgentActionDispatcher.endOfDay(far))
        let end = try XCTUnwrap(environment.history.first { $0.date > until }).id
        environment.strays = [end: 251]
        XCTAssertEqual(read(far).failureValue, .failed(LocalAgentActionDispatcher.dayNotFound), "the number found on the way names another message here (one of the group this chat was upgraded from), so what was read is not that day")
        environment.strays = [:]

        LocalAgentActionDispatcher.dayWalkPages = 1
        defer { LocalAgentActionDispatcher.dayWalkPages = 10 }
        XCTAssertEqual(read(far).failureValue, .failed(LocalAgentActionDispatcher.dayTooFar), "further back than is read to look for a day")
    }

    func testCurrentScreenAndProfilePhoto() throws {
        XCTAssertNotNil(dispatcher.perform(action: "current_screen", params: [:]).failureValue)
        environment.screen = LocalAgentScreen(kind: "profile", title: "Alice", chat: environment.alice, visibleText: ["Alice", "last seen recently"])
        let profile = try XCTUnwrap(dispatcher.perform(action: "current_screen", params: [:]).get() as? [String: Any])
        XCTAssertEqual(profile["screen"] as? String, "profile")
        XCTAssertEqual((profile["chat"] as? [String: Any])?["title"] as? String, "Alice")
        XCTAssertEqual((profile["relationship"] as? [String: Any])?["common_groups"] as? Int, 2)
        XCTAssertTrue((profile["hint"] as? String)?.contains("profile_photo") == true)
        XCTAssertEqual(profile["visible_text"] as? [String], ["Alice", "last seen recently"])

        environment.screen = LocalAgentScreen(kind: "chat", chat: environment.group, visibleMessages: [LocalAgentMessage(id: 3, date: 0, from: "Bob", outgoing: false, text: "hi")])
        let chat = try XCTUnwrap(dispatcher.perform(action: "current_screen", params: [:]).get() as? [String: Any])
        XCTAssertEqual((chat["visible_messages"] as? [[String: Any]])?.count, 1)
        XCTAssertNil(chat["relationship"])

        let blocked = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(blockedChats: ["@team"]) })
        let hidden = try XCTUnwrap(blocked.perform(action: "current_screen", params: [:]).get() as? [String: Any])
        XCTAssertNil(hidden["chat"])
        XCTAssertNil(hidden["visible_messages"])

        let photo = try XCTUnwrap(dispatcher.perform(action: "profile_photo", params: ["chat": "5"]).get() as? [String: Any])
        XCTAssertEqual((photo["data"] as? LocalAgentPayload)?.data(), Data([1, 2, 3]))
        _ = try dispatcher.perform(action: "profile_photo", params: [:]).get()
        XCTAssertNotNil(dispatcher.perform(action: "profile_photo", params: ["chat": "-100"]).failureValue)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("photo") }, ["photo Alice", "photo Saved Messages", "photo Team"])
    }

    func testRecentCallsAndVoiceChat() throws {
        let list = try XCTUnwrap(dispatcher.perform(action: "recent_calls", params: ["missed": true, "limit": 5]).get() as? [String: Any])
        XCTAssertEqual(list["count"] as? Int, 1)
        _ = try dispatcher.perform(action: "recent_calls", params: [:]).get()
        XCTAssertNotNil(dispatcher.perform(action: "recent_calls", params: ["limit": 0]).failureValue)
        _ = try dispatcher.perform(action: "voice_chat", params: ["chat": "5"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "voice_chat", params: [:]).failureValue)
        _ = try dispatcher.perform(action: "message_stats", params: ["chat": "5", "message_id": 7]).get()
        XCTAssertNotNil(dispatcher.perform(action: "message_stats", params: ["chat": "5"]).failureValue)
        _ = try dispatcher.perform(action: "join_voice_chat", params: ["chat": "5"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "join_voice_chat", params: [:]).failureValue)
        XCTAssertEqual(environment.calls, ["calls true 5", "calls false 20", "voice Alice", "post stats Alice 7", "join voice Alice"])
    }

    func testBatchRunsSeveralActionsAndReportsEach() throws {
        let reply = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": [
            ["name": "mcp__telegram__voice_chat", "arguments": ["chat": "5"]],
            ["name": "voice_chat", "arguments": [:]],
            ["name": "batch", "arguments": [:]],
            ["name": "recent_calls", "arguments": ["limit": 2]],
        ]]).get() as? [String: Any])
        let results = try XCTUnwrap(reply["results"] as? [[String: Any]])
        XCTAssertEqual(results.map { $0["ok"] as? Bool }, [true, false, false, true])
        XCTAssertEqual(reply["failed"] as? Int, 2)
        let stopped = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["stop_on_error": true, "calls": [["name": "voice_chat"], ["name": "recent_calls"]]]).get() as? [String: Any])
        XCTAssertEqual(stopped["ran"] as? Int, 1)
        XCTAssertNotNil(dispatcher.perform(action: "batch", params: ["calls": []]).failureValue)
        XCTAssertEqual(environment.calls, ["voice Alice", "calls false 2"])
    }

    func testStoriesPostAndDeleteWithValidation() throws {
        let image = Data([0xFF, 0xD8, 0xFF]).base64EncodedString()
        XCTAssertNotNil(dispatcher.perform(action: "post_story", params: ["path": "/w/s.jpg"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "post_story", params: ["path": "/w/s.jpg", "data": image, "privacy": "friends"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "post_story", params: ["path": "/w/s.jpg", "data": image, "hours": 7]).failureValue)
        _ = try dispatcher.perform(action: "post_story", params: ["path": "/w/s.jpg", "data": image, "caption": "Hi"]).get()
        _ = try dispatcher.perform(action: "post_story", params: ["path": "/w/s.png", "data": image, "privacy": "only_me", "hours": 6]).get()
        XCTAssertNotNil(dispatcher.perform(action: "delete_story", params: [:]).failureValue)
        _ = try dispatcher.perform(action: "delete_story", params: ["story_id": 5]).get()
        _ = try dispatcher.perform(action: "post_story", params: ["path": "/w/clip.mp4", "data": image]).get()
        XCTAssertNotNil(dispatcher.perform(action: "post_story", params: ["path": "/w/a.pdf", "data": image]).failureValue)
        XCTAssertEqual(environment.calls, ["story s.jpg contacts 24 Hi", "story s.png only_me 6 ", "delete story 5", "story clip.mp4 contacts 24 "])
        XCTAssertTrue(environment.confirmations.contains { $0.text.contains("visible to only you") })
    }

    func testReactionListNeedsAMessage() throws {
        let result = try XCTUnwrap(dispatcher.perform(action: "reaction_list", params: ["chat": "-100", "message_id": 4]).get() as? [String: Any])
        XCTAssertEqual(result["total"] as? Int, 2)
        XCTAssertNotNil(dispatcher.perform(action: "reaction_list", params: ["chat": "-100"]).failureValue)
    }

    func testUnpinAllAsksAndPassesTheTopic() throws {
        _ = try dispatcher.perform(action: "unpin_all", params: ["chat": "-100", "topic": 77]).get()
        XCTAssertEqual(environment.calls, ["unpin all -100 77"])
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "unpin_all", params: ["chat": "me"]).failureValue, .declined)
    }

    func testBotCommandsListOnlyForBots() throws {
        let result = try XCTUnwrap(dispatcher.perform(action: "bot_commands", params: ["chat": "@gif"]).get() as? [String: Any])
        XCTAssertEqual((result["commands"] as? [[String: String]])?.first?["command"], "/search")
        XCTAssertNotNil(dispatcher.perform(action: "bot_commands", params: ["chat": "@alice"]).failureValue)
    }

    func testLinksReceiptsAndCommonGroups() throws {
        let link = try XCTUnwrap(dispatcher.perform(action: "message_link", params: ["chat": "-1001234", "message_id": 3]).get() as? [String: Any])
        XCTAssertEqual(link["link"] as? String, "https://t.me/c/1234/3")
        XCTAssertNotNil(dispatcher.perform(action: "message_link", params: ["chat": "5", "message_id": 3]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "read_receipts", params: ["chat": "-100", "message_id": 3]).failureValue, "the unsupported default fails cleanly")
        let common = try XCTUnwrap(dispatcher.perform(action: "common_groups", params: ["user": "@alice"]).get() as? [String: Any])
        XCTAssertEqual((common["groups"] as? [[String: Any]])?.first?["title"] as? String, "Team")
        XCTAssertNotNil(dispatcher.perform(action: "common_groups", params: ["user": "-100"]).failureValue)
    }

    func testNameColor() throws {
        let current = try XCTUnwrap(dispatcher.perform(action: "name_color", params: [:]).get() as? [String: Any])
        XCTAssertEqual(current["color"] as? Int, 5)
        XCTAssertEqual((current["name_colors"] as? [[String: Any]])?.first?["name"] as? String, "red")
        XCTAssertNotNil(dispatcher.perform(action: "name_color", params: ["color": "purple"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "name_color", params: ["profile_color": 9]).failureValue)
        let same = try XCTUnwrap(dispatcher.perform(action: "name_color", params: ["color": "blue"]).get() as? [String: Any])
        XCTAssertEqual(same["changed"] as? Bool, false)
        _ = try dispatcher.perform(action: "name_color", params: ["color": "Green", "profile_color": "2"]).get()
        XCTAssertEqual(environment.calls.last, "color me 3 2")
        _ = try dispatcher.perform(action: "name_color", params: ["color": 8]).get()
        XCTAssertEqual(environment.calls.last, "color me 8 none")
    }

    func testAffiliatePrograms() throws {
        let joined = try XCTUnwrap(dispatcher.perform(action: "affiliate_programs", params: [:]).get() as? [String: Any])
        let first = try XCTUnwrap((joined["programs"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["commission"] as? String, "15%")
        XCTAssertEqual(first["earned_stars"] as? Int, 40)
        _ = try dispatcher.perform(action: "affiliate_programs", params: ["action": "suggested", "sort": "revenue"]).get()
        XCTAssertEqual(environment.calls.last, "affiliates true revenue")
        XCTAssertNotNil(dispatcher.perform(action: "affiliate_programs", params: ["sort": "name"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "affiliate_programs", params: ["action": "join", "bot": "-100"]).failureValue, "not a bot")
        let added = try XCTUnwrap(dispatcher.perform(action: "affiliate_programs", params: ["action": "join", "bot": "@gif"]).get() as? [String: Any])
        XCTAssertEqual((added["program"] as? [String: Any])?["link"] as? String, "https://t.me/gif?start=_tgr_y")
        XCTAssertNotNil(dispatcher.perform(action: "affiliate_programs", params: ["action": "leave", "bot": "other"]).failureValue)
        _ = try dispatcher.perform(action: "affiliate_programs", params: ["action": "leave", "bot": "@gif"]).get()
        XCTAssertEqual(environment.calls.last, "leave https://t.me/gif?start=_tgr_x")
    }

    func testStoryAlbums() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "story_albums", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["albums"] as? [[String: Any]])?.first?["title"] as? String, "Trips")
        XCTAssertNotNil(dispatcher.perform(action: "story_albums", params: ["action": "create"]).failureValue)
        _ = try dispatcher.perform(action: "story_albums", params: ["action": "create", "title": "Food", "story_ids": [3, 3, 4]]).get()
        XCTAssertEqual(environment.calls.last, "album create(title: \"Food\", stories: [3, 4])")
        XCTAssertNotNil(dispatcher.perform(action: "story_albums", params: ["action": "delete", "album": "Work"]).failureValue)
        _ = try dispatcher.perform(action: "story_albums", params: ["action": "delete", "album": "trips"]).get()
        XCTAssertEqual(environment.calls.last, "album delete(id: 11)")
        XCTAssertNotNil(dispatcher.perform(action: "story_albums", params: ["action": "add", "album": "11"]).failureValue)
        _ = try dispatcher.perform(action: "story_albums", params: ["action": "remove", "album": "11", "story_id": 2]).get()
        XCTAssertEqual(environment.calls.last, "album remove(id: 11, stories: [2])")
    }

    func testProfileExtras() throws {
        let tab = try XCTUnwrap(dispatcher.perform(action: "main_profile_tab", params: [:]).get() as? [String: Any])
        XCTAssertEqual(tab["tab"] as? String, "posts")
        XCTAssertNotNil(dispatcher.perform(action: "main_profile_tab", params: ["tab": "stories"]).failureValue)
        _ = try dispatcher.perform(action: "main_profile_tab", params: ["tab": "Gifts"]).get()
        XCTAssertEqual(environment.calls.last, "tab me gifts")
        XCTAssertNotNil(dispatcher.perform(action: "suggest_birthday", params: ["chat": "-100", "day": 1, "month": 2]).failureValue, "not a person")
        XCTAssertNotNil(dispatcher.perform(action: "suggest_birthday", params: ["chat": "5", "day": 31, "month": 2]).failureValue, "no Feb 31")
        _ = try dispatcher.perform(action: "suggest_birthday", params: ["chat": "5", "day": 29, "month": 2]).get()
        XCTAssertEqual(environment.calls.last, "birthday 5 29.2.-")
        let earned = try XCTUnwrap(dispatcher.perform(action: "revenue", params: [:]).get() as? [String: Any])
        XCTAssertEqual((earned["stars"] as? [String: Any])?["balance"] as? Double, 12)
        XCTAssertNil(earned["ton"])
        let botEarned = try XCTUnwrap(dispatcher.perform(action: "revenue", params: ["chat": "@gif"]).get() as? [String: Any])
        XCTAssertEqual((botEarned["chat"] as? [String: Any])?["id"] as? String, "7")
        XCTAssertNotNil(dispatcher.perform(action: "revenue", params: ["chat": "@alice"]).failureValue, "a person earns nothing to read")
        environment.earningsAccessByChat["-1001234"] = LocalAgentEarningsAccess(stars: false, ton: true)
        let tonOnly = try XCTUnwrap(dispatcher.perform(action: "revenue", params: ["chat": "-1001234"]).get() as? [String: Any])
        XCTAssertNil(tonOnly["stars"], "Stars earnings the user can't see aren't asked for")
        environment.notOwned = ["7"]
        let asked = environment.confirmations.count
        guard case .invalid = dispatcher.perform(action: "revenue", params: ["chat": "@gif"]).failureValue else {
            return XCTFail("someone else's bot is refused before anything loads")
        }
        XCTAssertEqual(environment.confirmations.count, asked, "a refused bot asks nothing")
        XCTAssertTrue("\(dispatcher.perform(action: "fact_check", params: ["chat": "-100", "message_id": 7, "text": "x"]).failureValue!)".contains("fact checkers"))
    }

    private func starsLedger(count: Int, newest: Date) -> [LocalAgentStarsTransaction] {
        let alice = LocalAgentChat(id: "5", title: "Alice", kind: .user, username: "alice", unread: nil)
        let bob = LocalAgentChat(id: "8", title: "=HYPERLINK(\"x\")", kind: .user, username: nil, unread: nil)
        return (0 ..< count).map { index in
            let date = Int32(newest.timeIntervalSince1970) - Int32(index) * 3600
            var item = LocalAgentStarsTransaction(id: "t\(index)", date: date, nanos: (index % 2 == 0 ? 10 : -3) * LocalAgentStarsTransaction.nanosPerUnit, counterparty: index % 3 == 0 ? bob : alice, title: index == 1 ? "Pro plan, \"yearly\"" : nil, kind: index % 2 == 0 ? "payment" : "refund", messageId: index == 1 ? 77 : nil)
            if index == 4 {
                item.counterparty = nil
                item.hiddenCounterparty = true
            }
            if index == 5 {
                item.failed = true
            }
            return item
        }
    }

    func testStarsHistoryOfAnOwnedBotPagesFiltersAndHidesBlockedPeople() throws {
        let newest = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        environment.starsLedger = starsLedger(count: 300, newest: newest)
        let first = try XCTUnwrap(dispatcher.perform(action: "stars_history", params: ["chat": "@gif", "limit": 10]).get() as? [String: Any])
        XCTAssertEqual(environment.calls.last, "stars 7 stars all")
        XCTAssertEqual((first["chat"] as? [String: Any])?["id"] as? String, "7")
        XCTAssertEqual((first["transactions"] as? [[String: Any]])?.map { $0["id"] as? String }, (0 ..< 10).map { "t\($0)" })
        XCTAssertEqual(first["more"] as? Bool, true)
        XCTAssertEqual(first["next_offset"] as? Int, 10)
        XCTAssertEqual(first["hidden"] as? Int, 1)
        XCTAssertEqual(environment.starsLoaded.last, 25, "one page is enough for 11 transactions")
        let second = try XCTUnwrap(dispatcher.perform(action: "stars_history", params: ["chat": "@gif", "offset": 10, "limit": 10]).get() as? [String: Any])
        XCTAssertEqual((second["transactions"] as? [[String: Any]])?.first?["id"] as? String, "t10")
        XCTAssertEqual(((second["transactions"] as? [[String: Any]])?.first?["with"] as? [String: Any])?["id"] as? String, "5")

        let range = try XCTUnwrap(dispatcher.perform(action: "stars_history", params: ["chat": "-100", "direction": "Incoming", "from_date": "2026-03-05", "until_date": "2026-03-06", "limit": 100]).get() as? [String: Any])
        XCTAssertEqual(environment.calls.last, "stars -100 stars incoming")
        XCTAssertEqual((range["transactions"] as? [[String: Any]])?.count, 24)
        XCTAssertNil(range["more"])
        XCTAssertLessThan(try XCTUnwrap(environment.starsLoaded.last), 150, "paging stops once it passes from_date")

        _ = try dispatcher.perform(action: "stars_history", params: ["chat": "me", "currency": "TON"]).get()
        XCTAssertEqual(environment.calls.last, "stars me ton all")
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["chat": "@alice"]).failureValue, "a person's Stars are theirs")
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["currency": "eur"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["from_date": "2026-03-07", "until_date": "2026-03-01"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["from_date": "March"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "stars_history", params: ["offset": 950, "limit": 100]).failureValue)
        XCTAssertEqual(environment.confirmations.count, 3, "a bot's, channel's or group's ledger asks; the user's own doesn't")
        _ = try dispatcher.perform(action: "stars_history", params: [:]).get()
        XCTAssertEqual(environment.confirmations.count, 3)
        XCTAssertTrue(environment.starsTimeouts.allSatisfy { $0 <= LocalAgentActionDispatcher.starsReadBudget })

        let guarded = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false, blockedChats: ["5"]) })
        let redacted = try XCTUnwrap(guarded.perform(action: "stars_history", params: ["chat": "@gif", "limit": 3]).get() as? [String: Any])
        let rows = try XCTUnwrap(redacted["transactions"] as? [[String: Any]])
        XCTAssertEqual(rows[1]["with"] as? String, "hidden")
        XCTAssertEqual(rows[1]["amount"] as? Int, -3, "a hidden row keeps its amount so totals still add up")
        XCTAssertNil(rows[1]["title"])
        XCTAssertNil(rows[1]["kind"])
        XCTAssertNil(rows[1]["message_id"])
        XCTAssertEqual(redacted["hidden"] as? Int, 2)

        environment.earningsAccessByChat["-1001234"] = LocalAgentEarningsAccess(stars: false, ton: true)
        let starsRefused = "\(dispatcher.perform(action: "stars_history", params: ["chat": "-1001234"]).failureValue!)"
        XCTAssertTrue(starsRefused.contains("currency ton works"), starsRefused)
        _ = try dispatcher.perform(action: "stars_history", params: ["chat": "-1001234", "currency": "ton"]).get()
        XCTAssertEqual(environment.calls.last, "stars -1001234 ton all")
        environment.notOwned = ["7"]
        let loads = environment.calls.count
        guard case .invalid = dispatcher.perform(action: "stars_history", params: ["chat": "@gif"]).failureValue else {
            return XCTFail("someone else's bot is refused")
        }
        XCTAssertEqual(environment.calls.count, loads, "nothing loads for a bot the user doesn't own")
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "stars_history", params: ["chat": "-100"]).failureValue, .declined)
        XCTAssertNotNil(try? dispatcher.perform(action: "stars_history", params: [:]).get(), "the user's own history never asks")
    }

    func testStarsAmountsStayExact() {
        XCTAssertEqual(LocalAgentActionDispatcher.amountText(10 * LocalAgentStarsTransaction.nanosPerUnit), "10")
        XCTAssertEqual(LocalAgentActionDispatcher.amountText(-1_500_000_000), "-1.5")
        XCTAssertEqual(LocalAgentActionDispatcher.amountText(1), "0.000000001")
        XCTAssertEqual(LocalAgentActionDispatcher.amountText(-20_000_000), "-0.02")
        XCTAssertEqual(LocalAgentActionDispatcher.amountValue(7 * LocalAgentStarsTransaction.nanosPerUnit) as? Int, 7)
        XCTAssertEqual(LocalAgentActionDispatcher.amountValue(2_500_000_000) as? Double, 2.5)
    }

    func testStarsLoadingFitsTheHarnessBudgetAfterApproval() {
        let saved = LocalAgentActionDispatcher.starsExportBudget
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stars-\(UUID().uuidString)")
        defer {
            LocalAgentActionDispatcher.starsExportBudget = saved
            try? FileManager.default.removeItem(at: directory)
        }
        environment.exportDirectory = directory
        LocalAgentActionDispatcher.starsExportBudget = 2
        guard case let .failed(text) = dispatcher.perform(action: "export_stars_history", params: [:]).failureValue else {
            return XCTFail("an approval that used up the budget must not start loading")
        }
        XCTAssertTrue(text.contains("call again"), text)
        XCTAssertTrue(environment.starsTimeouts.isEmpty)
        LocalAgentActionDispatcher.starsExportBudget = 30
        _ = dispatcher.perform(action: "export_stars_history", params: [:])
        XCTAssertLessThanOrEqual(try XCTUnwrap(environment.starsTimeouts.last), 30)
    }

    func testStarsExportWritesACSVThatSpreadsheetsCannotRunAsFormulas() throws {
        let newest = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        environment.starsLedger = starsLedger(count: 300, newest: newest)
        XCTAssertEqual(dispatcher.perform(action: "export_stars_history", params: ["chat": "@gif"]).failureValue, .failed("exporting is not supported here"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stars-\(UUID().uuidString)")
        environment.exportDirectory = directory
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let exported = try XCTUnwrap(dispatcher.perform(action: "export_stars_history", params: ["chat": "@gif"]).get() as? [String: Any])
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.confirmations[0].text.contains("“GIF”"))
        XCTAssertEqual(exported["transactions"] as? Int, 300)
        XCTAssertEqual(exported["total_in"] as? Int, 1500)
        XCTAssertEqual(exported["total_out"] as? Int, -447, "the failed refund is left out")
        XCTAssertEqual(exported["net"] as? Int, 1053)
        XCTAssertNil(exported["incomplete"])
        let file = try XCTUnwrap(exported["file"] as? String)
        XCTAssertTrue(file.hasSuffix(".csv"))
        XCTAssertTrue((file as NSString).lastPathComponent.hasPrefix("GIF Stars "))
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        XCTAssertEqual(Array(data.prefix(3)), [0xEF, 0xBB, 0xBF], "Excel reads the names as UTF-8 only with a BOM")
        let csv = try XCTUnwrap(String(data: data.dropFirst(3), encoding: .utf8))
        let lines = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 301)
        XCTAssertEqual(lines[0], "date,unix_time,amount,currency,direction,counterparty,counterparty_id,username,kind,title,status,message_id,transaction_id")
        XCTAssertTrue(lines[1].hasPrefix("2026-03-10 12:00:00,"))
        XCTAssertTrue(lines[1].contains(",10,Stars,in,\"'=HYPERLINK(\"\"x\"\")\",8,,payment,,done,,t0"), lines[1])
        XCTAssertTrue(lines[2].contains(",-3,Stars,out,Alice,5,alice,refund,\"Pro plan, \"\"yearly\"\"\",done,77,t1"), lines[2])
        XCTAssertTrue(lines[5].hasSuffix(",10,Stars,in,hidden,,,,,done,,t4"), lines[5])
        XCTAssertTrue(lines[6].contains(",failed,"), lines[6])

        let limited = try XCTUnwrap(dispatcher.perform(action: "export_stars_history", params: ["chat": "@gif", "direction": "outgoing", "limit": 20]).get() as? [String: Any])
        XCTAssertEqual(limited["transactions"] as? Int, 20)
        XCTAssertNotNil(limited["incomplete"])
        XCTAssertEqual(environment.calls.last, "stars 7 stars outgoing")

        environment.starsLedger = []
        XCTAssertNotNil(dispatcher.perform(action: "export_stars_history", params: [:]).failureValue, "nothing to export")
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "export_stars_history", params: [:]).failureValue, .declined)
    }

    func testSoundsAndContactPhotos() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "notification_sounds", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["sounds"] as? [[String: Any]])?.first?["id"] as? String, "99")
        XCTAssertNotNil(dispatcher.perform(action: "notification_sounds", params: ["action": "use", "chat": "5", "sound": "Bell"]).failureValue)
        _ = try dispatcher.perform(action: "notification_sounds", params: ["action": "use", "chat": "5", "sound": "ping"]).get()
        XCTAssertEqual(environment.calls.last, "sound 5 99")
        XCTAssertNotNil(dispatcher.perform(action: "notification_sounds", params: ["action": "upload"]).failureValue)
        _ = try dispatcher.perform(action: "notification_sounds", params: ["action": "upload", "data": Data([1, 2, 3]).base64EncodedString(), "name": "tone.mp3"]).get()
        XCTAssertEqual(environment.calls.last, "upload tone 3")
        XCTAssertNotNil(dispatcher.perform(action: "contact_photo", params: ["chat": "-100", "action": "reset"]).failureValue, "not a person")
        XCTAssertNotNil(dispatcher.perform(action: "contact_photo", params: ["chat": "5"]).failureValue, "needs an image")
        _ = try dispatcher.perform(action: "contact_photo", params: ["chat": "5", "action": "suggest", "data": Data([1]).base64EncodedString(), "name": "a.png"]).get()
        XCTAssertEqual(environment.calls.last, "contact photo 5 suggest a.png")
        _ = try dispatcher.perform(action: "contact_photo", params: ["chat": "5", "action": "reset"]).get()
        XCTAssertEqual(environment.calls.last, "contact photo 5 reset -")
    }

    func testMyStickerSets() throws {
        let png = Data([1, 2]).base64EncodedString()
        let listed = try XCTUnwrap(dispatcher.perform(action: "my_sticker_sets", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["sets"] as? [[String: Any]])?.first?["link"] as? String, "https://t.me/addstickers/cats_by_me")
        XCTAssertNotNil(dispatcher.perform(action: "my_sticker_sets", params: ["action": "create", "title": "Dogs"]).failureValue, "needs an image")
        XCTAssertNotNil(dispatcher.perform(action: "my_sticker_sets", params: ["action": "create", "title": "Dogs", "data": png, "name": "a.jpg"]).failureValue, "not png")
        XCTAssertNotNil(dispatcher.perform(action: "my_sticker_sets", params: ["action": "create", "title": "Dogs", "short_name": "1bad", "data": png, "name": "a.png"]).failureValue)
        let created = try XCTUnwrap(dispatcher.perform(action: "my_sticker_sets", params: ["action": "create", "title": "Dogs", "kind": "emoji", "data": png, "name": "a.png", "emoji": "🐶🐕"]).get() as? [String: Any])
        XCTAssertEqual(environment.calls.last, "create Dogs - true a.png 🐶🐕")
        XCTAssertEqual((created["set"] as? [String: Any])?["kind"] as? String, "emoji")
        XCTAssertNotNil(dispatcher.perform(action: "my_sticker_sets", params: ["action": "add", "set": "dogs", "data": png, "name": "b.webp"]).failureValue, "unknown set")
        _ = try dispatcher.perform(action: "my_sticker_sets", params: ["action": "add", "set": "Cats", "data": png, "name": "b.webp"]).get()
        XCTAssertEqual(environment.calls.last, "add cats_by_me b.webp 🙂")
        _ = try dispatcher.perform(action: "my_sticker_sets", params: ["action": "delete", "set": "cats_by_me"]).get()
        XCTAssertEqual(environment.calls.last, "delete cats_by_me")
    }

    func testImportChat() throws {
        let private1 = Data("[1/2/26, 10:00] Bob: hi\n[1/2/26, 10:01] Me: hey".utf8).base64EncodedString()
        let group = Data("1/2/26, 10:00 - Ann: hi".utf8).base64EncodedString()
        XCTAssertNotNil(dispatcher.perform(action: "import_chat", params: ["chat": "5"]).failureValue, "needs a file")
        XCTAssertNotNil(dispatcher.perform(action: "import_chat", params: ["chat": "-1001234", "data": group, "name": "_chat.txt"]).failureValue, "not into a channel")
        XCTAssertNotNil(dispatcher.perform(action: "import_chat", params: ["chat": "-100", "data": private1, "name": "_chat.txt"]).failureValue, "private export into a group")
        _ = try dispatcher.perform(action: "import_chat", params: ["chat": "-100", "data": group, "name": "_chat.txt"]).get()
        XCTAssertTrue(environment.confirmations.last?.text.contains("Old messages keep their dates.") == true)
        XCTAssertEqual(environment.calls.last, "import -100 _chat.txt 23")
    }

    func testCommunities() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "communities", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["communities"] as? [[String: Any]])?.count, 1)
        let chats = try XCTUnwrap(dispatcher.perform(action: "communities", params: ["action": "chats", "community": "makers"]).get() as? [String: Any])
        XCTAssertEqual((chats["chats"] as? [[String: Any]])?.first?["visible"] as? Bool, true)
        XCTAssertNotNil(dispatcher.perform(action: "communities", params: ["action": "chats", "community": "nope"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "communities", params: ["action": "create", "chat": "-100"]).failureValue, "needs a title")
        XCTAssertNotNil(dispatcher.perform(action: "communities", params: ["action": "collapse", "community": "Makers"]).failureValue, "needs collapsed")
        _ = try dispatcher.perform(action: "communities", params: ["action": "collapse", "community": "Makers", "collapsed": true]).get()
        XCTAssertTrue(environment.calls.last?.hasPrefix("community collapse") == true)
    }

    func testMyBots() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "my_bots", params: [:]).get() as? [String: Any])
        XCTAssertEqual((listed["bots"] as? [[String: Any]])?.first?["about"] as? String, "Helps with Gram")
        XCTAssertTrue(environment.calls.isEmpty, "listing changes nothing")
        XCTAssertNotNil(dispatcher.perform(action: "my_bots", params: ["bot": "@someone_else_bot", "name": "X"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "my_bots", params: ["bot": "@gram_helper_bot", "name": String(repeating: "n", count: 65)]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "my_bots", params: ["bot": "@gram_helper_bot", "about": String(repeating: "a", count: 121)]).failureValue)
        let changed = try XCTUnwrap(dispatcher.perform(action: "my_bots", params: ["bot": "@Gram_Helper_Bot", "name": "Gram Pal", "about": "Your Gram buddy"]).get() as? [String: Any])
        XCTAssertEqual(changed["name"] as? String, "Gram Pal")
        XCTAssertEqual(environment.calls, ["bot 77 name(\"Gram Pal\")", "bot 77 about(\"Your Gram buddy\")"])
    }

    func testNetworkUsage() throws {
        let usage = try XCTUnwrap(dispatcher.perform(action: "network_usage", params: [:]).get() as? [String: Any])
        XCTAssertEqual(usage["total_bytes"] as? Int64, 2_002_200)
        XCTAssertEqual((usage["categories"] as? [[String: Any]])?.map { $0["category"] as? String }, ["calls", "photos"])
        XCTAssertNotNil(usage["since"])
        XCTAssertTrue(environment.calls.isEmpty, "reading changes nothing")
        _ = try dispatcher.perform(action: "network_usage", params: ["reset": true]).get()
        XCTAssertEqual(environment.calls, ["network reset"])
    }

    func testShareLiveLocation() throws {
        XCTAssertNotNil(dispatcher.perform(action: "share_live_location", params: ["chat": "5"]).failureValue, "needs coordinates")
        XCTAssertNotNil(dispatcher.perform(action: "share_live_location", params: ["chat": "5", "latitude": 95, "longitude": 10]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "share_live_location", params: ["chat": "5", "latitude": 52.5, "longitude": 13.4, "minutes": "30"]).failureValue)
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "latitude": 52.5, "longitude": 13.4, "minutes": "60"]).get()
        XCTAssertEqual(environment.calls.last, "live 5 52.5,13.4 3600")
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "action": "update", "latitude": "52.6", "longitude": "13.5"]).get()
        XCTAssertEqual(environment.calls.last, "live move 5 52.6,13.5")
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "action": "stop"]).get()
        XCTAssertEqual(environment.calls.last, "live stop 5")
    }

    func testProfileMusic() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "profile_music", params: [:]).get() as? [String: Any])
        XCTAssertEqual(listed["count"] as? Int, 3)
        XCTAssertTrue(environment.calls.isEmpty)
        let added = try XCTUnwrap(dispatcher.perform(action: "profile_music", params: ["chat": "5", "message_id": 42]).get() as? [String: Any])
        XCTAssertEqual(added["added"] as? String, "Queen – Bohemian Rhapsody")
        XCTAssertEqual(environment.calls.last, "music add 5 42")
        _ = try dispatcher.perform(action: "profile_music", params: ["chat": "5", "message_id": 42, "remove": true]).get()
        XCTAssertEqual(environment.calls.last, "music remove 5 42")
        XCTAssertNotNil(dispatcher.perform(action: "profile_music", params: ["chat": "5"]).failureValue, "needs the message")
    }

    func testPersonalChannel() throws {
        let listed = try XCTUnwrap(dispatcher.perform(action: "personal_channel", params: [:]).get() as? [String: Any])
        XCTAssertEqual(listed["current"] as? String, "none")
        XCTAssertEqual((listed["channels"] as? [[String: Any]])?.first?["subscribers"] as? Int, 1200)
        XCTAssertTrue(environment.calls.isEmpty, "listing changes nothing")
        XCTAssertNotNil(dispatcher.perform(action: "personal_channel", params: ["channel": "@someone_elses"]).failureValue)
        _ = try dispatcher.perform(action: "personal_channel", params: ["channel": "@GramNews"]).get()
        XCTAssertEqual(environment.calls.last, "personal -1001")
        let current = try XCTUnwrap(dispatcher.perform(action: "personal_channel", params: [:]).get() as? [String: Any])
        XCTAssertEqual((current["current"] as? [String: Any])?["title"] as? String, "Gram News")
        _ = try dispatcher.perform(action: "personal_channel", params: ["channel": "none"]).get()
        XCTAssertEqual(environment.calls.last, "personal none")
    }

    func testQRCode() throws {
        XCTAssertEqual(LocalAgentActionDispatcher.qrLink("t.me/durov"), "https://t.me/durov")
        XCTAssertEqual(LocalAgentActionDispatcher.qrLink("@durov"), "https://t.me/durov")
        XCTAssertNil(LocalAgentActionDispatcher.qrLink("javascript:alert(1)"))
        XCTAssertNil(LocalAgentActionDispatcher.qrLink("just words"))
        let sent = try XCTUnwrap(dispatcher.perform(action: "qr_code", params: ["link": "https://gram.org", "chat": "5"]).get() as? [String: Any])
        XCTAssertEqual(sent["link"] as? String, "https://gram.org")
        XCTAssertTrue(environment.calls.contains("qr https://gram.org"))
        XCTAssertNotNil(dispatcher.perform(action: "qr_code", params: [:]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "qr_code", params: ["link": "ftp://x"]).failureValue)
    }

    func testMacLocation() throws {
        let here = try XCTUnwrap(dispatcher.perform(action: "my_location", params: [:]).get() as? [String: Any])
        XCTAssertEqual(here["latitude"] as? Double, 51.5)
        XCTAssertEqual(here["accuracy_m"] as? Int, 35)
        let shared = try XCTUnwrap(dispatcher.perform(action: "share_live_location", params: ["chat": "5", "here": true, "minutes": "15"]).get() as? [String: Any])
        XCTAssertEqual(Array(environment.calls.suffix(2)), ["live 5 51.5,-0.12 900", "follow 5 until"])
        XCTAssertEqual(shared["following"] as? Bool, true)
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "here": true, "follow": false, "minutes": "until_off"]).get()
        XCTAssertEqual(environment.calls.last, "live 5 51.5,-0.12 2147483647")
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "latitude": 1, "longitude": 2]).get()
        XCTAssertFalse(environment.calls.last?.hasPrefix("follow") ?? true, "typed coordinates never follow the Mac")
        XCTAssertEqual(LocalAgentLiveLocationFollowers.distance((51.5, -0.12), (51.5009, -0.12)), 100, accuracy: 1)
        environment.macLocationResult = .unavailable("Location Services are off on this Mac")
        XCTAssertEqual(dispatcher.perform(action: "my_location", params: [:]).failureValue, .failed("Location Services are off on this Mac"))
        XCTAssertNotNil(dispatcher.perform(action: "share_live_location", params: ["chat": "5", "here": true, "minutes": "15"]).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "send_location", params: ["chat": "5"]).failureValue, "needs coordinates or here")
    }

    func testOpenInAppRefusesSecurityLinks() throws {
        for link in ["tg://settings/privacy", "tg://settings", "https://t.me/durov/5", "tg://resolve?domain=gif&start=x", "t.me/addstickers/Animals"] {
            XCTAssertNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
        }
        for link in ["tg://login?code=12345", "https://t.me/login/12345", "tg://settings/privacy/two_step", "tg://settings/password", "tg://passport?bot_id=1", "tg://proxy?server=x", "https://t.me/socks?server=x", "tg://settings/change_number", "tg://settings/enable_log", "https://example.com", "javascript:alert(1)", ""] {
            XCTAssertNotNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
        }
        _ = try dispatcher.perform(action: "open_in_app", params: ["link": "tg://settings/notifications"]).get()
        XCTAssertNotNil(dispatcher.perform(action: "open_in_app", params: ["link": "tg://login?code=1"]).failureValue)
        for link in ["tg://resolve?domain=telegrampassport&scope=a", "tg://lo%67in?code=1", "http://telegram.me/login/1"] {
            XCTAssertNotNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
        }
        for link in ["tg://openmessage?user_id=42", "tg://user?id=42", "TG://chat?id=42"] {
            XCTAssertNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
            XCTAssertNotNil(dispatcher.perform(action: "open_in_app", params: ["link": link]).failureValue, link)
        }
        for link in ["tg://socks5?server=1.2.3.4&port=1080", "tg://loginx?code=1", "tg://login-qr?code=1", "tg://passportx?bot_id=1", "tg://setlanguagex?lang=evil", "tg://confirmphonex?phone=1&hash=2", "tg://oauth?token=abc", "https://t.me/socks5?server=1.2.3.4&port=1080", "https://t.me/proxyfoo?server=1.2.3.4&port=443&secret=00112233445566778899aabbccddeeff", "https://t.me/confirmphonex?phone=1&hash=2", "https://proxy.t.me/?server=1.2.3.4&port=443", "tg://settings/devices/terminate-sessions", "tg://settings/data/proxy", "tg://settings/data/proxy/add", "tg://ton-connect?v=2&id=abc&r=%7B%7D", "tg://resolve?domain=sendgrams&startapp=tonconnect-abc", "tg://privatepost?channel=99999999999999999999&post=1", "tg://sendgrams?to=EQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM9c&amount=5", "HTTPS://T.ME/proxy?server=1.2.3.4&port=443"] {
            XCTAssertNotNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
            XCTAssertNotNil(dispatcher.perform(action: "open_in_app", params: ["link": link]).failureValue, link)
        }
        for link in ["https://t.me/durov?start=login", "https://t.me/email", "https://t.me/addstickers/login", "https://t.me/proxyme", "tg://settings/devices", "tg://resolve?domain=durov&start=login", "tg://privatepost?channel=1234567890&post=5", "https://t.me/c/1234567890/5"] {
            XCTAssertNil(LocalAgentActionDispatcher.appLinkProblem(link), link)
            XCTAssertNil(LocalAgentActionDispatcher.chatAppLinkProblem(link), link)
        }
        XCTAssertNotNil(dispatcher.perform(action: "open_in_app", params: ["link": "t.me/nosuchbot"]).failureValue)
        _ = try dispatcher.perform(action: "open_in_app", params: ["link": "t.me/team"]).get()
        XCTAssertEqual(environment.calls, ["open tg://settings/notifications", "open t.me/team"])
    }

    func testAddContactRejectsBots() {
        XCTAssertEqual(dispatcher.perform(action: "add_contact", params: ["user": "@gif", "first_name": "GIF"]).failureValue, .invalid("bots can't be saved as contacts"))
    }

    func testUnsupportedEnvironmentFailsCleanly() {
        let full = LocalAgentPermissions(fullAccess: true)
        XCTAssertNotNil(dispatcher.perform(action: "my_profile", params: [:], permissions: full).failureValue)
        XCTAssertNotNil(dispatcher.perform(action: "list_topics", params: ["chat": "-100"], permissions: full).failureValue)
    }
}

extension Result {
    var failureValue: Failure? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}
