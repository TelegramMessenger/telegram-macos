import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentNotificationException: Equatable {
    public var chat: LocalAgentChat
    public var mute: String
    public var mutedUntil: Int32?
    public var previews: String
    public var customSound: Bool

    public init(chat: LocalAgentChat, mute: String, mutedUntil: Int32? = nil, previews: String, customSound: Bool) {
        self.chat = chat
        self.mute = mute
        self.mutedUntil = mutedUntil
        self.previews = previews
        self.customSound = customSound
    }
}

public struct LocalAgentRemovedMember: Equatable {
    public var chat: LocalAgentChat
    public var until: Int32?
    public var date: Int32

    public init(chat: LocalAgentChat, until: Int32?, date: Int32) {
        self.chat = chat
        self.until = until
        self.date = date
    }
}

public protocol LocalAgentAccountListsEnvironment: AnyObject {
    func notificationExceptions() -> [LocalAgentNotificationException]?
    func recentSearches() -> [LocalAgentChat]?
    func clearRecentSearches() -> Bool
    func premiumLimits() -> (isPremium: Bool, free: [String: Int], premium: [String: Int])?
    func removedMembers(of chat: LocalAgentChat, limit: Int) -> [LocalAgentRemovedMember]?
}

public extension LocalAgentAccountListsEnvironment {
    func notificationExceptions() -> [LocalAgentNotificationException]? {
        return nil
    }

    func recentSearches() -> [LocalAgentChat]? {
        return nil
    }

    func clearRecentSearches() -> Bool {
        return false
    }

    func premiumLimits() -> (isPremium: Bool, free: [String: Int], premium: [String: Int])? {
        return nil
    }

    func removedMembers(of chat: LocalAgentChat, limit: Int) -> [LocalAgentRemovedMember]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performAccountLists(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        let formatter = ISO8601DateFormatter()
        switch action {
        case "notification_exceptions":
            return confirmIfNeeded(rule, request(L10n.listsAndLimitsActionsViewNotificationExceptions)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let exceptions = self.environment.notificationExceptions() else {
                    return .failure(.failed(L10n.listsAndLimitsActionsNotificationExceptionsLoadFailed))
                }
                let items = self.visibleItems(exceptions, chat: \.chat, permissions: permissions).map { item -> [String: Any] in
                    var object: [String: Any] = ["chat": item.chat.json, "mute": item.mute, "previews": item.previews, "custom_sound": item.customSound]
                    if let until = item.mutedUntil {
                        object["muted_until"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(until)))
                    }
                    return object
                }
                return .success(["exceptions": items, "note": L10n.listsAndLimitsActionsNotificationExceptionsNote])
            }
        case "recent_searches":
            return confirmIfNeeded(rule, request(L10n.listsAndLimitsActionsViewRecentSearches)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let chats = self.environment.recentSearches() else {
                    return .failure(.failed(L10n.listsAndLimitsActionsRecentSearchesLoadFailed))
                }
                return .success(["chats": self.visible(chats, permissions: permissions).map(\.json)])
            }
        case "clear_recent_searches":
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.listsAndLimitsActionsClearRecentSearchesTitle, text: L10n.listsAndLimitsActionsClearRecentSearchesConfirmation, actionTitle: L10n.listsAndLimitsActionsClear)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.clearRecentSearches() ? .success(["cleared": true]) : .failure(.failed(L10n.listsAndLimitsActionsClearRecentSearchesFailed))
            }
        case "premium_limits":
            return confirmIfNeeded(rule, request(L10n.listsAndLimitsActionsViewLimits)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let limits = self.environment.premiumLimits() else {
                    return .failure(.failed(L10n.listsAndLimitsActionsLimitsLoadFailed))
                }
                return .success(["premium": limits.isPremium, "limits": limits.isPremium ? limits.premium : limits.free, "free": limits.free, "with_premium": limits.premium, "note": L10n.listsAndLimitsActionsUploadLimitNote])
            }
        case "removed_members":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind == .group || chat.kind == .channel else {
                    return .failure(.invalid("removed_members works for groups and channels"))
                }
                let limit = LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1 ... 200)
                return self.confirmIfNeeded(rule, self.request(L10n.listsAndLimitsActionsViewRemovedMembers(chat.title))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let members = self.environment.removedMembers(of: chat, limit: limit) else {
                        return .failure(.failed(L10n.listsAndLimitsActionsRemovedMembersPermissionDenied(chat.title)))
                    }
                    let items = members.prefix(limit).map { item -> [String: Any] in
                        var object = item.chat.json
                        object["removed_at"] = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.date)))
                        object["until"] = item.until.map { formatter.string(from: Date(timeIntervalSince1970: TimeInterval($0))) } ?? "forever"
                        return object
                    }
                    return .success(["chat": chat.json, "removed": Array(items), "note": L10n.listsAndLimitsActionsRemovedMembersNote])
                }
            }
        default:
            return nil
        }
    }

    func visibleItems<T>(_ items: [T], chat: KeyPath<T, LocalAgentChat>, permissions: LocalAgentPermissions) -> [T] {
        return items.filter { !$0[keyPath: chat].isNeverAvailable && !permissions.isBlocked($0[keyPath: chat]) }
    }
}

