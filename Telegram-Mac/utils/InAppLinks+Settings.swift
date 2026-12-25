import LoomUI
import Foundation
import InputDataUI
import NetworkPrimitives
import PremiumUI
import QrStudioUI
import SettingsUI
import StarsUI
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramUtils

private func notificationCategoryFocus(_ section: InAppSettingsSection.NotificationsSubSection.ChatNotificationSubSection) -> String {
    switch section {
    case .edit: return ""
    case .show: return "enabled"
    case .preview: return "previews"
    case .sound: return "sound"
    case .add_exception: return "addException"
    case .delete_exceptions: return "deleteAll"
    }
}

private func notificationGeneralFocus(_ section: InAppSettingsSection.NotificationsSubSection?) -> String {
    switch section {
    case .include_channels: return "includeChannels"
    case .include_muted_chats: return "includeMutedChats"
    case .count_unread_messages: return "unreadCountCategory"
    case .sound: return "tone"
    case .message_effect: return "messageEffect"
    case .badge: return "badgeEnabled"
    case .show: return "messagePreviews"
    case .accounts: return "allAccounts"
    case .new_contacts: return "joinedNotifications"
    case .reset: return "reset"
    default: return ""
    }
}

private func storiesNotificationFocus(_ section: InAppSettingsSection.NotificationsSubSection.StoriesNotificationSubSection?) -> String {
    switch section {
    case .new: return "enabled"
    case .important: return "important"
    case .show_sender: return "previews"
    case .sound: return "sound"
    case .add_exception: return "addException"
    case .delete_exceptions: return "deleteAll"
    case .none: return ""
    }
}

private func reactionsNotificationFocus(_ section: InAppSettingsSection.NotificationsSubSection.ReactionsNotificationSubSection?) -> String {
    switch section {
    case .messages: return "messages"
    case .show_sender: return "showSender"
    case .sound: return "sound"
    case .stories, .none: return ""
    }
}

private func selectivePrivacyKind(for subSection: InAppSettingsSection.PrivacySubSection) -> SelectivePrivacySettingsKind? {
    switch subSection {
    case .phone: return .phoneNumber
    case .last_seen: return .presence
    case .calls, .p2p: return .voiceCalls
    case .forwards: return .forwards
    case .profile_photos: return .profilePhoto
    case .bio: return .bio
    case .birthday: return .birthday
    case .gifts: return .gifts
    case .voice: return .voiceMessages
    case .invites: return .groupInvitations
    case .saved_music: return .savedMusic
    default: return nil
    }
}

