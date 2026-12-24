import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientDeletion {
    let messages: [Message]
    let isAllowed: Bool
    let isShared: Bool
    let isForced: Bool

    init(_ messages: [Message], account: PeerId, limits: EngineConfiguration.Limits, now: Int32 = Int32(Date().timeIntervalSince1970)) {
        self.messages = messages
        isAllowed = Self.allows(messages, account: account)
        isShared = messages.allSatisfy { Self.reachesEveryone($0, account: account, limits: limits, now: now) }
        isForced = messages.allSatisfy { Self.isAlwaysShared($0) }
    }

    static func allows(_ messages: [Message], account: PeerId) -> Bool {
        !messages.isEmpty && messages.allSatisfy { message in
            guard message.adAttribute == nil else { return false }
            guard message.id.peerId.namespace == Namespaces.Peer.CloudChannel else { return true }
            guard let channel = message.peers[message.id.peerId] as? TelegramChannel else { return !message.effectivelyIncoming(account) }
            if channel.flags.contains(.isCreator) || channel.hasPermission(.deleteAllMessages) { return true }
            guard case .broadcast = channel.info else { return !message.effectivelyIncoming(account) }
            return channel.hasPermission(.sendText) && !message.flags.contains(.Incoming) && !message.media.contains { $0 is TelegramMediaAction }
        }
    }

    private static func isAlwaysShared(_ message: Message) -> Bool {
        let peer = message.peers[message.id.peerId]
        return peer is TelegramChannel || peer is TelegramSecretChat
    }

    private static func reachesEveryone(_ message: Message, account: PeerId, limits: EngineConfiguration.Limits, now: Int32) -> Bool {
        let chat = message.peers[message.id.peerId]
        guard !isAlwaysShared(message), chat != nil, message.id.peerId != account, !message.id.peerId.isReplies else { return false }
        if let user = chat as? TelegramUser {
            if user.botInfo != nil { return false }
            if limits.canRemoveIncomingMessagesInPrivateChats { return !message.media.contains { $0 is TelegramMediaDice } || Int(message.timestamp) + 86400 <= Int(now) }
        } else if let group = chat as? TelegramGroup, group.role != .member {
            return true
        }
        let author = chat is TelegramGroup ? message.effectiveAuthor : message.author
        return Int(limits.maxMessageEditingInterval) + Int(message.timestamp) > Int(now) && author?.id == account && !message.media.contains { $0 is TelegramMediaAction }
    }

    func facts(_ labels: ClientLabels) -> Value {
        let peer = messages.first.flatMap { $0.peers[$0.id.peerId] }, user = peer as? TelegramUser
        let title = [user?.firstName, user?.lastName, user?.phone].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? labels.person(peer)
        let giveaway = messages.count == 1 ? messages[0].media.first as? TelegramMediaGiveaway : nil
        return ["count": .int(messages.count), "peerTitle": .string(title), "peerIsUser": .bool(user != nil), "scheduled": .bool(messages.contains { Namespaces.Message.allScheduled.contains($0.id.namespace) }), "canDeleteForEveryone": .bool(isShared), "mustDeleteForEveryone": .bool(isForced),
                "giveawayUntil": giveaway.map { .int(Int($0.untilDate)) } ?? .null, "suggestedPostCurrency": .null]
    }
}

extension ClientMain {
    private func deletion(_ ids: [MessageId], _ next: @escaping (ClientDeletion) -> Void) {
        let account = account.peerId, limits = engine.data.get(TelegramEngine.EngineData.Item.Configuration.Limits())
        let found = self.account.postbox.transaction { transaction in ids.compactMap { transaction.getMessage($0) } }
        deleting.set((combineLatest(found, limits) |> deliverOnMainQueue).start(next: { next(ClientDeletion($0, account: account, limits: $1)) }))
    }

    func delete(_ ids: [MessageId]) {
        let selection = selection
        deletion(ids) { [weak self, weak selection] asked in
            guard let self else { return }
            guard asked.isAllowed, let question = self.menus.ask("chat.delete.confirm", "format", [asked.facts(self.labels)]).fields else { return asked.messages.isEmpty ? () : self.failed() }
            func text(_ name: String) -> String { question[name]?.asString ?? "" }
            let dialog = ClientDialog(title: text("title"), text: text("text"), ok: text("ok"), cancel: text("cancel"), option: text("option"), checked: question["checked"]?.isTruthy == true)
            self.app.ask(dialog) { [weak self, weak selection] answer in
                guard let self, answer != "cancel" else { return }
                self.deletion(ids) { [weak self, weak selection] left in
                    guard let self else { return }
                    if !left.messages.isEmpty {
                        guard left.isAllowed, answer != "option" || left.isShared else { return self.failed() }
                        self.delete(left.messages, answer == "option" || left.isForced ? .forEveryone : .forLocalPeer)
                    }
                    self.draft { if $0.edit.map({ ids.contains($0.id) }) == true { $0.edit = nil } }
                    if let selection, self.selection === selection { self.endSelection() }
                }
            }
        }
    }
}
