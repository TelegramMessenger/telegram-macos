import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public protocol LocalAgentChatSettingsEnvironment: AnyObject {
    func chatSettings(_ chat: LocalAgentChat) -> [String: Any]?
    func setChatSetting(_ chat: LocalAgentChat, key: String, value: Any) -> String?
    func convertToSupergroup(_ chat: LocalAgentChat) -> Result<LocalAgentChat, LocalAgentActionError>
    func startVoiceChat(_ chat: LocalAgentChat, title: String?, liveStream: Bool, scheduleAt: Int32?) -> String?
    func setContactNote(_ user: LocalAgentChat, note: String) -> String?
    func setSavedMessagesView(asChats: Bool) -> String?
    func setAdsEnabled(_ enabled: Bool) -> String?
    func similarBots(_ bot: LocalAgentChat) -> [LocalAgentChat]?
}

public extension LocalAgentChatSettingsEnvironment {
    func chatSettings(_ chat: LocalAgentChat) -> [String: Any]? {
        return nil
    }

    func setChatSetting(_ chat: LocalAgentChat, key: String, value: Any) -> String? {
        return "chat settings are not supported here"
    }

    func convertToSupergroup(_ chat: LocalAgentChat) -> Result<LocalAgentChat, LocalAgentActionError> {
        return .failure(.failed("converting groups is not supported here"))
    }

    func startVoiceChat(_ chat: LocalAgentChat, title: String?, liveStream: Bool, scheduleAt: Int32?) -> String? {
        return "voice chats are not supported here"
    }

    func setContactNote(_ user: LocalAgentChat, note: String) -> String? {
        return "contact notes are not supported here"
    }

    func setSavedMessagesView(asChats: Bool) -> String? {
        return "Saved Messages views are not supported here"
    }

    func setAdsEnabled(_ enabled: Bool) -> String? {
        return "ad settings are not supported here"
    }

    func similarBots(_ bot: LocalAgentChat) -> [LocalAgentChat]? {
        return nil
    }
}

enum LocalAgentChatSetting {
    static let titles: [String: String] = [
        "notify_previews": "message previews in notifications",
        "notify_sound": "notification sound",
        "story_alerts": "alerts for new stories",
        "protect_content": "restrict saving and forwarding",
        "auto_translate": "automatic translation for subscribers",
        "join_to_send": "only members can send messages",
        "join_requests": "admins approve new members",
        "anti_spam": "aggressive anti-spam",
        "reactions": "allowed reactions",
        "discussion_group": "discussion group",
    ]
    static let choices: [String: [String]] = [
        "notify_previews": ["show", "hide", "default"],
        "notify_sound": ["default", "none"],
        "story_alerts": ["on", "off", "default"],
    ]

    static func shown(_ value: Any) -> String {
        if let flag = value as? Bool {
            return flag ? "on" : "off"
        }
        if let list = value as? [String] {
            return list.joined(separator: " ")
        }
        return "\(value)"
    }
}

