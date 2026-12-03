import XCTest
@testable import LocalAgent

final class FakeEnvironment: LocalAgentEnvironment {
    var miniAppPages: [LocalAgentMiniApp] = []
    var miniAppScriptRequests: [String] = []
    var onMiniAppScript: (() -> Void)?
    var onMiniAppPress: (() -> Void)?

    func miniApps() -> [LocalAgentMiniApp]? { miniAppPages }

    func runInMiniApp(_ id: Int, script: String, arguments: [String: Any], pageWorld: Bool) -> Result<Any?, LocalAgentActionError> {
        miniAppScriptRequests.append(script)
        onMiniAppScript?()
        return .success(script == LocalAgentMiniAppScript.label ? "{\"label\":\"Continue\"}" : "{\"page\":\"ok\"}")
    }

    func readMiniAppText(_ id: Int, limit: Int) -> String? { "Native Instant View" }

    func pressInMiniApp(_ id: Int, control: String) -> Bool {
        onMiniAppPress?()
        return true
    }

    var passcodeGate = LocalAgentPasscodeGate(locked: false)
    var onRecentChats: (() -> Void)?
    var onConfirm: (() -> Void)?
    var chats: [LocalAgentChat] = [
        LocalAgentChat(id: "1", title: "Mom", kind: .user, username: nil, unread: 2),
        LocalAgentChat(id: "2", title: "Secret with Bob", kind: .secret, username: nil, unread: 1),
        LocalAgentChat(id: "777000", title: "Telegram", kind: .service, username: nil, unread: 1),
        LocalAgentChat(id: "-100", title: "Work Team", kind: .group, username: "workteam", unread: 5),
        LocalAgentChat(id: "-200", title: "Bank", kind: .channel, username: "bank", unread: 0),
        LocalAgentChat(id: "9", title: "Saved Messages", kind: .saved, username: nil, unread: 0)
    ]
    var approve = true
    var confirmations: [LocalAgentConfirmation] = []
    var opened: [String] = []
    var invoiceCheckoutRequests: [(String, Int32)] = []
    var invoiceCheckoutProblem: String?
    var drafts: [(String, String)] = []
    var sent: [(String, String)] = []
    var sentOptions: [LocalAgentSendOptions] = []
    var calls: [String] = []
    let shortcutStore = AIShortcutStore(file: nil)
    var shortcutsChanged = 0
    var shortcutScreens: [String] = []

    var shortcutRuns: [(String, Int64)] = []

    func runShortcut(_ id: String, peer: Int64, timeout: TimeInterval) -> Result<AIShortcutOutcome, LocalAgentActionError>? {
        shortcutRuns.append((id, peer))
        return shortcutStore.shortcut(id) == nil ? .failure(.invalid("no shortcut with id \(id)")) : .success(.finished("ok"))
    }

    func showShortcutScreen(_ screen: String) -> Int? {
        shortcutScreens.append(screen)
        return shortcutScreens.count > 1 ? 1 : 0
    }

    func withShortcuts<T>(_ body: (AIShortcutStore) -> T) -> T? {
        defer { shortcutsChanged += 1 }
        return body(shortcutStore)
    }

