import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentGroupsEnvironment: AnyObject {
    func createGroup(title: String, users: [LocalAgentChat], about: String?, forum: Bool) -> Result<LocalAgentChat, LocalAgentActionError>
    func createChannel(title: String, about: String?, username: String?) -> Result<LocalAgentChat, LocalAgentActionError>
    func addMembers(_ users: [LocalAgentChat], to chat: LocalAgentChat) -> String?
    func removeMember(_ user: LocalAgentChat, from chat: LocalAgentChat) -> String?
    func editChat(_ chat: LocalAgentChat, title: String?, about: String?) -> String?
    func inviteLink(for chat: LocalAgentChat, title: String?, expireHours: Int?, usageLimit: Int?, approval: Bool) -> Result<String, LocalAgentActionError>
    func setAdmin(_ user: LocalAgentChat, in chat: LocalAgentChat, rights: [String], rank: String?) -> String?
    func restrict(_ user: LocalAgentChat, in chat: LocalAgentChat, deny: [String], untilDate: Int32?) -> String?
    func setChatPermissions(_ chat: LocalAgentChat, deny: [String]?, slowModeSeconds: Int?) -> String?
    func deleteChat(_ chat: LocalAgentChat, forEveryone: Bool) -> String?
    func createTopic(in chat: LocalAgentChat, title: String) -> Result<Int64, LocalAgentActionError>
    func editTopic(_ topic: Int64, in chat: LocalAgentChat, title: String?, closed: Bool?) -> String?
}

public extension LocalAgentGroupsEnvironment {
    func createGroup(title: String, users: [LocalAgentChat], about: String?, forum: Bool) -> Result<LocalAgentChat, LocalAgentActionError> {
        return .failure(.failed("creating groups is not supported here"))
    }

    func createChannel(title: String, about: String?, username: String?) -> Result<LocalAgentChat, LocalAgentActionError> {
        return .failure(.failed("creating channels is not supported here"))
    }

    func addMembers(_ users: [LocalAgentChat], to chat: LocalAgentChat) -> String? {
        return "adding members is not supported here"
    }

    func removeMember(_ user: LocalAgentChat, from chat: LocalAgentChat) -> String? {
        return "removing members is not supported here"
    }

    func editChat(_ chat: LocalAgentChat, title: String?, about: String?) -> String? {
        return "editing chats is not supported here"
    }

    func inviteLink(for chat: LocalAgentChat, title: String?, expireHours: Int?, usageLimit: Int?, approval: Bool) -> Result<String, LocalAgentActionError> {
        return .failure(.failed("invite links are not supported here"))
    }

    func setAdmin(_ user: LocalAgentChat, in chat: LocalAgentChat, rights: [String], rank: String?) -> String? {
        return "changing admins is not supported here"
    }

    func restrict(_ user: LocalAgentChat, in chat: LocalAgentChat, deny: [String], untilDate: Int32?) -> String? {
        return "restricting members is not supported here"
    }

    func setChatPermissions(_ chat: LocalAgentChat, deny: [String]?, slowModeSeconds: Int?) -> String? {
        return "changing chat permissions is not supported here"
    }

    func deleteChat(_ chat: LocalAgentChat, forEveryone: Bool) -> String? {
        return "deleting chats is not supported here"
    }

    func createTopic(in chat: LocalAgentChat, title: String) -> Result<Int64, LocalAgentActionError> {
        return .failure(.failed("topics are not supported here"))
    }