extension LocalAgentActionDispatcher {
    private func chatSettingValue(_ key: String, _ raw: Any, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        if let options = LocalAgentChatSetting.choices[key] {
            let text = "\(raw)".lowercased()
            guard options.contains(text) else {
                return .failure(.invalid("\(key) is " + options.joined(separator: ", ")))
            }
            return .success(text)
        }
        switch key {
        case "reactions":
            if let list = raw as? [Any] {
                let emoji = list.map { "\($0)".trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !emoji.isEmpty, emoji.count <= 100, emoji.allSatisfy({ $0.count == 1 }) else {
                    return .failure(.invalid("reactions is all, none, or a list of emoji"))
                }
                return .success(emoji)
            }
            let text = "\(raw)".lowercased()
            guard text == "all" || text == "none" else {
                return .failure(.invalid("reactions is all, none, or a list of emoji"))
            }
            return .success(text)
        case "discussion_group":
            let text = "\(raw)".trimmingCharacters(in: .whitespaces)
            if text.lowercased() == "none" {
                return .success("none")
            }
            return chat(["chat": text], permissions: permissions).flatMap { group in
                group.kind == .group ? .success(group.id) : .failure(.invalid("\(group.title) is not a group"))
            }
        default:
            if let flag = raw as? Bool {
                return .success(flag)
            }
            switch "\(raw)".lowercased() {
            case "true", "on":
                return .success(true)
            case "false", "off":
                return .success(false)
            default:
                return .failure(.invalid("\(key) is true or false"))
            }
        }
    }

    func performChatSettings(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "chat_settings":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard let current = self.environment.chatSettings(chat) else {
                    return .failure(.failed(L.chatSettings.actionsSettingsLoadFailed(chat.title)))
                }
                let wanted = (params["settings"] as? [String: Any] ?? [:]).merging(params.filter { LocalAgentChatSetting.titles[$0.key] != nil }) { $1 }
                guard !wanted.isEmpty else {
                    return .success(["chat": chat.json, "settings": current, "note": "Pass a key from settings with a new value to change it; keys missing there aren't available in this chat or need admin rights."])
                }
                var values: [String: Any] = [:]
                var lines: [String] = []
                for key in wanted.keys.sorted() {
                    guard let title = LocalAgentChatSetting.titles[key] else {
                        return .failure(.invalid("no chat setting \(key)"))
                    }
                    guard current[key] != nil else {
                        return .failure(.invalid("\(key) isn't available in “\(chat.title)”" + (chat.kind == .user ? "" : " or needs admin rights")))
                    }
                    switch self.chatSettingValue(key, wanted[key]!, permissions: permissions) {
                    case let .failure(error):
                        return .failure(error)
                    case let .success(value):
                        guard LocalAgentChatSetting.shown(value) != LocalAgentChatSetting.shown(current[key]!) else {
                            continue
                        }
                        values[key] = value
                        lines.append("\(title): \(LocalAgentChatSetting.shown(value))")
                    }
                }
                guard !values.isEmpty else {
                    return .success(["chat": chat.json, "settings": current, "changed": false])
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.chatSettingsActions.changeChatSettingsTitle, text: L.chatSettingsActions.changeSettings(chat.title) + lines.joined(separator: "\n"), actionTitle: L.chatSettingsActions.changeAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    for key in values.keys.sorted() {
                        if let error = self.environment.setChatSetting(chat, key: key, value: values[key]!) {
                            return .failure(.failed(error))
                        }
                    }
                    return .success(["chat": chat.json, "settings": self.environment.chatSettings(chat) ?? current, "changed": true])
                }
            }
        case "convert_to_supergroup":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.chatSettingsActions.convertSupergroupTitle, text: L.chatSettingsActions.convertToSupergroup(chat.title), actionTitle: L.chatSettingsActions.convertAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.convertToSupergroup(chat).map { converted -> Any in ["chat": converted.json, "converted": true] }
                }
            }
        case "start_voice_chat":
            return administeredChat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                let title = LocalAgentActionDispatcher.string(params["title"]).flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }
                let live = params["live_stream"] as? Bool ?? false
                let schedule = LocalAgentActionDispatcher.date(params["schedule_at"])
                if params["schedule_at"] != nil && schedule == nil {
                    return .failure(.invalid("schedule_at must be an ISO 8601 date or unix time in the future"))
                }
                let liveStream = live || chat.kind == .channel
                let startTitle = liveStream ? L.chatSettingsActions.startLiveStreamTitle : L.chatSettingsActions.startVoiceChatTitle
                let startText: String
                if let schedule {
                    let date = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(schedule)))
                    startText = liveStream ? L.chatSettingsActions.scheduleLiveStream(chat.title, date) : L.chatSettingsActions.scheduleVoiceChat(chat.title, date)
                } else {
                    startText = liveStream ? L.chatSettingsActions.startLiveStreamNow(chat.title) : L.chatSettingsActions.startVoiceChatNow(chat.title)
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: startTitle, text: startText, actionTitle: schedule == nil ? L.chatSettingsActions.startAction : L.chatSettingsActions.scheduleAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.startVoiceChat(chat, title: title, liveStream: live, scheduleAt: schedule) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "started": schedule == nil, "scheduled": schedule != nil])
                }
            }
        case "contact_note":
            return person(params, permissions: permissions).flatMap { user -> Result<Any, LocalAgentActionError> in
                let note = LocalAgentActionDispatcher.string(params["note"]) ?? ""
                guard note.count <= 1024 else {
                    return .failure(.invalid("note is at most 1024 characters"))
                }
                return self.confirmIfNeeded(rule, self.request(note.isEmpty ? L.chatSettingsActions.clearNoteAbout(user.title) : L.chatSettingsActions.savePrivateNoteAbout(user.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setContactNote(user, note: note) {
                        return .failure(.failed(error))
                    }
                    return .success(["user": user.json, "note": note])
                }
            }
        case "saved_messages_view":
            let view = LocalAgentActionDispatcher.string(params["view"])?.lowercased()
            guard view == "chats" || view == "messages" else {
                return .failure(.invalid("view is chats (grouped by who they came from) or messages (one list)"))
            }
            return confirmIfNeeded(rule, request(L.chatSettingsActions.showSavedMessages(view!))).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setSavedMessagesView(asChats: view == "chats") {
                    return .failure(.failed(error))
                }
                return .success(["saved_messages_view": view!])
            }
        case "hide_ads":
            guard let hide = params["hide"] as? Bool else {
                return .failure(.invalid("hide is true or false"))
            }
            return confirmIfNeeded(rule, request(hide ? L.chatSettingsActions.hideSponsoredMessagesChannels : L.chatSettingsActions.showSponsoredMessagesChannels)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setAdsEnabled(!hide) {
                    return .failure(.failed(error))
                }
                return .success(["ads_hidden": hide])
            }
        case "similar_bots":
            return chat(params, permissions: permissions).flatMap { bot -> Result<Any, LocalAgentActionError> in
                guard bot.kind == .bot else {
                    return .failure(.invalid("\(bot.title) is not a bot; similar_channels works for channels"))
                }
                return self.confirmIfNeeded(rule, self.request(L.chatSettingsActions.lookUpBotsSimilar(bot.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let bots = self.environment.similarBots(bot) else {
                        return .failure(.failed(L.chatSettings.actionsSimilarBotsLoadFailed))
                    }
                    return .success(["bot": bot.json, "similar": bots.map(\.json)])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func chatSettings(_ chat: LocalAgentChat) -> [String: Any]? {
        guard let peerId = peerId(chat) else {
            return nil
        }
        guard let loaded = wait(context.account.postbox.transaction { transaction -> (Peer?, CachedPeerData?, TelegramPeerNotificationSettings?) in
            (transaction.getPeer(peerId), transaction.getPeerCachedData(peerId: peerId), transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings)
        }), let peer = loaded.0 else {
            return nil
        }
        let cached = loaded.1
        let notifications = loaded.2 ?? .defaultSettings
        var settings: [String: Any] = [:]
        switch notifications.displayPreviews {
        case .show:
            settings["notify_previews"] = "show"
        case .hide:
            settings["notify_previews"] = "hide"
        case .default:
            settings["notify_previews"] = "default"
        }
        switch notifications.messageSound {
        case .none:
            settings["notify_sound"] = "none"
        default:
            settings["notify_sound"] = "default"
        }
        if peer is TelegramUser || { if case .broadcast = ($0 as? TelegramChannel)?.info { return true } else { return false } }(peer) {
            switch notifications.storySettings.mute {
            case .muted:
                settings["story_alerts"] = "off"
            case .unmuted:
                settings["story_alerts"] = "on"
            case .default:
                settings["story_alerts"] = "default"
            }
        }
        if let user = peer as? TelegramUser, user.botInfo == nil, peerId != context.peerId {
            settings["protect_content"] = (cached as? CachedUserData)?.flags.contains(.copyProtectionEnabled) ?? false
        }
        if let group = peer as? TelegramGroup, case .creator = group.role {
            settings["protect_content"] = group.flags.contains(.copyProtectionEnabled)
        }
        if let channel = peer as? TelegramChannel, channel.hasPermission(.changeInfo) {
            settings["protect_content"] = channel.flags.contains(.copyProtectionEnabled)
            let data = cached as? CachedChannelData
            if case let .known(reactions) = data?.reactionSettings {
                switch reactions.allowedReactions {
                case .all:
                    settings["reactions"] = "all"
                case .empty:
                    settings["reactions"] = "none"
                case let .limited(list):
                    settings["reactions"] = list.compactMap { reaction -> String? in
                        if case let .builtin(emoji) = reaction {
                            return emoji
                        }
                        return nil
                    }
                }
            }
            if case .broadcast = channel.info {
                settings["auto_translate"] = channel.flags.contains(.autoTranslateEnabled)
                if case let .known(linked) = data?.linkedDiscussionPeerId {
                    settings["discussion_group"] = linked.map { String($0.toInt64()) } ?? "none"
                }
            } else {
                settings["join_to_send"] = channel.flags.contains(.joinToSend)
                settings["join_requests"] = channel.flags.contains(.requestToJoin)
                if channel.hasPermission(.banMembers) {
                    settings["anti_spam"] = data?.flags.contains(.antiSpamEnabled) ?? false
                }
            }
        }
        return settings
    }

    private func outcomeOf<T, E>(_ signal: Signal<T, E>, failed: String) -> String? {
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return failed
        case .none:
            return L.chatSettings.actionsAnswerTimedOut
        }
    }

    func setChatSetting(_ chat: LocalAgentChat, key: String, value: Any) -> String? {
        guard let peerId = peerId(chat) else {
            return L.chatSettings.actionsChatUnavailable
        }
        let peers = context.engine.peers
        let flag = value as? Bool ?? false
        switch key {
        case "notify_previews":
            let previews: PeerNotificationDisplayPreviews = value as? String == "show" ? .show : (value as? String == "hide" ? .hide : .default)
            return wait(peers.updatePeerDisplayPreviewsSetting(peerId: peerId, threadId: nil, displayPreviews: previews) |> take(1), timeout: 15) == nil ? L.chatSettings.actionsTimedOut : nil
        case "notify_sound":
            return wait(peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: nil, sound: value as? String == "none" ? .none : .default) |> take(1), timeout: 15) == nil ? L.chatSettings.actionsTimedOut : nil
        case "story_alerts":
            let mute: PeerStoryNotificationSettings.Mute = value as? String == "off" ? .muted : (value as? String == "on" ? .unmuted : .default)
            return wait(peers.updatePeerStoriesMutedSetting(peerId: peerId, mute: mute) |> take(1), timeout: 15) == nil ? L.chatSettings.actionsTimedOut : nil
        case "protect_content":
            guard let result = wait(peers.toggleMessageCopyProtection(peerId: peerId, enabled: flag) |> take(1), timeout: 20) else {
                return L.chatSettings.actionsTimedOut
            }
            if case .requested = result {
                return flag ? nil : L.chatSettings.actionsForwardingConsentRequired(chat.title)
            }
            return nil
        case "auto_translate":
            return outcomeOf(peers.toggleAutoTranslation(peerId: peerId, enabled: flag), failed: L.chatSettings.actionsBoostsRequired)
        case "join_to_send":
            return outcomeOf(peers.toggleChannelJoinToSend(peerId: peerId, enabled: flag), failed: L.chatSettings.actionsChangeFailed)
        case "join_requests":
            return outcomeOf(peers.toggleChannelJoinRequest(peerId: peerId, enabled: flag), failed: L.chatSettings.actionsPublicGroupUsernameRequired)
        case "anti_spam":
            return wait(peers.toggleAntiSpamProtection(peerId: peerId, enabled: flag) |> take(1), timeout: 15) == nil ? L.chatSettings.actionsTimedOut : nil
        case "reactions":
            let allowed: PeerAllowedReactions
            if let list = value as? [String] {
                allowed = .limited(list.map { .builtin($0) })
            } else {
                allowed = value as? String == "all" ? .all : .empty
            }
            return outcomeOf(peers.updatePeerReactionSettings(peerId: peerId, reactionSettings: PeerReactionSettings(allowedReactions: allowed, maxReactionCount: nil, starsAllowed: nil)), failed: L.chatSettings.actionsReactionsChangeFailed)
        case "discussion_group":
            let group = (value as? String).flatMap { $0 == "none" ? nil : Int64($0).flatMap(TelegramAgentEnvironment.peerId) }
            switch finish(peers.updateGroupDiscussionForChannel(channelId: peerId, groupId: group), timeout: 20) {
            case .some(.none):
                return nil
            case let .some(.some(error)):
                switch error {
                case .groupHistoryIsCurrentlyPrivate:
                    return L.chatSettings.actionsHistoryHidden
                case .hasNotPermissions:
                    return L.chatSettings.actionsAdminRequired
                case .tooManyChannels:
                    return L.chatSettings.actionsTooManyLinkedChannels
                default:
                    return L.chatSettings.actionsLinkFailed
                }
            case .none:
                return L.chatSettings.actionsTimedOut
            }
        default:
            return L.chatSettings.actionsUnknownSetting(key)
        }
    }

    func convertToSupergroup(_ chat: LocalAgentChat) -> Result<LocalAgentChat, LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed(L.chatSettings.actionsChatUnavailable))
        }
        guard peerId.namespace == Namespaces.Peer.CloudGroup else {
            return .success(chat)
        }
        var failure: ConvertGroupToSupergroupError?
        let signal = context.engine.peers.convertGroupToSupergroup(peerId: peerId) |> map(Optional.init) |> `catch` { error -> Signal<PeerId?, NoError> in
            failure = error
            return .single(nil)
        }
        guard let result = wait(signal |> take(1), timeout: 30) else {
            return .failure(.failed(L.chatSettings.actionsAnswerTimedOut))
        }
        guard let converted = result, let peer = wait(context.account.postbox.transaction { $0.getPeer(converted) }).flatMap({ $0 }) else {
            if case .tooManyChannels = failure {
                return .failure(.failed(L.chatSettings.actionsTooManyMemberships))
            }
            return .failure(.failed(L.chatSettings.actionsCreatorRequired))
        }
        return .success(self.chat(from: peer, unread: nil))
    }

    func startVoiceChat(_ chat: LocalAgentChat, title: String?, liveStream: Bool, scheduleAt: Int32?) -> String? {
        guard let peerId = peerId(chat) else {
            return L.chatSettings.actionsChatUnavailable
        }
        let signal = context.engine.calls.createGroupCall(peerId: peerId, title: title, scheduleDate: scheduleAt, isExternalStream: liveStream) |> map(Optional.init) |> `catch` { _ -> Signal<GroupCallInfo?, NoError> in .single(nil) }
        guard let created = wait(signal |> take(1), timeout: 20) else {
            return L.chatSettings.actionsAnswerTimedOut
        }
        guard created != nil else {
            return L.chatSettings.actionsVoiceChatStartFailed
        }
        if scheduleAt == nil, let active = wait(context.account.postbox.transaction { ($0.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.activeCall }, timeout: 5).flatMap({ $0 }), AppActions.isRegistered(.localAgentJoinVoiceChat) {
            let context = self.context
            onMain { AppActions.perform(.localAgentJoinVoiceChat, context, (peerId, active)) }
        }
        return nil
    }

    func setContactNote(_ user: LocalAgentChat, note: String) -> String? {
        guard let peerId = peerId(user) else {
            return L.chatSettings.actionsPersonUnavailable
        }
        return outcomeOf(context.engine.contacts.updateContactNote(peerId: peerId, text: note, entities: []), failed: L.chatSettings.actionsNoteSaveFailed)
    }

    func setSavedMessagesView(asChats: Bool) -> String? {
        context.engine.peers.updateSavedMessagesViewAsTopics(value: asChats)
        return nil
    }

    func setAdsEnabled(_ enabled: Bool) -> String? {
        return outcomeOf(context.engine.accountData.updateAdMessagesEnabled(enabled: enabled), failed: L.chatSettings.actionsPremiumRequiredToHideAds)
    }

    func similarBots(_ bot: LocalAgentChat) -> [LocalAgentChat]? {
        guard let peerId = peerId(bot), let found = wait(context.engine.peers.recommendedBots(peerId: peerId) |> take(1), timeout: 15) else {
            return nil
        }
        return found?.bots.map { self.chat(from: $0._asPeer(), unread: nil) } ?? []
    }
}
