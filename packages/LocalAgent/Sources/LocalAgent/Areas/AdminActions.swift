import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentAdminEnvironment: AnyObject {
    func adminLog(_ chat: LocalAgentChat, query: String?, limit: Int) -> [[String: Any]]?
    func setChatOptions(_ chat: LocalAgentChat, historyForNewMembers: Bool?, signatures: Bool?) -> String?
}

public extension LocalAgentAdminEnvironment {
    func adminLog(_ chat: LocalAgentChat, query: String?, limit: Int) -> [[String: Any]]? {
        return nil
    }

    func setChatOptions(_ chat: LocalAgentChat, historyForNewMembers: Bool?, signatures: Bool?) -> String? {
        return "chat options are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performAdmin(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "admin_log":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let limit = LocalAgentActionDispatcher.int(params["limit"], default: 30, range: 1...100)
                let query = LocalAgentActionDispatcher.string(params["query"]).flatMap { $0.isEmpty ? nil : $0 }
                guard let events = self.environment.adminLog(chat, query: query, limit: limit) else {
                    return .failure(.failed(L10n.adminActionsRecentActionsLoadFailed(chat.title)))
                }
                return .success(["chat": chat.json, "events": events])
            }
        case "chat_options":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                let history = params["history_for_new_members"] as? Bool
                let signatures = params["signatures"] as? Bool
                guard history != nil || signatures != nil else {
                    return .failure(.invalid("pass history_for_new_members and/or signatures"))
                }
                if signatures != nil, chat.kind != .channel {
                    return .failure(.invalid("signatures are for channels"))
                }
                var lines: [String] = []
                if let history {
                    lines.append(history ? L10n.adminActionsHistoryVisible : L10n.adminActionsHistoryHidden)
                }
                if let signatures {
                    lines.append(signatures ? L10n.adminActionsPostsSigned : L10n.adminActionsPostsUnsigned)
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.adminActionsChangeSettings, text: L10n.adminActionsSettingsChanges(chat.title) + lines.joined(separator: "\n"), actionTitle: L10n.adminActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setChatOptions(chat, historyForNewMembers: history, signatures: signatures) {
                        return .failure(.failed(error))
                    }
                    var result: [String: Any] = ["chat": chat.json]
                    result["history_for_new_members"] = history
                    result["signatures"] = signatures
                    return .success(result)
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func adminChannel(_ chat: LocalAgentChat) -> TelegramChannel? {
        guard let peerId = peerId(chat), let channel = wait(context.account.postbox.transaction({ $0.getPeer(peerId) as? TelegramChannel })).flatMap({ $0 }) else {
            return nil
        }
        return channel.flags.contains(.isCreator) || channel.adminRights != nil ? channel : nil
    }

    func adminLog(_ chat: LocalAgentChat, query: String?, limit: Int) -> [[String: Any]]? {
        guard let channel = adminChannel(chat) else {
            return nil
        }
        let engine = context.engine
        guard let log = makeOnMain({ engine.peers.channelAdminEventLog(peerId: channel.id) }) else {
            return nil
        }
        onMain {
            if let query {
                log.setFilter(ChannelAdminEventLogFilter(query: query))
            }
            log.loadMoreEntries()
        }
        let loaded = wait(log.get() |> filter { entries, hasEarlier, _, hasEntries in hasEntries || !entries.isEmpty || !hasEarlier } |> take(1), timeout: 20)
        withExtendedLifetime(log) {}
        guard let (entries, _, _, _) = loaded else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        return entries.sorted { $0.event.date > $1.event.date }.prefix(limit).map { entry in
            let by = entry.peers[entry.event.peerId]?.debugDisplayTitle ?? "someone"
            return ["date": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(entry.event.date))), "by": by, "action": TelegramAgentEnvironment.adminLogText(entry.event.action)]
        }
    }

    static func adminLogText(_ action: AdminLogEventAction) -> String {
        let quote: (Message) -> String = { message in
            let text = message.text.isEmpty ? TelegramAgentEnvironment.describe(message) : message.text
            return "“" + String(text.prefix(120)) + "”"
        }
        switch action {
        case let .changeTitle(prev, new):
            return "renamed the chat from “\(prev)” to “\(new)”"
        case .changeAbout:
            return "changed the description"
        case let .changeUsername(_, new):
            return new.isEmpty ? "removed the public link" : "set the public link to @\(new)"
        case .changePhoto:
            return "changed the photo"
        case let .toggleInvites(value):
            return value ? "let members add people" : "stopped members from adding people"
        case let .toggleSignatures(value):
            return value ? "turned on post signatures" : "turned off post signatures"
        case let .updatePinned(message):
            return message.map { "pinned \(quote($0))" } ?? "unpinned a message"
        case let .editMessage(_, new):
            return "edited a message: \(quote(new))"
        case let .deleteMessage(message):
            return "deleted a message: \(quote(message))"
        case .participantJoin:
            return "joined"
        case .participantLeave:
            return "left"
        case let .participantInvite(participant):
            return "added \(participant.peer._asPeer().debugDisplayTitle)"
        case let .participantToggleBan(_, new):
            return "changed the restrictions of \(new.peer._asPeer().debugDisplayTitle)"
        case let .participantToggleAdmin(_, new):
            return "changed the admin rights of \(new.peer._asPeer().debugDisplayTitle)"
        case let .togglePreHistoryHidden(hidden):
            return hidden ? "hid earlier messages from new members" : "showed earlier messages to new members"
        case .updateDefaultBannedRights:
            return "changed what members may do"
        case let .updateSlowmode(_, updated):
            return (updated ?? 0) > 0 ? "set slow mode to \(updated ?? 0) s" : "turned off slow mode"
        case .startGroupCall:
            return "started a voice chat"
        case .endGroupCall:
            return "ended the voice chat"
        case .participantJoinedViaInvite:
            return "joined with an invite link"
        case .participantJoinByRequest:
            return "joined after their request was approved"
        case let .changeHistoryTTL(_, updated):
            return (updated ?? 0) > 0 ? "set messages to auto-delete after \(updated ?? 0) s" : "turned off auto-delete"
        case let .toggleCopyProtection(value):
            return value ? "turned on content protection" : "turned off content protection"
        case let .sendMessage(message):
            return "posted \(quote(message))"
        case let .pollStopped(message):
            return "stopped the poll \(quote(message))"
        case let .createTopic(info):
            return "created the topic “\(info.title)”"
        case let .deleteTopic(info):
            return "deleted the topic “\(info.title)”"
        case .editTopic:
            return "edited a topic"
        case let .toggleForum(isForum):
            return isForum ? "turned on topics" : "turned off topics"
        case .changeAvailableReactions:
            return "changed the allowed reactions"
        case .revokeExportedInvitation, .deleteExportedInvitation, .editExportedInvitation:
            return "changed an invite link"
        default:
            return "made another change"
        }
    }

    static func signsWithProfiles(_ channel: TelegramChannel) -> Bool {
        if case let .broadcast(info) = channel.info {
            return info.flags.contains(.messagesShouldHaveProfiles)
        }
        return false
    }

    func setChatOptions(_ chat: LocalAgentChat, historyForNewMembers: Bool?, signatures: Bool?) -> String? {
        guard let channel = adminChannel(chat) else {
            return L10n.adminActionsAdminRightsRequired
        }
        if let historyForNewMembers {
            let done = context.engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: channel.id, historyAvailableForNewMembers: historyForNewMembers) |> map { true } |> `catch` { _ in Signal<Bool, NoError>.single(false) }
            if wait(done, timeout: 20) != true {
                return L10n.adminActionsHistoryVisibilityChangeFailed
            }
        }
        if let signatures {
            let done = context.engine.peers.toggleShouldChannelMessagesSignatures(peerId: channel.id, signaturesEnabled: signatures, profilesEnabled: signatures && TelegramAgentEnvironment.signsWithProfiles(channel)) |> map { true } |> then(.single(true))
            if wait(done, timeout: 20) == nil {
                return L10n.adminActionsPostSignaturesChangeFailed
            }
        }
        return nil
    }
}