    func editTopic(_ topic: Int64, in chat: LocalAgentChat, title: String?, closed: Bool?) -> String? {
        return "topics are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performGroups(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "create_group":
            guard let title = LocalAgentActionDispatcher.string(params["title"]), title.count <= 128 else {
                return .failure(.invalid("title is required, at most 128 characters"))
            }
            return people(params, key: "users", permissions: permissions).flatMap { users in
                let forum = params["forum"] as? Bool ?? false
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsCreateAGroupTitle, text: L.groups.actionsCreateGroupConfirmation(forum ? L.groups.actionsForum : L.groups.actionsGroup, title, users.isEmpty ? "" : L.groups.actionsWith + users.map { $0.title }.joined(separator: ", ")), actionTitle: L.groups.actionsCreate)).flatMap {
                    self.environment.createGroup(title: title, users: users, about: LocalAgentActionDispatcher.string(params["about"]), forum: forum).map { ["created": $0.json] }
                }
            }
        case "create_channel":
            guard let title = LocalAgentActionDispatcher.string(params["title"]), title.count <= 128 else {
                return .failure(.invalid("title is required, at most 128 characters"))
            }
            let username = LocalAgentActionDispatcher.string(params["username"]).map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
            if let username, !(5 ... 32).contains(username.count) || !username.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
                return .failure(.invalid("username must be 5 to 32 letters, digits or _"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsCreateAChannelTitle, text: L.groups.actionsCreateChannelConfirmation(username == nil ? L.groups.actionsPrivate : L.groups.actionsPublic, title, username.map { " (@\($0))" } ?? ""), actionTitle: L.groups.actionsCreate)).flatMap {
                self.environment.createChannel(title: title, about: LocalAgentActionDispatcher.string(params["about"]), username: username).map { ["created": $0.json] }
            }
        case "add_members":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.people(params, key: "users", permissions: permissions).flatMap { users in
                    guard !users.isEmpty else {
                        return .failure(.invalid("users must list at least one person"))
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsAddMembersTitle, text: L.groups.actionsAddMembersConfirmation(users.map { $0.title }.joined(separator: ", "), chat.title), actionTitle: L.groups.actionsAdd)).flatMap {
                        self.environment.addMembers(users, to: chat).map { .failure(.failed($0)) } ?? .success(["added": users.map { $0.json }, "chat": chat.json])
                    }
                }
            }
        case "remove_member":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.chat(params, key: "user", permissions: permissions).flatMap { user in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsRemoveMemberTitle, text: L.groups.actionsRemoveMemberConfirmation(user.title, chat.title), actionTitle: L.groups.actionsRemove)).flatMap {
                        self.environment.removeMember(user, from: chat).map { .failure(.failed($0)) } ?? .success(["removed": user.json, "chat": chat.json])
                    }
                }
            }
        case "edit_chat":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let title = LocalAgentActionDispatcher.string(params["title"])
                let about = params["about"] as? String
                guard title != nil || about != nil else {
                    return .failure(.invalid("pass title or about"))
                }
                if let title, title.count > 128 {
                    return .failure(.invalid("title is at most 128 characters"))
                }
                if let about, about.count > 255 {
                    return .failure(.invalid("about is at most 255 characters"))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsEditChatTitle, text: L.groups.actionsChangeConfirmation(chat.title, title.map { L.groups.actionsEditedTitle($0) } ?? "", about.map { L.groups.actionsEditedDescription($0) } ?? ""), actionTitle: L.groups.actionsSave)).flatMap {
                    self.environment.editChat(chat, title: title, about: about).map { .failure(.failed($0)) } ?? .success(["edited": chat.json])
                }
            }
        case "invite_link":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let expire = LocalAgentActionDispatcher.optionalInt(params["expire_hours"]).map { max(1, min($0, 24 * 365)) }
                let usage = LocalAgentActionDispatcher.optionalInt(params["usage_limit"]).map { max(1, min($0, 99999)) }
                return self.confirmIfNeeded(rule, self.request(L.groups.actionsCreateInviteLink(chat.title))).flatMap {
                    self.environment.inviteLink(for: chat, title: LocalAgentActionDispatcher.string(params["title"]), expireHours: expire, usageLimit: usage, approval: params["approval"] as? Bool ?? false).map { ["link": $0, "chat": chat.json] }
                }
            }
        case "set_admin":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.person(params, permissions: permissions).flatMap { user -> Result<Any, LocalAgentActionError> in
                    let remove = params["remove"] as? Bool ?? false
                    let rank = LocalAgentActionDispatcher.string(params["rank"])
                    if let rank, rank.count > 16 {
                        return .failure(.invalid("rank is at most 16 characters"))
                    }
                    return self.rights(params["rights"], allowed: LocalAgentActionDispatcher.adminRights, key: "right").flatMap { rights in
                        let granted = remove ? [] : (rights.isEmpty ? ["change_info", "delete_messages", "ban_users", "invite_users", "pin_messages", "manage_calls"] : rights)
                        let text = remove ? L.groups.actionsRemoveAdminConfirmation(user.title, chat.title) : L.groups.actionsMakeAdminConfirmation(user.title, chat.title, granted.joined(separator: ", "), rank.map { L.groups.actionsAdminRank($0) } ?? "")
                        return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: remove ? L.groups.actionsRemoveAdminTitle : L.groups.actionsMakeAdminTitle, text: text, actionTitle: remove ? L.groups.actionsRemove : L.groups.actionsMakeAdmin)).flatMap {
                            self.environment.setAdmin(user, in: chat, rights: granted, rank: rank).map { .failure(.failed($0)) } ?? .success(["user": user.json, "chat": chat.json, "rights": granted, "admin": !remove])
                        }
                    }
                }
            }
        case "restrict_member":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.chat(params, key: "user", permissions: permissions).flatMap { user -> Result<Any, LocalAgentActionError> in
                    let lift = params["unrestrict"] as? Bool ?? false
                    let ban = params["ban"] as? Bool ?? false
                    let hours = LocalAgentActionDispatcher.optionalInt(params["hours"]).map { max(0, min($0, 24 * 366)) }
                    return self.rights(params["deny"], allowed: LocalAgentActionDispatcher.memberRights, key: "right").flatMap { deny in
                        let denied = lift ? [] : (ban ? ["read"] : deny)
                        guard lift || !denied.isEmpty else {
                            return .failure(.invalid("pass deny, ban: true, or unrestrict: true"))
                        }
                        let until = hours.flatMap { $0 == 0 ? nil : Int32(Date().timeIntervalSince1970) + Int32($0 * 3600) }
                        let span = until == nil ? "" : " for \(hours ?? 0) h"
                        let text = lift ? L.groups.actionsLiftRestrictionsConfirmation(user.title, chat.title) : denied.contains("read") ? L.groups.actionsBanMemberConfirmation(user.title, chat.title, span) : L.groups.actionsRestrictMemberConfirmation(user.title, chat.title, span, denied.joined(separator: ", "))
                        return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: lift ? L.groups.actionsLiftRestrictionsTitle : (denied.contains("read") ? L.groups.actionsBanMemberTitle : L.groups.actionsRestrictMemberTitle), text: text, actionTitle: lift ? L.groups.actionsLift : (denied.contains("read") ? L.groups.actionsBan : L.groups.actionsRestrict))).flatMap {
                            self.environment.restrict(user, in: chat, deny: denied, untilDate: until).map { .failure(.failed($0)) } ?? .success(["user": user.json, "chat": chat.json, "denied": denied, "until": until.map { Int($0) } ?? 0])
                        }
                    }
                }
            }
        case "chat_permissions":
            return administeredChat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                let slow = LocalAgentActionDispatcher.optionalInt(params["slow_mode_seconds"])
                if let slow, ![0, 10, 30, 60, 300, 900, 3600].contains(slow) {
                    return .failure(.invalid("slow_mode_seconds is one of 0, 10, 30, 60, 300, 900, 3600"))
                }
                return self.rights(params["deny"], allowed: LocalAgentActionDispatcher.memberRights.filter { $0 != "read" }, key: "right").flatMap { deny in
                    let changeRights = params["deny"] != nil
                    guard changeRights || slow != nil else {
                        return .failure(.invalid("pass deny (a list, empty allows everything) or slow_mode_seconds"))
                    }
                    let parts = [changeRights ? (deny.isEmpty ? L.groups.actionsAllowAllPermissions : L.groups.actionsDenyPermissions(deny.joined(separator: ", "))) : nil, slow.map { $0 == 0 ? L.groups.actionsTurnSlowModeOff : L.groups.actionsSetSlowMode(Int($0)) }].compactMap { $0 }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsChangePermissionsTitle, text: L.groups.actionsChangePermissionsConfirmation(parts.joined(separator: L.groups.actionsAnd), chat.title), actionTitle: L.groups.actionsChange)).flatMap {
                        self.environment.setChatPermissions(chat, deny: changeRights ? deny : nil, slowModeSeconds: slow).map { .failure(.failed($0)) } ?? .success(["chat": chat.json, "denied": changeRights ? deny : [], "slow_mode_seconds": slow ?? -1])
                    }
                }
            }
        case "delete_chat":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind != .saved else {
                    return .failure(.invalid("Saved Messages can't be deleted"))
                }
                let forEveryone = params["for_everyone"] as? Bool ?? false
                let confirmation = LocalAgentConfirmation(title: L.groups.actionsDeleteChatTitle, text: L.groups.actionsDeleteChatConfirmation(chat.title, forEveryone ? L.groups.actionsForEveryone : L.groups.actionsFromYourChatList), actionTitle: L.groups.actionsDelete)
                return self.confirmIfNeeded(rule, confirmation).flatMap {
                    self.environment.deleteChat(chat, forEveryone: forEveryone).map { .failure(.failed($0)) } ?? .success(["deleted": chat.json, "for_everyone": forEveryone])
                }
            }
        case "create_topic":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                guard let title = LocalAgentActionDispatcher.string(params["title"]), title.count <= 128 else {
                    return .failure(.invalid("title is required, at most 128 characters"))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.groups.actionsCreateATopicTitle, text: L.groups.actionsCreateTopicConfirmation(title, chat.title), actionTitle: L.groups.actionsCreate)).flatMap {
                    self.environment.createTopic(in: chat, title: title).map { ["topic": Int($0), "title": title, "chat": chat.json] }
                }
            }
        case "edit_topic":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                guard let topic = self.topic(params) else {
                    return .failure(.invalid("topic is required, from list_topics"))
                }
                let title = LocalAgentActionDispatcher.string(params["title"])
                let closed = params["closed"] as? Bool
                guard title != nil || closed != nil else {
                    return .failure(.invalid("pass title or closed"))
                }
                if let title, title.count > 128 {
                    return .failure(.invalid("title is at most 128 characters"))
                }
                return self.confirmIfNeeded(rule, self.request(L.groups.actionsEditTopic(chat.title))).flatMap {
                    self.environment.editTopic(topic, in: chat, title: title, closed: closed).map { .failure(.failed($0)) } ?? .success(["topic": Int(topic), "edited": true])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func createGroup(title: String, users: [LocalAgentChat], about: String?, forum: Bool) -> Result<LocalAgentChat, LocalAgentActionError> {
        let userIds = users.compactMap { peerId($0) }
        let created: PeerId?
        if forum || users.isEmpty || about != nil {
            let signal = context.engine.peers.createSupergroup(title: title, description: about, isForum: forum) |> map(Optional.init) |> `catch` { _ in Signal<PeerId?, NoError>.single(nil) }
            created = wait(signal, timeout: 30).flatMap { $0 }
            if let created, !userIds.isEmpty {
                _ = finish(context.engine.peers.addChannelMembers(peerId: created, memberIds: userIds), timeout: 30)
            }
        } else {
            let signal = context.engine.peers.createGroup(title: title, peerIds: userIds, ttlPeriod: nil) |> map { $0?.peerId } |> `catch` { _ in Signal<PeerId?, NoError>.single(nil) }
            created = wait(signal, timeout: 30).flatMap { $0 }
        }
        guard let created, let chat = peer(created) else {
            return .failure(.failed(L.groups.actionsCreateGroupFailed))
        }
        return .success(chat)
    }

    func createChannel(title: String, about: String?, username: String?) -> Result<LocalAgentChat, LocalAgentActionError> {
        var failure: CreateChannelError?
        let signal = context.engine.peers.createChannel(title: title, description: about) |> map(Optional.init) |> `catch` { error -> Signal<PeerId?, NoError> in
            failure = error
            return .single(nil)
        }
        guard let created = wait(signal, timeout: 30).flatMap({ $0 }), let chat = peer(created) else {
            if case .tooMuchJoined? = failure {
                return .failure(.failed(L.groups.actionsTooManyChats))
            }
            return .failure(.failed(L.groups.actionsCreateChannelFailed))
        }
        if let username {
            let update = context.engine.peers.updateAddressName(domain: .peer(created), name: username)
            if case .some(.some) = finish(update, timeout: 20) {
                return .failure(.failed(L.groups.actionsChannelUsernameUnavailable(title, username)))
            }
        }
        return .success(peer(created) ?? chat)
    }

    func addMembers(_ users: [LocalAgentChat], to chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        let ids = users.compactMap { self.peerId($0) }
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            for id in ids {
                switch finish(context.engine.peers.addChannelMember(peerId: peerId, memberId: id), timeout: 30) {
                case .some(.none):
                    continue
                case let .some(.some(error)):
                    return TelegramAgentEnvironment.describe(error)
                case .none:
                    return "adding timed out"
                }
            }
            return nil
        }
        for id in ids {
            if case .some(.some) = finish(context.engine.peers.addGroupMember(peerId: peerId, memberId: id), timeout: 20) {
                return L.groups.actionsAddMemberFailed
            }
        }
        return nil
    }

    func removeMember(_ user: LocalAgentChat, from chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat), let memberId = self.peerId(user) else {
            return "unknown chat"
        }
        return finish(context.engine.peers.removePeerMember(peerId: peerId, memberId: memberId), timeout: 20) == nil ? "removing timed out" : nil
    }

    func editChat(_ chat: LocalAgentChat, title: String?, about: String?) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        if let title, case .some(.some) = finish(context.engine.peers.updatePeerTitle(peerId: peerId, title: title), timeout: 20) {
            return L.groups.actionsEditTitleFailed
        }
        if let about, case .some(.some) = finish(context.engine.peers.updatePeerDescription(peerId: peerId, description: about.isEmpty ? nil : about), timeout: 20) {
            return L.groups.actionsEditDescriptionFailed
        }
        return nil
    }

    func inviteLink(for chat: LocalAgentChat, title: String?, expireHours: Int?, usageLimit: Int?, approval: Bool) -> Result<String, LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed("unknown chat"))
        }
        let expire = expireHours.map { Int32(Date().timeIntervalSince1970) + Int32($0 * 3600) }
        let signal = context.engine.peers.createPeerExportedInvitation(peerId: peerId, title: title, expireDate: expire, usageLimit: usageLimit.map { Int32($0) }, requestNeeded: approval ? true : nil, subscriptionPricing: nil) |> `catch` { _ in Signal<ExportedInvitation?, NoError>.single(nil) }
        guard let invitation = wait(signal, timeout: 20).flatMap({ $0 }), case let .link(link, _, _, _, _, _, _, _, _, _, _, _, _) = invitation else {
            return .failure(.failed(L.groups.actionsCreateInviteLinkFailed))
        }
        return .success(link)
    }

    func setAdmin(_ user: LocalAgentChat, in chat: LocalAgentChat, rights: [String], rank: String?) -> String? {
        guard let peerId = peerId(chat), let adminId = self.peerId(user) else {
            return "unknown chat"
        }
        if peerId.namespace == Namespaces.Peer.CloudGroup {
            let result = rights.isEmpty ? finish(context.engine.peers.removeGroupAdmin(peerId: peerId, adminId: adminId), timeout: 20).map { $0 == nil } : finish(context.engine.peers.addGroupAdmin(peerId: peerId, adminId: adminId), timeout: 20).map { $0 == nil }
            switch result {
            case .some(true):
                return nil
            case .some(false):
                return L.groups.actionsChangeGroupAdminFailed
            case .none:
                return "changing the admin timed out"
            }
        }
        let signal = context.engine.peers.updateChannelAdminRights(peerId: peerId, adminId: adminId, rights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: TelegramAgentEnvironment.adminFlags(rights)), rank: rank)
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case let .some(.some(error)):
            switch error {
            case .addMemberError:
                return L.groups.actionsInviteMemberFirst
            case .adminsTooMuch:
                return L.groups.actionsTooManyAdmins
            default:
                return L.groups.actionsAddAdminFailed
            }
        case .none:
            return "changing the admin timed out"
        }
    }

    func restrict(_ user: LocalAgentChat, in chat: LocalAgentChat, deny: [String], untilDate: Int32?) -> String? {
        guard let peerId = peerId(chat), let memberId = self.peerId(user) else {
            return "unknown chat"
        }
        guard peerId.namespace == Namespaces.Peer.CloudChannel else {
            if deny.contains("read") {
                return removeMember(user, from: chat)
            }
            return L.groups.actionsRestrictionsRequireSupergroup
        }
        let rights = deny.isEmpty ? nil : TelegramChatBannedRights(flags: TelegramAgentEnvironment.bannedFlags(deny), untilDate: untilDate ?? Int32.max)
        return wait(context.engine.peers.updateChannelMemberBannedRights(peerId: peerId, memberId: memberId, rights: rights), timeout: 20) == nil ? L.groups.actionsRestrictMemberFailed : nil
    }

    func setChatPermissions(_ chat: LocalAgentChat, deny: [String]?, slowModeSeconds: Int?) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        if let deny {
            let rights = TelegramChatBannedRights(flags: TelegramAgentEnvironment.bannedFlags(deny), untilDate: Int32.max)
            if finish(context.engine.peers.updateDefaultChannelMemberBannedRights(peerId: peerId, rights: rights), timeout: 20) == nil {
                return "changing permissions timed out"
            }
        }
        if let slowModeSeconds {
            guard peerId.namespace == Namespaces.Peer.CloudChannel else {
                return L.groups.actionsSlowModeRequiresSupergroup
            }
            switch finish(context.engine.peers.updateChannelSlowModeInteractively(peerId: peerId, timeout: slowModeSeconds == 0 ? nil : Int32(slowModeSeconds)), timeout: 20) {
            case .some(.none):
                break
            case .some(.some):
                return L.groups.actionsSetSlowModeFailed
            case .none:
                return "changing slow mode timed out"
            }
        }
        return nil
    }

    func deleteChat(_ chat: LocalAgentChat, forEveryone: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        if forEveryone {
            let isOwner = wait(context.account.postbox.transaction { transaction -> Bool in
                switch transaction.getPeer(peerId) {
                case let channel as TelegramChannel:
                    return channel.flags.contains(.isCreator)
                case let group as TelegramGroup:
                    if case .creator = group.role {
                        return true
                    }
                    return false
                default:
                    return false
                }
            }) ?? false
            guard isOwner else {
                return L.groups.actionsDeleteRequiresOwner(chat.title)
            }
        }
        if forEveryone, peerId.namespace == Namespaces.Peer.CloudChannel {
            switch finish(context.engine.peers.deleteChannel(peerId: peerId), timeout: 15) {
            case .some(.none), .none:
                break
            case .some(.some):
                return L.groups.actionsDeleteChatFailed(chat.title)
            }
        }
        return wait(context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: forEveryone), timeout: 30) == nil ? "deleting timed out" : nil
    }

    func createTopic(in chat: LocalAgentChat, title: String) -> Result<Int64, LocalAgentActionError> {
        guard let peerId = peerId(chat) else {
            return .failure(.failed("unknown chat"))
        }
        let colors: [Int32] = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F]
        let signal = context.engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: colors.randomElement()!, iconFileId: nil) |> map(Optional.init) |> `catch` { _ in Signal<Int64?, NoError>.single(nil) }
        guard let id = wait(signal, timeout: 20).flatMap({ $0 }) else {
            return .failure(.failed(L.groups.actionsCreateTopicFailed))
        }
        return .success(id)
    }

    func editTopic(_ topic: Int64, in chat: LocalAgentChat, title: String?, closed: Bool?) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        if let title {
            let icon = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ThreadData(id: peerId, threadId: topic))).flatMap { $0 }?.info.icon
            if case .some(.some) = finish(context.engine.peers.editForumChannelTopic(id: peerId, threadId: topic, title: title, iconFileId: icon), timeout: 20) {
                return L.groups.actionsRenameTopicFailed
            }
        }
        if let closed, case .some(.some) = finish(context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: topic, isClosed: closed), timeout: 20) {
            return L.groups.actionsChangeTopicStateFailed(closed ? L.groups.actionsClose : L.groups.actionsReopen)
        }
        return nil
    }
}
