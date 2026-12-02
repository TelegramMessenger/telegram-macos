import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class ScreenResponderPriorityTests: XCTestCase {
    static let legacyMedium: [String: String] = [
        "affiliate.programs": "Affiliate_PeerController",
        "ai.access.agent": "AIAssistantSafetyController",
        "ai.agent.edit": "AIAgentEditController",
        "ai.agent.instructions": "AIAgentProfileController",
        "ai.agent.profile": "AIAgentProfileController",
        "ai.chat.profile": "AIConversationProfileController",
        "ai.group.profile": "AIConversationProfileController",
        "ai.routine": "AIRoutineEditorController",
        "ai.settings": "AIAssistantSettingsController",
        "ai.sidebar": "AIAssistantSidebarController",
        "business.chatbot": "BusinessChatbotController",
        "business.hours": "BusinessHoursController",
        "business.hours.day": "BusinessHoursController",
        "business.intro": "BusinessIntroController",
        "business.links": "BusinessLinksController",
        "business.location": "BusinessLocationController",
        "business.message": "BusinessMessageController",
        "business.quickreplies": "BusinessQuickReplyController",
        "calls.settings": "CallSettingsController",
        "channel.create": "CreateChannelController",
        "channel.discussion": "ChannelDisscussionGroup",
        "channel.groupemojipack": "GroupEmojiPackController",
        "channel.similar": "SimilarChannelsController",
        "channel.suggestpost": "SuggestPostController",
        "chatlist.savedpeers": "SavedPeersController",
        "community.admins": "CommunityAdminsController",
        "community.edit": "CommunityEditController",
        "community.intro": "CommunitiesController",
        "forum.settings": "ForumSettingsController",
        "forum.topic": "ForumTopicInfoController",
        "hiddenchats.phrase": "HiddenChatsPhraseController",
        "invitelinks.joinrequests": "RequestJoinMemberListController",
        "message.pollstats": "MessagePollStatsController",
        "monetization.revenue": "FragmentMonetizationController",
        "monetization.stars": "FragmentStarMonetizationController",
        "peer.editbotusername": "EditBotUsernameController",
        "peerinfo.groupmembers": "PeerMediaGroupMembersController",
        "peerinfo.prehistory": "PreHistorySettingsController",
        "peerinfo.reactions": "ReactionsSettingsController",
        "peerinfo.similarbots": "SimilarBotsController",
        "profile.groupsincommon": "GroupsInCommonViewController",
        "proxy.edit": "ProxyListController",
        "proxy.list": "ProxyListController",
        "report.complicated": "ComplicatedReportController",
        "settings.appearance": "AppAppearanceViewController",
        "settings.appupdate": "AppUpdateViewController",
        "settings.autonight": "AutoNightViewController",
        "settings.autoremove": "GlobalAutoremoveMessagesController",
        "settings.developer": "DeveloperViewController",
        "settings.editAccountInfo": "EditAccountInfoController",
        "settings.folders": "ChatListFiltersListController",
        "settings.language": "LanguageController",
        "settings.litemode": "LiteModeController",
        "settings.lockdown": "LockdownSettingsController",
        "settings.network_usage": "NetworkUsageStatsController",
        "settings.notificationcategory": "NotificationCategorySettingsController",
        "settings.notifications": "NotificationPreferencesController",
        "settings.notificationsound": "NotificationSoundController",
        "settings.privacy.messages": "MessagesPrivacyController",
        "settings.reactionnotifications": "ReactionNotificationSettingsController",
        "settings.shortcuts": "ShortcutListController",
        "settings.twostep": "TwoStepVerificationUnlockController",
        "settings.twostep.entry": "TwoStepVerificationUnlockController",
        "settings.twostep.reset": "TwoStepVerificationUnlockController",
        "settings.username": "UsernameController",
        "stars.gift.transfer.confirm": "GiftTransferConfirmation",
        "stars.peer_gifts": "PeerMediaGiftsController",
        "statistics.groups": "GroupsStatsController",
        "stickers.customEmoji": "CustomEmojiController",
        "storage.chats": "StorageUsage_Block_Chats",
        "storage.exceptions": "DataStorageExceptions",
        "storage.medialist": "StorageUsage_Block_MediaList",
        "widget.emptychat": "EmptyChatViewController",
    ]

    private func bundledScreens() throws -> [(id: String, document: Document)] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            if url.lastPathComponent == ".build" || url.lastPathComponent == "Tests" {
                walker.skipDescendants()
                continue
            }
            guard LoomScreenBuild.isCompiled(url.lastPathComponent), url.deletingLastPathComponent().lastPathComponent == "Loom", url.path.contains("/Sources/") else { continue }
            found.append(url)
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        return try found.sorted { $0.path < $1.path }.compactMap { url in
            guard let binary = try LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary else { return nil }
            return (id: url.deletingPathExtension().lastPathComponent, document: try Document(data: binary))
        }
    }

    func testScreensReplacingLegacyControllersKeepTheirResponderPriority() throws {
        var expected = Self.legacyMedium.mapValues { (controller: $0, priority: "medium") }
        expected["wallet.authorize"] = (controller: "WalletAuthorizeController", priority: "supreme")
        expected["webapp.popup"] = (controller: "NSAlert", priority: "supreme")
        let screens = try bundledScreens()
        XCTAssertGreaterThan(screens.count, 300)
        var seen = Set<String>()
        for (id, document) in screens {
            let priority = document.meta["priority"]
            if let legacy = expected[id] {
                seen.insert(id)
                XCTAssertEqual(priority, .string(legacy.priority), "\(id) replaced \(legacy.controller), whose responderPriority is .\(legacy.priority)")
            } else {
                XCTAssertNil(priority, "\(id) has no recorded legacy priority override, so it keeps the LoomScreenController default .low")
            }
        }
        XCTAssertEqual(seen, Set(expected.keys))
    }
}
