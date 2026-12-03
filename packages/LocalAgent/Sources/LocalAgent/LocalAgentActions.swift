import Localization
import Foundation
import LockdownMode

public extension LocalAgentEnvironment {
    var passcodeGate: LocalAgentPasscodeGate {
        return .shared
    }

    func postingProblem(_ chat: LocalAgentChat) -> String? {
        return nil
    }

    func handOff(_ confirmation: LocalAgentConfirmation) -> Bool {
        return false
    }
}

public protocol LocalAgentEnvironment: LocalAgentAppearanceEnvironment, LocalAgentInsightsEnvironment, LocalAgentStoriesEnvironment, LocalAgentAccountEnvironment, LocalAgentHousekeepingEnvironment, LocalAgentContactsEnvironment, LocalAgentBotsEnvironment, LocalAgentGroupsEnvironment, LocalAgentCommentsEnvironment, LocalAgentGiftsEnvironment, LocalAgentReadingEnvironment, LocalAgentListsEnvironment, LocalAgentBusinessEnvironment, LocalAgentChannelMessagesEnvironment, LocalAgentJoinRequestsEnvironment, LocalAgentAdminEnvironment, LocalAgentMiniAppsEnvironment, LocalAgentFolderLinksEnvironment, LocalAgentStoryArchiveEnvironment, LocalAgentStorageEnvironment, LocalAgentInviteLinksEnvironment, LocalAgentReportEnvironment, LocalAgentLiveLocationEnvironment, LocalAgentChatCleanupEnvironment, LocalAgentAppSettingsEnvironment, LocalAgentChatTranslationEnvironment, LocalAgentChatToolsEnvironment, LocalAgentChatSettingsEnvironment, LocalAgentNameColorEnvironment, LocalAgentAffiliateEnvironment, LocalAgentProfileExtrasEnvironment, LocalAgentSoundsEnvironment, LocalAgentStickerSetEnvironment, LocalAgentChatImportEnvironment, LocalAgentCommunitiesEnvironment, LocalAgentMyBotsEnvironment, LocalAgentNetworkUsageEnvironment, LocalAgentMacLocationEnvironment, LocalAgentQRCodeEnvironment, LocalAgentPersonalChannelEnvironment, LocalAgentProfileMusicEnvironment, LocalAgentScreenEnvironment, LocalAgentSwitchAccountEnvironment, LocalAgentQuickReactionEnvironment, LocalAgentProfilePhotosEnvironment, LocalAgentArchiveSettingsEnvironment, LocalAgentFolderOrderEnvironment, LocalAgentSavedStickersEnvironment, LocalAgentCloseFriendsEnvironment, LocalAgentPrivacyExceptionsEnvironment, LocalAgentFrequentContactsEnvironment, LocalAgentCallHistoryEnvironment, LocalAgentStoryStealthEnvironment, LocalAgentStickerOrderEnvironment, LocalAgentMentionsEnvironment, LocalAgentMutedChatsEnvironment, LocalAgentScreenshotEnvironment, LocalAgentShortcutsEnvironment, LocalAgentWidgetsEnvironment, LocalAgentPlayerEnvironment, LocalAgentStarsSubscriptionsEnvironment, LocalAgentStarsHistoryEnvironment, LocalAgentMessageCountsEnvironment, LocalAgentPeopleInsightEnvironment, LocalAgentAudienceEnvironment, LocalAgentLookupsEnvironment, LocalAgentDownloadsEnvironment, LocalAgentCallControlEnvironment, LocalAgentSettingsSearchEnvironment, LocalAgentDraftEnvironment, LocalAgentDefaultAutoDeleteEnvironment, LocalAgentWebSessionsEnvironment, LocalAgentChatFocusEnvironment, LocalAgentProfileOpenEnvironment, LocalAgentNavigationEnvironment, LocalAgentAccountListsEnvironment, LocalAgentReactionNotificationsEnvironment, LocalAgentFeaturedAndReceiptEnvironment, LocalAgentDownloadStartEnvironment, LocalAgentDoNotTranslateEnvironment, LocalAgentViewerEnvironment, LocalAgentRecognizeTextEnvironment, LocalAgentFolderLinkAndStickersEnvironment, LocalAgentStorySearchEnvironment, LocalAgentAppIconEnvironment, LocalAgentMemberTagEnvironment, LocalAgentUsernamesEnvironment, LocalAgentGlobalPrivacyEnvironment, LocalAgentAppearanceExtrasEnvironment, LocalAgentChatExportHtmlEnvironment, LocalAgentCommunityRequestsEnvironment, LocalAgentNewsFeedbackEnvironment, LocalAgentSelectMessagesEnvironment, LocalAgentCustomEmojiEnvironment, LocalAgentUIControlEnvironment, LocalAgentLoomEnvironment, LocalAgentAddonEnvironment {
    var passcodeGate: LocalAgentPasscodeGate { get }
    func resolveChat(_ reference: String) -> LocalAgentChat?
    func resolveUsername(_ name: String) -> LocalAgentChat?
    func recentChats(limit: Int) -> [LocalAgentChat]
    func messages(in chat: LocalAgentChat, limit: Int) -> [LocalAgentMessage]
    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?) -> [LocalAgentMessage]
    func unreadCount() -> (messages: Int32, chats: Int32)
    func searchMessages(_ query: String, in chat: LocalAgentChat?, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)]
    func chatInfo(_ chat: LocalAgentChat) -> [String: Any]
    func news(_ feed: LocalAgentNewsFeed, limit: Int, unreadOnly: Bool) -> [LocalAgentPost]?
    func searchNews(_ query: String, limit: Int) -> [LocalAgentPost]?
    func searchPosts(_ query: String, limit: Int) -> (posts: [LocalAgentPost], remaining: Int32?)?
    func openChat(_ chat: LocalAgentChat) -> Bool
    func openInvoiceCheckout(_ messageId: Int32, in chat: LocalAgentChat) -> String?
    func draft(_ text: String, in chat: LocalAgentChat) -> Bool
    func send(_ text: String, to chat: LocalAgentChat) -> Bool
    func send(_ text: String, to chat: LocalAgentChat, options: LocalAgentSendOptions) -> Bool
    func messageEffects() -> [String]?
    func edit(_ messageId: Int32, in chat: LocalAgentChat, text: String) -> String?
    func delete(_ messageIds: [Int32], in chat: LocalAgentChat, forEveryone: Bool) -> Bool
    func forward(_ messageIds: [Int32], from source: LocalAgentChat, to target: LocalAgentChat) -> Bool
    func forward(_ messageIds: [Int32], from source: LocalAgentChat, to target: LocalAgentChat, hideNames: Bool, hideCaptions: Bool, silent: Bool) -> Bool
    func react(_ messageId: Int32, in chat: LocalAgentChat, emoji: String?) -> Bool
    func pin(_ messageId: Int32, in chat: LocalAgentChat, unpin: Bool, silent: Bool) -> String?
    func markRead(_ chat: LocalAgentChat) -> Bool
    func mute(_ chat: LocalAgentChat, minutes: Int?) -> Bool
    func archive(_ chat: LocalAgentChat, archived: Bool) -> Bool
    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome
    func handOff(_ confirmation: LocalAgentConfirmation) -> Bool
    func archivedChats(limit: Int) -> [LocalAgentChat]
    func folders() -> [LocalAgentFolder]?
    func chats(inFolder id: Int32, limit: Int) -> [LocalAgentChat]?
    func searchMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)]
    func searchPublic(_ query: String, limit: Int) -> [(chat: LocalAgentChat, subscribers: Int32?)]?
    func contacts(limit: Int) -> [LocalAgentPerson]?
    func members(of chat: LocalAgentChat, query: String?, adminsOnly: Bool, limit: Int) -> [LocalAgentPerson]?
    func join(_ chat: LocalAgentChat) -> String?
    func leave(_ chat: LocalAgentChat) -> Bool
    func pinChat(_ chat: LocalAgentChat, pinned: Bool) -> String?
    func createFolder(title: String, emoji: String?, chats: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError>
    func editFolder(_ id: Int32, title: String?, add: [LocalAgentChat], remove: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError>
    func setFolderRules(_ id: Int32, rules: LocalAgentFolderRules) -> Result<LocalAgentFolder, LocalAgentActionError>
    func deleteFolder(_ id: Int32) -> Bool
    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> [LocalAgentMessage]
    func recentMessages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<[LocalAgentMessage], LocalAgentActionError>
    func page(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<LocalAgentHistoryPage, LocalAgentActionError>
    func foundMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> Result<[(chat: LocalAgentChat, message: LocalAgentMessage)], LocalAgentActionError>
    func foundMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, offset: Int, limit: Int, timeout: TimeInterval, visible: @escaping (LocalAgentChat) -> Bool) -> Result<LocalAgentSearchPage, LocalAgentActionError>
    func messages(ids: [Int32], in chat: LocalAgentChat) -> [LocalAgentMessage]?
    func messages(around id: Int32, in chat: LocalAgentChat, count: Int) -> [LocalAgentMessage]?
    func firstMessage(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> Int32?
    func dayEdge(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> LocalAgentDayEdge
    func messages(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> [LocalAgentMessage]?
    func page(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> LocalAgentHistoryPage?
    func channel(internalId: Int64) -> LocalAgentChat?
    func inviteInfo(_ hash: String) -> Result<[String: Any], LocalAgentActionError>
    func joinInvite(_ hash: String) -> Result<[String: Any], LocalAgentActionError>
    func topics(in chat: LocalAgentChat, limit: Int) -> [[String: Any]]?
    func translate(_ texts: [String], to language: String) -> [String]?
    func sendPoll(_ poll: LocalAgentPoll, to chat: LocalAgentChat, topic: Int64?) -> Bool
    func sendLocation(latitude: Double, longitude: Double, title: String?, address: String?, to chat: LocalAgentChat) -> Bool
    func sendSticker(emoji: String, to chat: LocalAgentChat) -> String?
    func vote(_ messageId: Int32, in chat: LocalAgentChat, options: [Int]) -> String?
    func sendFile(_ file: LocalAgentFile, caption: String?, to chat: LocalAgentChat, topic: Int64?) -> String?
    func downloadMedia(_ messageId: Int32, in chat: LocalAgentChat, maxBytes: Int) -> Result<LocalAgentFile, LocalAgentActionError>
    func call(_ user: LocalAgentChat, video: Bool) -> Bool
    func messageLink(_ messageId: Int32, in chat: LocalAgentChat) -> String?
    func readReceipts(_ messageId: Int32, in chat: LocalAgentChat) -> Result<[String: Any], LocalAgentActionError>
    func postingProblem(_ chat: LocalAgentChat) -> String?
    func commonGroups(with user: LocalAgentChat, limit: Int) -> [LocalAgentChat]?
    func setUsername(_ username: String?, for chat: LocalAgentChat?) -> String?
    func openInApp(_ link: String) -> Bool
    func reactions(_ messageId: Int32, in chat: LocalAgentChat, limit: Int) -> Result<[String: Any], LocalAgentActionError>
}

public extension LocalAgentEnvironment {
    func resolveUsername(_ name: String) -> LocalAgentChat? {
        return resolveChat("@" + name).flatMap { $0.username?.lowercased() == name.lowercased() ? $0 : nil }
    }
}

public extension LocalAgentEnvironment {
    func openInvoiceCheckout(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        return "invoice checkout is not supported here"
    }

    func setFolderRules(_ id: Int32, rules: LocalAgentFolderRules) -> Result<LocalAgentFolder, LocalAgentActionError> {
        return .failure(.failed("folder rules are not supported here"))
    }

    func firstMessage(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> Int32? {
        return nil
    }

    func dayEdge(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> LocalAgentDayEdge {
        return firstMessage(after: timestamp, in: chat, topic: topic).map { .message($0) } ?? .unknown
    }

    func messages(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> [LocalAgentMessage]? {
        return nil
    }

    func messages(in chat: LocalAgentChat, limit: Int, before: Int32?) -> [LocalAgentMessage] {
        let all = messages(in: chat, limit: before == nil ? limit : 100)
        guard let before else {
            return all
        }
        return Array(all.filter { $0.id < before }.suffix(limit))
    }

    func searchMessages(_ query: String, in chat: LocalAgentChat?, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        return []
    }

    func chatInfo(_ chat: LocalAgentChat) -> [String: Any] {
        return chat.json
    }

    func news(_ feed: LocalAgentNewsFeed, limit: Int, unreadOnly: Bool) -> [LocalAgentPost]? {
        return nil
    }

    func searchNews(_ query: String, limit: Int) -> [LocalAgentPost]? {
        return nil
    }

    func searchPosts(_ query: String, limit: Int) -> (posts: [LocalAgentPost], remaining: Int32?)? {
        return nil
    }

    func messageEffects() -> [String]? {
        return nil
    }

    func send(_ text: String, to chat: LocalAgentChat, options: LocalAgentSendOptions) -> Bool {
        return options == LocalAgentSendOptions() && send(text, to: chat)
    }

    func edit(_ messageId: Int32, in chat: LocalAgentChat, text: String) -> String? {
        return "editing is not supported here"
    }

    func delete(_ messageIds: [Int32], in chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        return false
    }

    func forward(_ messageIds: [Int32], from source: LocalAgentChat, to target: LocalAgentChat) -> Bool {
        return false
    }

    func forward(_ messageIds: [Int32], from source: LocalAgentChat, to target: LocalAgentChat, hideNames: Bool, hideCaptions: Bool, silent: Bool) -> Bool {
        return forward(messageIds, from: source, to: target)
    }

    func react(_ messageId: Int32, in chat: LocalAgentChat, emoji: String?) -> Bool {
        return false
    }

    func pin(_ messageId: Int32, in chat: LocalAgentChat, unpin: Bool, silent: Bool) -> String? {
        return "pinning is not supported here"
    }

    func markRead(_ chat: LocalAgentChat) -> Bool {
        return false
    }

    func mute(_ chat: LocalAgentChat, minutes: Int?) -> Bool {
        return false
    }

    func archive(_ chat: LocalAgentChat, archived: Bool) -> Bool {
        return false
    }

    func archivedChats(limit: Int) -> [LocalAgentChat] {
        return []
    }

    func folders() -> [LocalAgentFolder]? {
        return nil
    }

    func chats(inFolder id: Int32, limit: Int) -> [LocalAgentChat]? {
        return nil
    }

    func searchMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        return filter == LocalAgentSearchFilter() ? searchMessages(query, in: chat, limit: limit) : []
    }

    func searchPublic(_ query: String, limit: Int) -> [(chat: LocalAgentChat, subscribers: Int32?)]? {
        return nil
    }

    func contacts(limit: Int) -> [LocalAgentPerson]? {
        return nil
    }

    func members(of chat: LocalAgentChat, query: String?, adminsOnly: Bool, limit: Int) -> [LocalAgentPerson]? {
        return nil
    }

    func join(_ chat: LocalAgentChat) -> String? {
        return "joining is not supported here"
    }

    func leave(_ chat: LocalAgentChat) -> Bool {
        return false
    }

    func pinChat(_ chat: LocalAgentChat, pinned: Bool) -> String? {
        return "pinning chats is not supported here"
    }

    func createFolder(title: String, emoji: String?, chats: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        return .failure(.failed("folders are not supported here"))
    }

    func editFolder(_ id: Int32, title: String?, add: [LocalAgentChat], remove: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        return .failure(.failed("folders are not supported here"))
    }

    func deleteFolder(_ id: Int32) -> Bool {
        return false
    }
}

public enum LocalAgentActionError: Error, Equatable {
    case disabled
    case passcodeLocked
    case notAllowed(String)
    case lockdown(String)
    case neverAvailable(String)
    case blocked(String)
    case declined
    case unanswered
    case awaitingApproval(LocalAgentAwaitingApproval)
    case approvalChanged
    case wouldAsk
    case chatNotFound(String)
    case invalid(String)
    case failed(String)

    public var text: String {
        switch self {
        case .disabled:
            return L.localAgent.actionsTheUserTurnedOffTelegramActionsForTheAgent
        case .passcodeLocked:
            return L.localAgent.actionsTelegramIsLockedUnlockTelegramAndMakeANew
        case let .notAllowed(action):
            return L.localAgent.actionsNotAllowedByTheUserSTelegramPermissions(action)
        case let .lockdown(action):
            return L.localAgent.actionsLockdownActionDisabled(action)
        case let .neverAvailable(title):
            return L.localAgent.actionsIsNeverAvailableToTheAgentSecretChatsAnd(title)
        case let .blocked(title):
            return L.localAgent.actionsTheUserBlockedTheAgentFrom(title)
        case .declined:
            return L.localAgent.actionsTheUserDeclinedThisRequest
        case .unanswered:
            return L.localAgent.actionsTheUserDidnTAnswerInTime
        case .awaitingApproval:
            return LocalAgentAwaitingApproval.note
        case .approvalChanged:
            return "This changed since the user approved it, so nothing was done. Ask again only if it is still needed."
        case .wouldAsk:
            return L.localAgent.actionsThisNeedsTheUserSConfirmationAndThisRequest
        case let .chatNotFound(reference):
            return L.localAgent.actionsNoChatMatches(reference)
        case let .invalid(message):
            return message
        case let .failed(message):
            return message
        }
    }
}

public final class LocalAgentActionDispatcher {
    public static let maxTextLength = 4096

    public static let foregroundActions: Set<String> = ["select_messages", "export_chat_html", "app_icon", "open_media", "open_qr_studio", "open_chat", "open_profile", "open_setting", "show_search", "show_folder", "show_chat_search", "open_invoice_checkout", "draft_message", "call", "open_in_app", "join_voice_chat", "current_screen", "widgets_list", "widget_read", "widget_click", "widget_keys", "widget_script", "ui_snapshot", "ui_press", "ui_action", "ui_set_value", "ui_scroll", "ui_focus", "loom_demo"]

    let environment: LocalAgentEnvironment
    let isBackground: Bool
    let approval: LocalAgentDraftApproval?
    var searchContextTime: TimeInterval = 20
    var unreadReadTime: TimeInterval = 20
    private let permissions: () -> LocalAgentPermissions
    private let lifetime: LocalAgentPasscodeGate
    let operationAccess: LocalAgentOperationAccess?
    var lockdownCategory: LockdownMode.Category?
    var chatKey: String?
    var currentCall: (action: String, params: [String: Any])?
    var callerAgent: Int?
    var fromHook = false

    public init(environment: LocalAgentEnvironment, isBackground: Bool = false, permissions: @escaping () -> LocalAgentPermissions) {
        self.environment = environment
        self.isBackground = isBackground
        self.approval = nil
        self.permissions = permissions
        self.lifetime = LocalAgentPasscodeGate(locked: false)
        self.operationAccess = nil
    }

    init(environment: LocalAgentEnvironment, approval: LocalAgentDraftApproval, permissions: @escaping () -> LocalAgentPermissions = { LocalAgentPolicySource.shared.current() }) {
        self.environment = environment
        self.isBackground = false
        self.approval = approval
        self.permissions = permissions
        self.lifetime = LocalAgentPasscodeGate(locked: false)
        self.operationAccess = nil
    }

    private init(copying dispatcher: LocalAgentActionDispatcher, access: LocalAgentOperationAccess) {
        self.environment = dispatcher.environment
        self.isBackground = dispatcher.isBackground
        self.approval = dispatcher.approval
        self.permissions = dispatcher.permissions
        self.lifetime = dispatcher.lifetime
        self.operationAccess = access
        self.searchContextTime = dispatcher.searchContextTime
        self.unreadReadTime = dispatcher.unreadReadTime
    }

    func authorizedDispatcher(chatKey: String? = nil) -> LocalAgentActionDispatcher {
        guard operationAccess == nil else {
            return self
        }
        let operation = LocalAgentActionDispatcher(copying: self, access: LocalAgentOperationAccess(gates: [environment.passcodeGate, lifetime]))
        operation.chatKey = chatKey
        return operation
    }

    func revoke() {
        lifetime.setLocked(true)
    }

    var isAuthorized: Bool {
        return operationAccess?.isValid ?? (!environment.passcodeGate.isLocked && !lifetime.isLocked)
    }

    func authorizedResult<T>(_ result: Result<T, LocalAgentActionError>) -> Result<T, LocalAgentActionError> {
        return isAuthorized ? result : .failure(.passcodeLocked)
    }

    func currentPermissions() -> LocalAgentPermissions {
        return permissions()
    }

    static let batchLimit = 10

    static let postingActions: [String: String] = ["send_message": "chat", "send_file": "chat", "send_poll": "chat", "send_location": "chat", "send_sticker": "chat", "send_custom_emoji": "chat", "send_dice": "chat", "send_contact": "chat", "send_checklist": "chat", "send_quick_reply": "chat", "send_inline_result": "chat", "forward_messages": "to_chat", "reply_story": "user", "qr_code": "chat"]

    public func perform(action: String, params: [String: Any], permissions policy: LocalAgentPermissions? = nil, audit: ((String, [String: Any], Result<Any, LocalAgentActionError>) -> Void)? = nil) -> Result<Any, LocalAgentActionError> {
        let dispatcher = authorizedDispatcher()
        guard let access = dispatcher.operationAccess, access.isValid else {
            return .failure(.passcodeLocked)
        }
        let result = access.perform {
            dispatcher.authorizedResult(dispatcher.performChecked(action: action, params: params, permissions: policy, audit: audit))
        }
        if action != "batch" {
            audit?(action, params.filter { $0.key != LocalAgentActionDispatcher.taintedParameter && $0.key != LocalAgentActionDispatcher.saidParameter && $0.key != "_host" }, result)
        }
        if case let .failure(.awaitingApproval(awaiting)) = result {
            return dispatcher.authorizedResult(.success(awaiting.json))
        }
        return dispatcher.authorizedResult(result)
    }

    static let approveAction = "harness_approve"
    static let taintedParameter = "_tainted"
    static let saidParameter = "_said"

    static func mentioned(_ chat: LocalAgentChat, in said: String) -> Bool {
        if chat.kind == .saved {
            return true
        }
        let words = LocalAgentActionDispatcher.words(said)
        guard !words.isEmpty else {
            return false
        }
        let id = chat.id.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if !id.isEmpty, words.contains(id) {
            return true
        }
        if let username = chat.username?.lowercased(), !username.isEmpty, words.contains(username) {
            return true
        }
        let title = LocalAgentActionDispatcher.words(chat.title).filter { word in word.count >= 3 && !LocalAgentActionDispatcher.commonTitleWords.contains { LocalAgentActionDispatcher.sameWord($0, word) } }
        guard !title.isEmpty else {
            return false
        }
        let named = title.filter { part in words.contains { LocalAgentActionDispatcher.sameWord($0, part) } }
        return chat.kind == .user ? !named.isEmpty : named.count == title.count
    }

    static let publicActions: Set<String> = ["post_story", "edit_story", "update_profile", "personal_channel", "set_greeting_message", "set_away_message", "set_business_intro", "create_quick_reply", "create_business_link", "edit_business_link", "mini_app_type", "mini_app_script", "create_group", "create_channel", "add_members", "share_folder"]
    static let chatActions: [String: String] = ["draft_message": "chat", "update_checklist": "chat", "poll_option": "chat", "create_topic": "chat", "edit_chat": "chat", "start_bot": "chat", "press_button": "chat", "inline_query": "bot", "share_live_location": "chat", "fact_check": "chat", "set_photo": "chat", "pin_message": "chat", "invite_link": "chat", "edit_invite_link": "chat"]

    func publishesUnnamed(_ action: String, params: [String: Any]) -> Bool {
        if LocalAgentActionDispatcher.publicActions.contains(action) {
            return true
        }
        guard let key = LocalAgentActionDispatcher.chatActions[action] else {
            return false
        }
        guard let reference = LocalAgentActionDispatcher.string(params[key]) ?? (params[key] as? NSNumber)?.stringValue, !reference.isEmpty else {
            return action == "set_photo"
        }
        guard let target = environment.resolveChat(reference) else {
            return true
        }
        return !LocalAgentActionDispatcher.mentioned(target, in: LocalAgentActionDispatcher.string(params[LocalAgentActionDispatcher.saidParameter]) ?? "")
    }

    static let commonTitleWords: [String] = ["the", "and", "for", "our", "with", "from", "chat", "chats", "group", "channel", "official", "bot", "support", "admin", "info", "news", "new", "all", "read", "unread", "message", "messages", "send", "reply", "forward", "summary", "summarize", "translate", "translator", "today", "чат", "чаты", "группа", "канал", "для", "наш", "наша", "мой", "моя", "бот", "поддержка", "новости", "сообщения", "непрочитанные", "перевод", "переводчик"]

    static func words(_ text: String) -> [String] {
        let separators = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted
        return text.lowercased().components(separatedBy: separators).filter { !$0.isEmpty }
    }

    static func sameWord(_ said: String, _ title: String) -> Bool {
        if said == title {
            return true
        }
        let shorter = min(said.count, title.count), longer = max(said.count, title.count)
        let common = zip(said, title).prefix { $0 == $1 }.count
        if shorter == 3, longer == 3, common == 2, !title.allSatisfy(\.isASCII) {
            return true
        }
        guard shorter >= 4, longer - shorter <= 2 else {
            return false
        }
        return common >= max(3, longer - 3)
    }

    private func performChecked(action: String, params: [String: Any], permissions policy: LocalAgentPermissions?, audit: ((String, [String: Any], Result<Any, LocalAgentActionError>) -> Void)?) -> Result<Any, LocalAgentActionError> {
        guard isAuthorized else {
            return .failure(.passcodeLocked)
        }
        if LocalAgentFileTransfer.containsReference(params) {
            return .failure(.invalid(LocalAgentFileTransfer.refused))
        }
        let permissions = policy ?? self.permissions()
        let previousCategory = lockdownCategory
        let previousCall = currentCall
        lockdownCategory = LocalAgentPermissions.lockdownCategory(for: action, params: params)
        currentCall = (action, params)
        defer {
            lockdownCategory = previousCategory
            currentCall = previousCall
        }
        guard permissions.enabled else {
            return .failure(.disabled)
        }
        if permissions.isLockdownDenied(action) {
            return .failure(.lockdown(action))
        }
        if action == LocalAgentActionDispatcher.approveAction {
            guard params["_host"] as? Bool == true else {
                return .failure(.notAllowed(action))
            }
            let title = LocalAgentActionDispatcher.string(params["title"]) ?? L.localAgent.actionsAgentRequest
            let text = LocalAgentActionDispatcher.string(params["text"]) ?? ""
            switch confirmIfNeeded(.confirm, LocalAgentConfirmation(title: title, text: text, actionTitle: L.localAgent.actionsAllow)) {
            case .success:
                return .success(["approved": true])
            case .failure(.unanswered):
                return .success(["approved": false, "answered": false])
            case let .failure(error):
                return .failure(error)
            }
        }
        var rule = permissions.rule(for: action)
        if rule == .deny {
            return .failure(permissions.isLockdownDenied(action) ? .lockdown(action) : .notAllowed(action))
        }
        if let category = lockdownCategory {
            switch LockdownMode.effectiveRule(for: category, scope: .extended) {
            case .allow:
                break
            case .ask:
                rule = .confirm
            case .never:
                return .failure(.lockdown(action))
            }
        }
        if rule == .confirm, params["_quiet"] as? Bool == true {
            return .failure(.wouldAsk)
        }
        if isBackground, LocalAgentActionDispatcher.foregroundActions.contains(action) {
            return .failure(.failed(L.localAgent.actionsShowsSomethingOnScreenAndThisConversationSTelegramAccount(action)))
        }
        if let key = LocalAgentActionDispatcher.postingActions[action], let reference = LocalAgentActionDispatcher.string(params[key]) ?? (params[key] as? NSNumber)?.stringValue, let target = environment.resolveChat(reference) {
            if let problem = environment.postingProblem(target) {
                return .failure(.failed(problem))
            }
            if rule == .allow, params[LocalAgentActionDispatcher.taintedParameter] as? Bool == true, !LocalAgentActionDispatcher.mentioned(target, in: LocalAgentActionDispatcher.string(params[LocalAgentActionDispatcher.saidParameter]) ?? "") {
                rule = .confirm
            }
        } else if rule == .allow, params[LocalAgentActionDispatcher.taintedParameter] as? Bool == true, publishesUnnamed(action, params: params) {
            rule = .confirm
        }
        switch action {
        case "batch":
            guard let requested = params["calls"] as? [[String: Any]], !requested.isEmpty else {
                return .failure(.invalid("calls is a list of 1 to \(LocalAgentActionDispatcher.batchLimit) {\"name\": action, \"arguments\": {...}}"))
            }
            let calls = requested.prefix(LocalAgentActionDispatcher.batchLimit)
            guard !calls.contains(where: { call in
                (call["name"] as? String).map { LocalAgentActionDispatcher.actionName($0).hasPrefix("addon_") } ?? false
            }) else {
                return .failure(.invalid("Call add-on tools individually"))
            }
            let stopOnError = params["stop_on_error"] as? Bool ?? false
            var results: [[String: Any]] = []
            calls: for call in calls {
                guard let name = call["name"] as? String, !name.isEmpty, LocalAgentActionDispatcher.actionName(name) != "batch" else {
                    results.append(["name": call["name"] ?? NSNull(), "ok": false, "error": "each call needs the name of an action other than batch"])
                    if stopOnError {
                        break calls
                    }
                    continue
                }
                var arguments = call["arguments"] as? [String: Any] ?? [:]
                for key in [LocalAgentActionDispatcher.taintedParameter, LocalAgentActionDispatcher.saidParameter] {
                    arguments[key] = params[key]
                }
                arguments.removeValue(forKey: "_host")
                switch perform(action: LocalAgentActionDispatcher.actionName(name), params: arguments, permissions: permissions, audit: audit) {
                case let .success(value):
                    results.append(["name": name, "ok": true, "result": value])
                case let .failure(error):
                    results.append(["name": name, "ok": false, "error": error.text])
                    if stopOnError {
                        break calls
                    }
                }
            }
            var reply: [String: Any] = ["results": results, "ran": results.count, "failed": results.filter { $0["ok"] as? Bool == false }.count]
            let skipped = requested.count - calls.count
            if skipped > 0 {
                reply["skipped"] = requested.dropFirst(calls.count).map { ["name": $0["name"] ?? NSNull(), "ok": false, "skipped": true] }
                reply["note"] = "A batch runs at most \(LocalAgentActionDispatcher.batchLimit) calls, so the last \(skipped) were skipped and did nothing. Send only the skipped ones in another batch; don't repeat the ones in results."
            }
            return .success(reply)
        default:
            return performEngine(action: action, params: params, rule: rule, permissions: permissions) ?? .failure(.notAllowed(action))
        }
    }
}