    func screenshot(includeAssistant: Bool) -> Data? {
        calls.append("screenshot \(includeAssistant)")
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D])
    }

    var playerState: LocalAgentPlayerState? = LocalAgentPlayerState(kind: "voice", title: "Mom", isPlaying: true, position: 12, duration: 40, speed: 1, peerId: nil, messageId: 7, hasNext: false, hasPrevious: true)
    var playerChat = "1"
    var playerCommands: [LocalAgentPlayerCommand] = []

    func player(_ command: LocalAgentPlayerCommand?) -> LocalAgentPlayer? {
        if let command {
            playerCommands.append(command)
            switch command {
            case .pause:
                playerState?.isPlaying = false
            case .play:
                playerState?.isPlaying = true
            case let .seek(seconds):
                playerState?.position = seconds
            case let .speed(speed):
                playerState?.speed = speed
            default:
                break
            }
        }
        return playerState.map { LocalAgentPlayer(state: $0, chat: chats.first { $0.id == playerChat }) }
    }
    var callState: LocalAgentCallState? = LocalAgentCallState(status: "active", peerId: nil, isOutgoing: true, isMuted: false, camera: false, screen: false, seconds: 65)
    var callChat = "1"
    var callCommands: [LocalAgentCallCommand] = []

    func currentCall(_ command: LocalAgentCallCommand?) -> (state: LocalAgentCallState, chat: LocalAgentChat?)? {
        if let command {
            callCommands.append(command)
            switch command {
            case .mute:
                callState?.isMuted = true
            case .unmute:
                callState?.isMuted = false
            case .cameraOn:
                callState?.camera = true
            case .cameraOff:
                callState?.camera = false
            case .screenOn:
                callState?.screen = true
            case .screenOff:
                callState?.screen = false
            case .hangUp:
                callState = nil
            }
        }
        return callState.map { ($0, chats.first { $0.id == callChat }) }
    }

    var voiceChatState: LocalAgentVoiceChatState? = LocalAgentVoiceChatState(title: "Standup", peerId: nil, isMuted: true, canUnmute: false, raisedHand: false)
    var voiceChatCommands: [LocalAgentVoiceChatCommand] = []

    func currentVoiceChat(_ command: LocalAgentVoiceChatCommand?) -> (state: LocalAgentVoiceChatState, chat: LocalAgentChat?)? {
        if let command {
            voiceChatCommands.append(command)
            switch command {
            case .mute:
                voiceChatState?.isMuted = true
            case .unmute:
                voiceChatState?.isMuted = false
            case .raiseHand:
                voiceChatState?.raisedHand = true
            case .lowerHand:
                voiceChatState?.raisedHand = false
            case .leave:
                voiceChatState = nil
            }
        }
        return voiceChatState.map { ($0, nil) }
    }
    var settingItems = [LocalAgentSettingItem(id: 7, title: "Passcode", path: ["Privacy and Security"]), LocalAgentSettingItem(id: 9, title: "Auto-Download Media", path: ["Data and Storage", "Automatic Media Download"])]
    var settingQueries: [String] = []
    var openedSettings: [Int64] = []

    func searchSettings(_ query: String) -> [LocalAgentSettingItem]? {
        settingQueries.append(query)
        return settingItems.filter { $0.title.lowercased().contains(query.lowercased()) }
    }

    func openSetting(_ id: Int64) -> Bool {
        guard settingItems.contains(where: { $0.id == id }) else {
            return false
        }
        openedSettings.append(id)
        return true
    }
    var photos = [LocalAgentProfilePhoto(date: 1_700_000_000, video: false), LocalAgentProfilePhoto(date: 1_600_000_000, video: true)]
    var photoChanges: [String] = []

    func profilePhotos() -> [LocalAgentProfilePhoto]? {
        return photos
    }

    func deleteProfilePhoto(at index: Int) -> String? {
        photoChanges.append("delete \(index)")
        photos.remove(at: index)
        return nil
    }

    func makeProfilePhotoMain(at index: Int) -> String? {
        photoChanges.append("main \(index)")
        return nil
    }

    var archive = LocalAgentArchiveSettings(autoArchiveNonContacts: false, keepUnmuted: true, keepFolders: true)

    var loomCalls: [String] = []
    var loomUnavailable = false
    var loomPending: [[String: Any]] = []

    func loomTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        if loomUnavailable { return nil }
        loomCalls.append(name)
        if name == "loom_check", (params["source"] as? String)?.contains("Foo") == true {
            return ["ok": false, "error": "2:3 unknown view Foo"]
        }
        if name == "loom_check", params["id"] != nil {
            return ["ok": true, "tool": name, "diff": "+    Snowfall()"]
        }
        if name == "loom_pending_changes" {
            return ["ok": true, "tool": name, "changes": loomPending]
        }
        return ["ok": true, "tool": name]
    }

    func archiveSettings() -> LocalAgentArchiveSettings? {
        return archive
    }

    func setArchiveSettings(_ settings: LocalAgentArchiveSettings, from current: LocalAgentArchiveSettings) -> String? {
        archive = settings
        return nil
    }

    var channelStories: [(String, String)] = []

    func postChannelStory(_ image: LocalAgentFile, caption: String, hours: Int, in channel: LocalAgentChat) -> String? {
        channelStories.append((channel.id, image.name))
        return nil
    }

    var starSubscriptions: [LocalAgentStarsSubscription]? = [
        LocalAgentStarsSubscription(chat: LocalAgentChat(id: "-200", title: "Bank", kind: .channel, username: "bank", unread: 0), stars: 250, period: 2_592_000, until: 1_800_000_000),
        LocalAgentStarsSubscription(chat: LocalAgentChat(id: "-300", title: "Club", kind: .channel, username: nil, unread: 0), title: "Gold", stars: 99, period: 2_592_000, until: 1_790_000_000, cancelled: true, missingBalance: true),
        LocalAgentStarsSubscription(chat: LocalAgentChat(id: "2", title: "Secret with Bob", kind: .secret, username: nil, unread: 0), stars: 10, period: 300, until: 1_790_000_000)
    ]

    func starsSubscriptions() -> (items: [LocalAgentStarsSubscription], more: Bool)? {
        return starSubscriptions.map { ($0, false) }
    }

    var downloads: [LocalAgentDownload]? = [
        LocalAgentDownload(chat: LocalAgentChat(id: "1", title: "Mom", kind: .user, username: nil, unread: 0), messageId: 12, name: "invoice.pdf", kind: "file", size: 52_000, date: 1_790_000_000, seen: false),
        LocalAgentDownload(chat: LocalAgentChat(id: "2", title: "Secret with Bob", kind: .secret, username: nil, unread: 0), messageId: 3, name: "secret.jpg", kind: "photo", size: 9_000, date: 1_789_000_000),
        LocalAgentDownload(chat: LocalAgentChat(id: "-200", title: "Bank", kind: .channel, username: "bank", unread: 0), messageId: 40, name: "report.xlsx", kind: "file", size: 80_000, date: 1_788_000_000),
        LocalAgentDownload(chat: nil, messageId: 5, name: "unknown.zip", kind: "file", size: 1_000, date: 1_787_000_000)
    ]

    func recentDownloads() -> [LocalAgentDownload]? {
        return downloads
    }

    var typedDrafts: [String: LocalAgentDraft]? = ["1": LocalAgentDraft(text: "see you at", isOpen: true, replyToMessageId: 77)]

    func readDraft(_ chat: LocalAgentChat) -> LocalAgentDraft? {
        guard let typedDrafts else {
            return nil
        }
        return typedDrafts[chat.id] ?? LocalAgentDraft(text: "", isOpen: false)
    }

    var defaultAutoDeleteSeconds: Int? = 0
    var defaultAutoDeleteChanges: [Int] = []

    func defaultAutoDelete() -> Int? {
        return defaultAutoDeleteSeconds
    }

    func setDefaultAutoDelete(_ seconds: Int) -> Bool {
        defaultAutoDeleteChanges.append(seconds)
        defaultAutoDeleteSeconds = seconds
        return true
    }

    var websites: [LocalAgentWebSession]? = [
        LocalAgentWebSession(domain: "old.example", bot: "@oldbot", browser: "Safari", platform: "macOS", region: "Dubai, AE", created: 1_700_000_000, active: 1_700_000_100),
        LocalAgentWebSession(domain: "shop.example", bot: nil, browser: "Chrome", platform: "Windows", region: "Berlin, DE", created: 1_780_000_000, active: 1_790_000_000)
    ]

    func webSessions() -> [LocalAgentWebSession]? {
        return websites
    }

    func recognizeText(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentRecognition?? {
        guard messageId == 30 else {
            return .some(nil)
        }
        return .some(LocalAgentRecognition(lines: ["TOTAL 12.50", "Thank you"], codes: ["https://example.com/receipt/1"]))
    }

    var folderLinks: [String: (title: String, chats: [LocalAgentChat], joined: Set<String>)] = [:]
    var joinedFolders: [(String, [String])] = []
    var groupStickerSets: [(String, String?)] = []

    func previewFolderLink(_ slug: String) -> (title: String, chats: [LocalAgentChat], joined: Set<String>)? {
        return folderLinks[slug]
    }

    func joinFolderLink(_ slug: String, chats: [LocalAgentChat]) -> String? {
        joinedFolders.append((slug, chats.map(\.id)))
        return nil
    }

    func setGroupStickerSet(_ chat: LocalAgentChat, name: String?) -> String? {
        groupStickerSets.append((chat.id, name))
        return nil
    }

    var storySearches: [(String, String?)] = []
    var boosterList: [[String: Any]]? = [["boosts": 2, "since": "2026-10-01T00:00:00Z"]]

    func searchStories(hashtag: String, in chat: LocalAgentChat?, limit: Int) -> (stories: [[String: Any]], total: Int)? {
        storySearches.append((hashtag, chat?.id))
        return ([["story_id": 7, "kind": "photo"]], 12)
    }

    func boosters(of chat: LocalAgentChat, limit: Int) -> [[String: Any]]? {
        return boosterList
    }

    var openedMedia: [Int32] = []
    var openedQrStudios: [String] = []

    func openMedia(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        guard messageId == 30 else {
            return false
        }
        openedMedia.append(messageId)
        return true
    }

    func openQrStudio(_ chat: LocalAgentChat) -> Bool {
        openedQrStudios.append(chat.id)
        return true
    }

    var skippedLanguages: Set<String>? = ["en"]

    func doNotTranslate() -> Set<String>? {
        return skippedLanguages
    }

    func setDoNotTranslate(_ languages: Set<String>) -> Bool {
        skippedLanguages = languages
        return true
    }

    var downloadStarts: [Int32: LocalAgentDownloadStart] = [30: .started(name: "movie.mp4", size: 900_000_000), 12: .alreadyDownloaded(name: "invoice.pdf")]
    var revealed: [Int32] = []

    func startDownload(_ messageId: Int32, in chat: LocalAgentChat) -> LocalAgentDownloadStart? {
        return downloadStarts[messageId] ?? .noFile
    }

    func revealDownload(_ messageId: Int32, in chat: LocalAgentChat) -> Bool? {
        guard case .alreadyDownloaded? = downloadStarts[messageId] else {
            return false
        }
        revealed.append(messageId)
        return true
    }

    var featuredSets: [[String: Any]]? = [["title": "Cats", "name": "cats", "count": 20, "installed": false, "new": true]]
    var receipts: [Int32: [String: Any]] = [55: ["title": "Coffee", "currency": "USD", "total_minor_units": 450]]

    func featuredStickerSets(emoji: Bool, limit: Int) -> [[String: Any]]? {
        return featuredSets.map { Array($0.prefix(limit)) }
    }

    func paymentReceipt(in chat: LocalAgentChat, messageId: Int32) -> [String: Any]? {
        return receipts[messageId]
    }

    var reactionNotificationChanges: [(String?, String?)] = []

    func setReactionNotifications(messages: String?, stories: String?) -> String? {
        reactionNotificationChanges.append((messages, stories))
        return nil
    }

    var exceptionsList: [LocalAgentNotificationException]? = []
    var recentSearchChats: [LocalAgentChat]? = []
    var clearedRecentSearches = 0
    var removed: [LocalAgentRemovedMember]? = []

    func notificationExceptions() -> [LocalAgentNotificationException]? {
        return exceptionsList
    }

    func recentSearches() -> [LocalAgentChat]? {
        return recentSearchChats
    }

    func clearRecentSearches() -> Bool {
        clearedRecentSearches += 1
        recentSearchChats = []
        return true
    }

    func premiumLimits() -> (isPremium: Bool, free: [String: Int], premium: [String: Int])? {
        return (false, ["folders": 10, "upload_mb": 2048], ["folders": 30, "upload_mb": 4096])
    }

    func removedMembers(of chat: LocalAgentChat, limit: Int) -> [LocalAgentRemovedMember]? {
        return removed
    }

    var shownSearches: [String] = []
    var shownFolders: [Int32?] = []
    var chatSearches: [(String, String)] = []

    func showGlobalSearch(_ query: String) -> Bool {
        shownSearches.append(query)
        return true
    }

    func showFolder(_ id: Int32?) -> Bool {
        shownFolders.append(id)
        return true
    }

    var appIconList: [LocalAgentAppIcon] = [LocalAgentAppIcon(file: "Default.icns", premium: false, selected: true), LocalAgentAppIcon(file: "Premium.icns", premium: true, selected: false), LocalAgentAppIcon(file: "Retro.icns", premium: false, selected: false)]
    var appIconPremium = false
    var appIconsSet: [String] = []

    func appIcons() -> (icons: [LocalAgentAppIcon], premium: Bool)? {
        return (appIconList, appIconPremium)
    }

    func setAppIcon(_ file: String) -> Bool {
        appIconsSet.append(file)
        return true
    }

    var placeSearches: [String] = []

    func searchStoriesByPlace(of chat: LocalAgentChat, storyId: Int32, limit: Int) -> Result<(place: String, stories: [[String: Any]], total: Int), LocalAgentActionError> {
        placeSearches.append("\(chat.id) \(storyId) \(limit)")
        guard storyId == 7 else {
            return .failure(.invalid("that story has no location sticker"))
        }
        return .success(("Café Tortoni", [["story_id": 3, "chat": chat.json]], 12))
    }

    var customEmojiSent: [String] = []
    var customEmojiPremium = false

    func customEmojiSet(_ name: String) -> Result<[LocalAgentCustomEmoji], LocalAgentActionError> {
        guard name == "CatPack" else {
            return .failure(.invalid("there is no emoji set called \(name)"))
        }
        return .success([LocalAgentCustomEmoji(fileId: 1, alt: "👍", premium: true), LocalAgentCustomEmoji(fileId: 2, alt: "🔥", premium: true), LocalAgentCustomEmoji(fileId: 3, alt: "❤️", premium: true), LocalAgentCustomEmoji(fileId: 4, alt: "😺")])
    }

    func canSendPremiumEmoji(in chat: LocalAgentChat) -> Bool {
        return customEmojiPremium || chat.kind == .saved
    }

    func sendCustomEmoji(_ chat: LocalAgentChat, set: String, text: String, emoji: [LocalAgentCustomEmoji]) -> Bool {
        customEmojiSent.append("\(chat.id) \(set) [\(text)] \(emoji.map { String($0.fileId) }.joined(separator: ","))")
        return true
    }

    var selections: [String] = []

    func selectMessages(_ chat: LocalAgentChat, ids: [Int32]) -> Bool {
        selections.append("\(chat.id) \(ids.map(String.init).joined(separator: ","))")
        return true
    }

    var newsCalls: [String] = []

    func newsFeedback(_ chat: LocalAgentChat, messageId: Int32, like: Bool) -> String? {
        newsCalls.append("vote \(chat.id) \(messageId) \(like)")
        return nil
    }

    func newsInterests() -> [LocalAgentNewsInterest]? {
        return [LocalAgentNewsInterest(id: 1, title: "Tech", emoji: "💻", selected: true), LocalAgentNewsInterest(id: 2, title: "Sports", emoji: nil, selected: false)]
    }

    func setNewsInterests(_ ids: [Int32]) -> String? {
        newsCalls.append("topics \(ids.map(String.init).joined(separator: ","))")
        return nil
    }

    var communityReviews: [String] = []

    func communities() -> [LocalAgentChat]? {
        return [LocalAgentChat(id: "-1009", title: "Makers", kind: .group, username: nil, unread: 0)]
    }

    func communityRequests(_ community: LocalAgentChat) -> [LocalAgentCommunityRequest]? {
        return [LocalAgentCommunityRequest(chat: LocalAgentChat(id: "-500", title: "Book Club", kind: .group, username: nil, unread: 0), requestedBy: "Ann", date: 1_800_000_000)]
    }

    func reviewCommunityRequest(_ community: LocalAgentChat, chat: LocalAgentChat, approve: Bool) -> String? {
        communityReviews.append("\(community.id) \(chat.id) \(approve)")
        return nil
    }

    var htmlExports: [String] = []

    func exportChatHtml(_ chat: LocalAgentChat, _ export: LocalAgentHtmlExport) -> String? {
        htmlExports.append("\(chat.id) media=\(export.media) \(export.sizeLimitMB) \(export.from.map(String.init) ?? "-") \(export.until.map(String.init) ?? "-") last=\(export.lastMessages.map(String.init) ?? "-")")
        return nil
    }

    var appearanceCalls: [String] = []

    func setAppAccent(_ index: Int) -> String? {
        appearanceCalls.append("accent \(index)")
        return index < 7 ? nil : "There is no accent \(index)."
    }

    func setNightSchedule(from: Int, to: Int) -> String? {
        appearanceCalls.append("night \(from)-\(to)")
        return nil
    }

    var appearanceCommands: [LocalAgentAppearanceCommand] = []

    func appearanceCommand(_ command: LocalAgentAppearanceCommand) -> LocalAgentAppearanceOutcome {
        appearanceCommands.append(command)
        switch command {
        case let .theme(id) where id == "missing":
            return .failed("Telegram has no theme missing")
        case let .createTheme(theme):
            return .done(["id": "agent-\(theme.name)", "link": "https://t.me/addtheme/agent-\(theme.name)"])
        default:
            return .done([:])
        }
    }

    var globalPrivacyValue = LocalAgentGlobalPrivacy(messages: "everybody", stars: nil, acceptedGifts: ["unlimited", "limited", "unique", "channel", "premium"], giftButton: true, premium: false, messagesLimitAvailable: false, paidAvailable: true, maxStars: 10000)
    var globalPrivacyCalls: [String] = []

    func globalPrivacy() -> LocalAgentGlobalPrivacy? {
        return globalPrivacyValue
    }

    func setMessagesPrivacy(_ value: String, stars: Int?) -> String? {
        globalPrivacyCalls.append("messages \(value) \(stars.map(String.init) ?? "-")")
        return nil
    }

    func setGiftsPrivacy(accept: [String], giftButton: Bool) -> String? {
        globalPrivacyCalls.append("gifts \(accept.joined(separator: ",")) \(giftButton)")
        return nil
    }

    var usernameList: [LocalAgentUsername] = [LocalAgentUsername(name: "mike", active: true, editable: true), LocalAgentUsername(name: "mikecollect", active: false, editable: false), LocalAgentUsername(name: "mikeone", active: true, editable: false)]
    var usernameCalls: [String] = []

    func usernames(_ owner: LocalAgentChat?) -> Result<[LocalAgentUsername], LocalAgentActionError> {
        return .success(usernameList)
    }

    func setUsernameActive(_ owner: LocalAgentChat?, name: String, active: Bool) -> String? {
        usernameCalls.append("\(owner?.id ?? "me") \(name) \(active)")
        return nil
    }

    func reorderUsernames(_ owner: LocalAgentChat?, names: [String]) -> String? {
        usernameCalls.append("\(owner?.id ?? "me") order \(names.joined(separator: ","))")
        return nil
    }

    var memberTags: [String] = []

    func setMemberTag(_ user: LocalAgentChat, in chat: LocalAgentChat, tag: String?) -> String? {
        memberTags.append("\(chat.id) \(user.id) \(tag ?? "-")")
        return nil
    }

    var archiveShown = 0

    func showArchive() -> Bool {
        archiveShown += 1
        return true
    }

    func showChatSearch(_ chat: LocalAgentChat, query: String) -> Bool {
        chatSearches.append((chat.id, query))
        return true
    }

    func appVersion() -> [String: Any]? {
        return ["version": "13.1.0", "build": "283418", "macos": "Version 26.4"]
    }

    var openedProfiles: [(String, String?)] = []

    func openProfile(_ chat: LocalAgentChat, tab: String?) -> Bool {
        openedProfiles.append((chat.id, tab))
        return true
    }

    var focusedChats: [(String, Int32)] = []
    var messageAtDate: [String: Int32] = ["1": 501]
    var dateLookups: [Int32] = []

    func openChat(_ chat: LocalAgentChat, atMessage id: Int32) -> Bool {
        focusedChats.append((chat.id, id))
        return true
    }

    func messageId(in chat: LocalAgentChat, at timestamp: Int32) -> Int32? {
        dateLookups.append(timestamp)
        return messageAtDate[chat.id]
    }

    var inProgress: [LocalAgentActiveDownload]? = []
    var downloadCommands: [(String, Int32, LocalAgentDownloadCommand)] = []

    func activeDownloads() -> [LocalAgentActiveDownload]? {
        return inProgress
    }

    func controlDownload(chat: LocalAgentChat, messageId: Int32, command: LocalAgentDownloadCommand) -> Bool? {
        guard let index = inProgress?.firstIndex(where: { $0.chat?.id == chat.id && $0.messageId == messageId }) else {
            return inProgress == nil ? nil : false
        }
        downloadCommands.append((chat.id, messageId, command))
        switch command {
        case .pause:
            inProgress?[index].isPaused = true
        case .resume:
            inProgress?[index].isPaused = false
        case .cancel:
            inProgress?.remove(at: index)
        }
        return true
    }

    var storyReplies: [(Int32, String, String)] = []

    func replyToStory(_ id: Int32, of user: LocalAgentChat, text: String) -> String? {
        storyReplies.append((id, user.id, text))
        return nil
    }

    var storyEdits: [(Int32, String)] = []
    var hiddenStories: [(String, Bool)] = []

    func editStoryCaption(_ id: Int32, caption: String) -> String? {
        storyEdits.append((id, caption))
        return nil
    }

    func hideStories(of chat: LocalAgentChat, hidden: Bool) -> String? {
        hiddenStories.append((chat.id, hidden))
        return nil
    }

    var quick: String? = "👍"

    func quickReaction() -> (current: String?, available: [String])? {
        return (quick, ["👍", "❤️", "🔥"])
    }

    func setQuickReaction(_ emoji: String) -> String? {
        quick = emoji
        return nil
    }

    var stickerSearches: [(String, Int)] = []

    func searchStickerSets(_ query: String, limit: Int) -> [[String: Any]]? {
        stickerSearches.append((query, limit))
        return [["title": "Space Cats", "name": "spacecats", "installed": false]]
    }

    var dayAnchors: [Int32] = []

    var dayAnchor: Int32? = 30

    func firstMessage(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> Int32? {
        dayAnchors.append(timestamp)
        return dayAnchor
    }

    var dayIsInOldGroup = false

    func dayEdge(after timestamp: Int32, in chat: LocalAgentChat, topic: Int64?) -> LocalAgentDayEdge {
        if dayIsInOldGroup {
            dayAnchors.append(timestamp)
            return .elsewhere
        }
        return firstMessage(after: timestamp, in: chat, topic: topic).map { .message($0) } ?? .unknown
    }

    var poll: [String: Any]?
    var pollLimit: Int?

    func pollVoters(_ id: Int32, in chat: LocalAgentChat, limit: Int) -> [String: Any]? {
        pollLimit = limit
        return poll
    }

    func resolveChat(_ reference: String) -> LocalAgentChat? {
        let name = reference.hasPrefix("@") ? String(reference.dropFirst()).lowercased() : nil
        return chats.first { $0.id == reference || (name != nil && $0.username == name) }
    }

    func openInvoiceCheckout(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        invoiceCheckoutRequests.append((chat.id, messageId))
        return invoiceCheckoutProblem
    }

    var recentChatLimits: [Int] = []

    func recentChats(limit: Int) -> [LocalAgentChat] {
        recentChatLimits.append(limit)
        onRecentChats?()
        return Array(chats.prefix(limit))
    }

    var unsent = false
    var unsentIds: Set<Int32> = []

    func messages(in chat: LocalAgentChat, limit: Int) -> [LocalAgentMessage] {
        return (1 ... 40).suffix(limit).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000, from: chat.title, outgoing: false, text: "message \($0)", details: LocalAgentMessageDetails(sending: unsent || unsentIds.contains(Int32($0)))) }
    }

    var readProblem: LocalAgentActionError?
    var readProblems: [String: LocalAgentActionError] = [:]
    var readDelay: TimeInterval = 0

    func recentMessages(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<[LocalAgentMessage], LocalAgentActionError> {
        if readDelay > 0 {
            Thread.sleep(forTimeInterval: readDelay)
        }
        if let problem = readProblem ?? readProblems[chat.id] {
            return .failure(problem)
        }
        return .success(messages(in: chat, limit: limit, before: before, topic: topic))
    }

    var cutChats: Set<String> = []
    var upgradedChats: Set<String> = []

    var pagesRead = 0

    func page(in chat: LocalAgentChat, limit: Int, before: Int32?, topic: Int64?) -> Result<LocalAgentHistoryPage, LocalAgentActionError> {
        pagesRead += 1
        return recentMessages(in: chat, limit: limit, before: before, topic: topic).map { LocalAgentHistoryPage(messages: $0, olderNotLoaded: cutChats.contains(chat.id), olderElsewhere: upgradedChats.contains(chat.id) && $0.count < limit) }
    }

    func page(in chat: LocalAgentChat, limit: Int, after: Int32?, topic: Int64?) -> LocalAgentHistoryPage? {
        let found = (1 ... 40).filter { after == nil || Int32($0) > after! }.prefix(limit).map { LocalAgentMessage(id: Int32($0), date: 1_700_000_000, from: chat.title, outgoing: false, text: "message \($0)") }
        return LocalAgentHistoryPage(messages: found, newerNotLoaded: cutChats.contains(chat.id), olderElsewhere: upgradedChats.contains(chat.id) && after == nil)
    }

    func unreadCount() -> (messages: Int32, chats: Int32) {
        return (9, 3)
    }

    func openChat(_ chat: LocalAgentChat) -> Bool {
        opened.append(chat.id)
        return true
    }

    func draft(_ text: String, in chat: LocalAgentChat) -> Bool {
        drafts.append((chat.id, text))
        return true
    }

    func send(_ text: String, to chat: LocalAgentChat) -> Bool {
        return send(text, to: chat, options: LocalAgentSendOptions())
    }

    func messageEffects() -> [String]? {
        return ["🔥", "👍", "❤️"]
    }

    func send(_ text: String, to chat: LocalAgentChat, options: LocalAgentSendOptions) -> Bool {
        sent.append((chat.id, text))
        sentOptions.append(options)
        return true
    }

    func searchMessages(_ query: String, in chat: LocalAgentChat?, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        return chats.filter { chat == nil || $0.id == chat?.id }.map { ($0, LocalAgentMessage(id: 5, date: 1_700_000_000, from: $0.title, outgoing: false, text: "about \(query)")) }
    }

    var folderList: [LocalAgentFolder] = [LocalAgentFolder(id: 2, title: "Work", emoji: "💼", includes: ["groups"], chats: 1), LocalAgentFolder(id: 3, title: "Family", emoji: nil, includes: [], chats: 1)]
    var lastFilter: LocalAgentSearchFilter?

    func searchMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> [(chat: LocalAgentChat, message: LocalAgentMessage)] {
        lastFilter = filter
        return searchMessages(query, in: chat, limit: limit)
    }

    var searchProblem: LocalAgentActionError?

    func foundMessages(_ query: String, in chat: LocalAgentChat?, filter: LocalAgentSearchFilter, limit: Int) -> Result<[(chat: LocalAgentChat, message: LocalAgentMessage)], LocalAgentActionError> {
        if let searchProblem {
            return .failure(searchProblem)
        }
        return .success(searchMessages(query, in: chat, filter: filter, limit: limit))
    }

    private let aroundLock = NSLock()
    private var aroundReads: [String] = []
    var aroundDelay: TimeInterval = 0
    var aroundMissing: Set<String> = []

    var aroundChats: [String] {
        aroundLock.lock()
        defer { aroundLock.unlock() }
        return aroundReads
    }

    func messages(around id: Int32, in chat: LocalAgentChat, count: Int) -> [LocalAgentMessage]? {
        aroundLock.lock()
        aroundReads.append(chat.id)
        let delay = aroundDelay
        let missing = aroundMissing.contains(chat.id)
        aroundLock.unlock()
        if delay > 0 {
            Thread.sleep(forTimeInterval: delay)
        }
        let all = messages(in: chat, limit: 100)
        guard !missing, let index = all.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return Array(all[max(0, index - count) ... min(all.count - 1, index + count)])
    }

    func archivedChats(limit: Int) -> [LocalAgentChat] {
        return [LocalAgentChat(id: "50", title: "Old Club", kind: .group, username: nil, unread: 0)]
    }

    func folders() -> [LocalAgentFolder]? {
        return folderList
    }

    var favoriteStickers = [LocalAgentSavedSticker(id: "0:1", emoji: "👍", animated: false), LocalAgentSavedSticker(id: "0:2", emoji: "😂", animated: true)]
    var sentStickers: [(String, String)] = []
    var recentCleared = false

    func savedStickers(_ list: LocalAgentSavedStickerList) -> [LocalAgentSavedSticker]? {
        return list == .favorites ? favoriteStickers : []
    }

    func sendSavedSticker(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList, to chat: LocalAgentChat) -> String? {
        sentStickers.append((sticker.id, chat.id))
        return nil
    }

    func removeFromSavedStickers(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList) -> String? {
        favoriteStickers.removeAll { $0 == sticker }
        return nil
    }

    func clearRecentStickers() -> Bool {
        recentCleared = true
        return true
    }

    func archivedStickerSets(emoji: Bool) -> [[String: Any]]? {
        return [["title": "Old Cats", "name": "oldcats", "count": 12]]
    }

    func unreadMentionCounts(_ chats: [LocalAgentChat]) -> [String: (mentions: Int, reactions: Int)] {
        return ["-100": (3, 0), "1": (0, 2)]
    }

    func firstUnreadMention(in chat: LocalAgentChat) -> Int32? {
        return chat.id == "-100" ? 41 : nil
    }

    func mutedUntil(_ chats: [LocalAgentChat]) -> [String: Int32] {
        return ["-200": Int32.max, "-100": Int32(Date().timeIntervalSince1970) + 3600, "1": 100]
    }

    var stickerOrder = ["Cats", "Dogs", "Birds"]

    func stickerSetOrder(emoji: Bool) -> [(name: String, title: String)]? {
        return stickerOrder.map { ($0.lowercased(), $0) }
    }

    func reorderStickerSets(_ names: [String], emoji: Bool) -> Bool {
        stickerOrder = names.map { $0.capitalized }
        return true
    }

    var arrangedGifts: [(Int, Bool?, Bool?)] = []

    func arrangeProfileGift(index: Int, hidden: Bool?, pinned: Bool?) -> String? {
        arrangedGifts.append((index, hidden, pinned))
        return nil
    }

    var stealth = LocalAgentStealthMode(activeUntil: nil, cooldownUntil: nil, premium: true)

    func stealthMode() -> LocalAgentStealthMode? {
        return stealth
    }

    func enableStealthMode() -> Bool {
        let now = Int32(Date().timeIntervalSince1970)
        stealth.activeUntil = now + 25 * 60
        stealth.cooldownUntil = now + 3600
        return true
    }

    var callHistoryCleared: Bool?

    func clearCallHistory(forEveryone: Bool) -> String? {
        callHistoryCleared = forEveryone
        return nil
    }

    var frequent: [String]? = ["1", "-100"]

    func frequentContacts() -> [LocalAgentChat]?? {
        return .some(frequent.map { ids in ids.compactMap { id in chats.first { $0.id == id } } })
    }

    func setFrequentContactsEnabled(_ enabled: Bool) -> Bool {
        frequent = enabled ? [] : nil
        return true
    }

    func removeFrequentContact(_ chat: LocalAgentChat) -> Bool {
        frequent?.removeAll { $0 == chat.id }
        return true
    }

    var privacy = LocalAgentPrivacyExceptions(audience: "contacts", allow: [], deny: [])

    func privacyExceptions(_ key: String) -> LocalAgentPrivacyExceptions? {
        return privacy
    }

    func setPrivacyExceptions(_ key: String, _ exceptions: LocalAgentPrivacyExceptions) -> String? {
        privacy = exceptions
        return nil
    }

    var closeFriendIds: [String] = []

    func closeFriends() -> [LocalAgentChat]? {
        return closeFriendIds.compactMap { id in chats.first { $0.id == id } }
    }

    func setCloseFriends(_ friends: [LocalAgentChat]) -> String? {
        closeFriendIds = friends.map { $0.id }
        return nil
    }

    var tagsShown = false
    var premium = true

    func folderTags() -> (shown: Bool, premium: Bool)? {
        return (tagsShown, premium)
    }

    func showFolderTags(_ show: Bool) -> Bool {
        tagsShown = show
        return true
    }

    func reorderFolders(_ ids: [Int32]) -> Bool {
        folderList = ids.compactMap { id in folderList.first { $0.id == id } }
        return true
    }

    func chats(inFolder id: Int32, limit: Int) -> [LocalAgentChat]? {
        calls.append("folder chats \(id)")
        return id == 2 ? [chats[3], chats[1]] : [chats[0]]
    }

    func searchPublic(_ query: String, limit: Int) -> [(chat: LocalAgentChat, subscribers: Int32?)]? {
        return [(LocalAgentChat(id: "-300", title: "Rust News", kind: .channel, username: "rustnews", unread: 0), 12000)]
    }

    func contacts(limit: Int) -> [LocalAgentPerson]? {
        return [LocalAgentPerson(chat: chats[0], lastSeen: "online"), LocalAgentPerson(chat: LocalAgentChat(id: "4", title: "Anna", kind: .user, username: "anna", unread: 0), lastSeen: "recently")]
    }

    func members(of chat: LocalAgentChat, query: String?, adminsOnly: Bool, limit: Int) -> [LocalAgentPerson]? {
        calls.append("members \(chat.id) \(query ?? "-") \(adminsOnly)")
        return [LocalAgentPerson(chat: chats[0], lastSeen: nil, role: "owner")]
    }

    func join(_ chat: LocalAgentChat) -> String? {
        calls.append("join \(chat.id)")
        return nil
    }

    func leave(_ chat: LocalAgentChat) -> Bool {
        calls.append("leave \(chat.id)")
        return true
    }

    func pinChat(_ chat: LocalAgentChat, pinned: Bool) -> String? {
        calls.append("pin chat \(chat.id) \(pinned)")
        return nil
    }

    func createFolder(title: String, emoji: String?, chats: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        calls.append("create \(title) \(emoji ?? "-") \(chats.map { $0.id })")
        return .success(LocalAgentFolder(id: 9, title: title, emoji: emoji, includes: [], chats: chats.count))
    }

    func editFolder(_ id: Int32, title: String?, add: [LocalAgentChat], remove: [LocalAgentChat]) -> Result<LocalAgentFolder, LocalAgentActionError> {
        calls.append("edit folder \(id) \(title ?? "-") +\(add.map { $0.id }) -\(remove.map { $0.id })")
        return .success(LocalAgentFolder(id: id, title: title ?? "Work", emoji: nil, includes: [], chats: 1))
    }

    var lastFolderRules: LocalAgentFolderRules?

    func setFolderRules(_ id: Int32, rules: LocalAgentFolderRules) -> Result<LocalAgentFolder, LocalAgentActionError> {
        calls.append("rules \(id) \(rules.types ?? []) muted \(rules.excludeMuted.map(String.init) ?? "-") read \(rules.excludeRead.map(String.init) ?? "-") archived \(rules.excludeArchived.map(String.init) ?? "-")")
        lastFolderRules = rules
        return .success(LocalAgentFolder(id: id, title: "Work", emoji: rules.emoji, includes: rules.types ?? [], chats: 1, color: rules.color))
    }

    func deleteFolder(_ id: Int32) -> Bool {
        calls.append("delete folder \(id)")
        return true
    }

    var newsLoads = true
    var newsAccess: LocalAgentNewsAccess = .available

    func news(_ feed: LocalAgentNewsFeed, limit: Int, unreadOnly: Bool) -> [LocalAgentPost]? {
        calls.append("news \(feed.rawValue) \(limit) \(unreadOnly)")
        guard newsLoads else {
            return nil
        }
        return chats.filter { $0.kind == .channel || $0.kind == .secret }.map { ($0, LocalAgentMessage(id: 42, date: 1_700_000_000, from: $0.title, outgoing: false, text: "rates are up")) }
    }

    func searchNews(_ query: String, limit: Int) -> [LocalAgentPost]? {
        calls.append("search news \(query) \(limit)")
        return []
    }

    var freeSearches: Int32? = 9

    func searchPosts(_ query: String, limit: Int) -> (posts: [LocalAgentPost], remaining: Int32?)? {
        calls.append("search posts \(query) \(limit)")
        let posts: [LocalAgentPost] = freeSearches == 0 ? [] : [(chats[4], LocalAgentMessage(id: 7, date: 1_700_000_000, from: "Bank", outgoing: false, text: "about \(query)"))]
        return (posts, freeSearches)
    }

    func edit(_ messageId: Int32, in chat: LocalAgentChat, text: String) -> String? {
        calls.append("edit \(chat.id) \(messageId) \(text)")
        return messageId == 666 ? "refused" : nil
    }

    func delete(_ messageIds: [Int32], in chat: LocalAgentChat, forEveryone: Bool) -> Bool {
        calls.append("delete \(chat.id) \(messageIds) \(forEveryone)")
        return true
    }

    func forward(_ messageIds: [Int32], from source: LocalAgentChat, to target: LocalAgentChat) -> Bool {
        calls.append("forward \(source.id)->\(target.id) \(messageIds)")
        return true
    }

    func react(_ messageId: Int32, in chat: LocalAgentChat, emoji: String?) -> Bool {
        calls.append("react \(chat.id) \(messageId) \(emoji ?? "-")")
        return true
    }

    func pin(_ messageId: Int32, in chat: LocalAgentChat, unpin: Bool, silent: Bool) -> String? {
        calls.append("\(unpin ? "unpin" : "pin") \(chat.id) \(messageId)")
        return nil
    }

    func markRead(_ chat: LocalAgentChat) -> Bool {
        calls.append("read \(chat.id)")
        return true
    }

    func mute(_ chat: LocalAgentChat, minutes: Int?) -> Bool {
        calls.append("mute \(chat.id) \(minutes.map(String.init) ?? "forever")")
        return true
    }

    func archive(_ chat: LocalAgentChat, archived: Bool) -> Bool {
        calls.append("archive \(chat.id) \(archived)")
        return true
    }

    var unanswered = false
    var defers = false
    var addonReply: ((String, [String: Any]) -> [String: Any]?)?

    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome {
        confirmations.append(confirmation)
        onConfirm?()
        return defers ? .deferred : unanswered ? .expired : approve ? .approved : .declined
    }

    func addonTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        return addonReply?(name, params)
    }

    var handOffAccepts = false
    var handOffs: [LocalAgentConfirmation] = []

    func handOff(_ confirmation: LocalAgentConfirmation) -> Bool {
        handOffs.append(confirmation)
        return handOffAccepts
    }
}