extension TelegramAgentEnvironment {
    func notificationExceptions() -> [LocalAgentNotificationException]? {
        guard let list = wait(context.engine.peers.notificationExceptionsList() |> take(1), timeout: 20) else {
            return nil
        }
        return list.settings.compactMap { peerId, settings -> LocalAgentNotificationException? in
            guard let peer = list.peers[peerId], self.agentCanSee(peerId) else {
                return nil
            }
            let mute: String
            var until: Int32?
            switch settings.muteState {
            case .default:
                mute = "default"
            case .unmuted:
                mute = "unmuted"
            case let .muted(value):
                mute = "muted"
                until = value < Int32.max - 1 ? value : nil
            }
            let previews: String
            switch settings.displayPreviews {
            case .default:
                previews = "default"
            case .show:
                previews = "show"
            case .hide:
                previews = "hide"
            }
            return LocalAgentNotificationException(chat: chat(from: peer._asPeer(), unread: nil), mute: mute, mutedUntil: until, previews: previews, customSound: settings.messageSound != .default)
        }.sorted { $0.chat.title < $1.chat.title }
    }

    func recentSearches() -> [LocalAgentChat]? {
        guard let peers = wait(context.engine.peers.recentlySearchedPeers() |> take(1), timeout: 10) else {
            return nil
        }
        return peers.compactMap { item in
            item.peer.peer.flatMap { self.agentCanSee($0.id) ? chat(from: $0, unread: nil) : nil }
        }
    }

    func clearRecentSearches() -> Bool {
        return wait(context.engine.peers.clearRecentlySearchedPeers() |> then(.single(())) |> take(1), timeout: 10) != nil
    }

    func premiumLimits() -> (isPremium: Bool, free: [String: Int], premium: [String: Int])? {
        let engine = context.engine
        guard let values = wait(engine.data.get(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false), TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)), timeout: 10) else {
            return nil
        }
        func table(_ limits: EngineConfiguration.UserLimits) -> [String: Int] {
            return [
                "pinned_chats": Int(limits.maxPinnedChatCount),
                "channels_and_groups": Int(limits.maxChannelsCount),
                "public_links": Int(limits.maxPublicLinksCount),
                "saved_gifs": Int(limits.maxSavedGifCount),
                "favorite_stickers": Int(limits.maxFavedStickerCount),
                "folders": Int(limits.maxFoldersCount),
                "chats_per_folder": Int(limits.maxFolderChatsCount),
                "caption_length": Int(limits.maxCaptionLength),
                "bio_length": Int(limits.maxAboutLength),
                "upload_mb": Int(Int64(limits.maxUploadFileParts) * 512 / 1024),
                "reactions_per_message": Int(limits.maxReactionsPerMessage),
                "shared_folder_links": Int(limits.maxSharedFolderInviteLinks),
                "stories_per_week": Int(limits.maxStoriesWeeklyCount),
            ]
        }
        return (context.isPremium, table(values.0), table(values.1))
    }

    func removedMembers(of chat: LocalAgentChat, limit: Int) -> [LocalAgentRemovedMember]? {
        guard let peerId = peerId(chat), peerId.namespace == Namespaces.Peer.CloudChannel else {
            return nil
        }
        guard let found = wait(context.engine.peers.channelMembers(peerId: peerId, category: .banned(.all), offset: 0, limit: Int32(limit)), timeout: 20), let participants = found else {
            return nil
        }
        return participants.compactMap { item -> LocalAgentRemovedMember? in
            guard case let .member(_, invitedAt, _, banInfo, _, _) = item.participant, let banInfo else {
                return nil
            }
            let until = banInfo.rights.untilDate
            return LocalAgentRemovedMember(chat: self.chat(from: item.peer._asPeer(), unread: nil), until: until == 0 || until >= Int32.max - 1 ? nil : until, date: banInfo.timestamp > 0 ? banInfo.timestamp : invitedAt)
        }
    }
}