extension LinkResolver {
    func settings(_ section: InAppSettingsSection, afterComplete: @escaping (Bool) -> Void) {
        let navigation = context.bindings.rootNavigation()
        func push(_ controller: LoomScreenHost?) {
            guard let controller else { return afterComplete(false) }
            navigation.push(controller)
            afterComplete(true)
        }
        func page(_ id: String, focus: String? = nil, native: [String: Any] = [:]) {
            afterComplete(LoomScreens.open(id, context: context, state: focus.map { ["focus": .string($0)] } ?? [:], native: native, presentation: .push, navigation: navigation) != nil)
        }
        func category(_ category: String, _ focus: String, stories: Bool = false) {
            afterComplete(LoomScreens.open("settings.notificationcategory", context: context, state: ["category": .string(category), "stories": .bool(stories), "focus": .string(focus)], presentation: .push, navigation: navigation) != nil)
        }
        switch section {
        case .themes, .appearance(nil): return page("settings.appearance")
        case .appearance(.text_size): return page("settings.appearance", focus: "theme_text_size")
        case .appearance(.themes): return page("settings.appearance", focus: "theme_list")
        case .appearance(.color_theme): return page("settings.appearance", focus: "theme_accent_list")
        case .appearance(.stickers_and_emoji): return page("stickers.installed")
        case .appearance(.wallpapers): present(LoomScreens.modal("wallpaper.picker", context: context))
        case .devices(nil): return page("settings.sessions")
        case .devices(.auto_terminate): return page("settings.sessions", focus: "ttl")
        case .devices(.terminate_sessions):
            LoomAppUI.ask(L.recentSessions.confirmTerminateOthers, for: window) { answer in
                if answer.ok { _ = pending(context.activeSessionsContext.removeOther()).start() }
            }
        case .folders(nil), .folders(.edit): return push(LoomScreens.controller("settings.folders", context: context, native: ["environment": context]) as? LoomScreenHost)
        case .folders(.new):
            LoomScreens.open("settings.folders.folder", context: context, native: ["environment": context, "filter": ChatListFilter.new(excludeIds: []), "isNew": true], presentation: .push, navigation: navigation)
        case .privacy(nil): return page("settings.privacy")
        case .privacy(.blocked): return page("settings.blocked")
        case .privacy(.passcode): return page("settings.passcode_settings")
        case .privacy(.data_settings): return page("sessions.websites")
        case .privacy(.two_step), .password:
            let reset: () -> Void = { [context] in removeUntilPrivacyAndSecurity(context.bindings.rootNavigation()) }
            return page("settings.twostep", native: ["resetRoot": reset])
        case .privacy(.email):
            let data: Signal<TwoStepAuthData?, NoError> = context.engine.auth.twoStepAuthData() |> map(Optional.init) |> `catch` { _ in .single(nil) }
            _ = pending(data).start(next: { data in
                LoomScreens.open("passkeys.setup_email", context: context, state: ["hasPattern": .bool(data?.loginEmailPattern != nil)], presentation: .modal)
            })
        case .privacy(.auto_delete):
            _ = pending(context.engine.privacy.requestAccountPrivacySettings()).start(next: { privacy in
                let updated: (Int32, Bool) -> Void = { timeout, _ in
                    _ = context.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: timeout).start()
                }
                LoomScreens.open("settings.autoremove", context: context, native: ["privacy": privacy, "updated": updated], presentation: .push, navigation: navigation)
            })
        case let .privacy(section?):
            if let kind = selectivePrivacyKind(for: section) {
                _ = pending(context.engine.privacy.requestAccountPrivacySettings()).start(next: { info in
                    LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(shortcut: kind, settings: info)], presentation: .push, navigation: navigation)
                })
            }
        case .enable_log:
            if !Logger.shared.logToFile {
                MTLogSetEnabled(true)
                _ = updateLoggingSettings(accountManager: context.sharedContext.accountManager, { $0.withUpdatedLogToFile(true) }).start()
                Logger.shared.logToFile = true
                LoomAppUI.ask(L.log.restartInfo, ok: L.common.restart, for: window) { if $0.ok { restartApp() } }
            } else {
                LoomAppUI.toast(L.logs.enabled, for: window)
            }
        case .phone_privacy: return settings(.privacy(.phone), afterComplete: afterComplete)
        case .send_gift(nil): multigift(context: context)
        case .send_gift(.self_): present(LoomScreens.modal("stars.gifting", context: context, native: ["peerId": context.peerId]))
        case .ask_question:
            _ = pending(context.engine.peers.supportPeerId()).start(next: { peerId in
                guard let peerId else { return }
                openChatWithLockdown(context, peerId: peerId, navigation: navigation)
            })
        case .faq: _ = pending(resolveFaq(context: context)).start()
        case .privacy_policy: execute(inapp: .external(link: "https://telegram.org/privacy", true))
        case .search:
            guard let main = context.bindings.mainViewController else { break }
            main.showPreferences()
            let account = main.settings
            _ = (account.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak account] _ in
                DispatchQueue.main.async { account?.focusSearch(animated: true) }
            })
        case let .business(subSection):
            LoomScreens.open("premium.boarding", context: context, state: ["sourceName": "businessStandalone"],
                native: ["focus": (subSection == .do_not_hide_ads ? PremiumBoardingEntryTag.toggleAds : nil) as Any], presentation: .push, navigation: navigation)
        case .stars(nil): present(LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.account]))
        case .stars(.top_up): present(LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.buy(suffix: nil, amount: nil)]))
        case .stars(.stats):
            LoomScreens.open("monetization.stars", context: context, native: ["peerId": context.peerId], presentation: .push, navigation: navigation)
        case .stars(.gift): multigift(context: context, type: .stars)
        case .stars(.earn):
            LoomScreens.open("affiliate.programs", context: context, state: ["peerId": .string(String(context.peerId.toInt64()))], presentation: .push, navigation: navigation)
        case .premium: present(LoomScreens.controller("premium.boarding", context: context) as? ModalPresentable)
        case .language: return page("settings.language")
        case let .translation(subSection): return page("settings.language", focus: subSection == .do_not_translate ? "doNotTranslate" : "")
        case .ton: present(LoomScreens.modal("stars.list", context: context, native: ["currency": CurrencyAmount.Currency.ton, "source": Star_ListScreenSource.account]))
        case .data(nil): return page("settings.data_storage")
        case .data(.auto_download): return page("settings.data_storage", focus: "reset")
        case .data(.storage): return page("storage.usage")
        case .data(.network):
            guard LoomScreens.open("settings.network_usage", context: context, presentation: .push, navigation: navigation) != nil else { return }
        case let .data(.proxy(subSection)):
            LoomScreens.open("proxy.list", context: context, presentation: .push, navigation: navigation)
            if subSection == .add {
                delay(0.3, closure: {
                    LoomScreens.open("proxy.edit", context: context, presentation: .push, navigation: navigation)
                })
            }
        case let .notifications(.private_chats(chat)): return category("privateChats", chat.map(notificationCategoryFocus) ?? "")
        case let .notifications(.groups(chat)): return category("groupChats", chat.map(notificationCategoryFocus) ?? "")
        case let .notifications(.channels(chat)): return category("channels", chat.map(notificationCategoryFocus) ?? "")
        case let .notifications(.stories(stories)): return category("stories", storiesNotificationFocus(stories), stories: true)
        case let .notifications(.reactions(reactions)): return page("settings.reactionnotifications", focus: reactionsNotificationFocus(reactions))
        case let .notifications(section): return page("settings.notifications", focus: notificationGeneralFocus(section))
        case .calls(nil): context.bindings.mainViewController?.showCalls()
        case .calls(.start_call): context.loomAppData.newConference()
        case let .edit_profile(subSection):
            return afterComplete(LoomScreens.open("settings.editAccountInfo", context: context, state: ["focus": .string(subSection == .username ? "username" : "")], presentation: .push) != nil)
        case .change_number:
            return afterComplete(LoomScreens.open("settings.phone.intro", context: context, presentation: .modal) != nil)
        case .my_stories:
            return page("stories.media.grid", native: ["peerId": context.peerId, "standalone": true])
        case .my_profile: PeerInfoSession.push(navigation: navigation, context: context, peerId: context.peerId)
        case .qr_code: showQrStudio(context: context, peerId: context.peerId)
        case .power_saving: return page("settings.litemode")
        case .general: context.bindings.mainViewController?.showPreferences()
        case .chat: context.bindings.mainViewController?.showChatList()
        }
        afterComplete(true)
    }
}
