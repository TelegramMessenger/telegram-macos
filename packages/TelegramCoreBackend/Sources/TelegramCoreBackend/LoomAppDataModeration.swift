import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    private typealias Input = LoomAppDataAccountHooks.Moderation

    private func communityTarget(_ input: Input) -> (PeerId, PeerId)? {
        guard case .group = input.channel.info, let community = input.channel.linkedCommunityId,
              input.targets.count == 1, let member = input.targets.first else { return nil }
        return (community, member)
    }

    func observeModeration(_ read: LoomAppDataRead, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let input = hooks.moderation(call) else { return {} }
        let origin = input.origin(nil, [])
        let held = origin.begin()
        defer { withExtendedLifetime(held) {} }
        let title = LoomTelegramReadHooks.current.peerDisplayTitle
        if read == .messageModeration {
            let channel = input.channel
            emit([
                "ready": true, "messageCount": .int(input.messages.count),
                "groupTitle": .string(channel.title), "peerIds": .list(input.targets.map(Value.peerKey)),
                "canBan": .bool(channel.hasPermission(.banMembers)), "canDeleteReactions": .bool(channel.hasPermission(.deleteAllMessages)),
                "forum": .bool(channel.flags.contains(.isForum)), "defaultBanMask": channel.defaultBannedRights.map { .int(Int($0.flags.rawValue)) } ?? .null
            ])
            return {}
        }
        guard let (group, member) = communityTarget(input) else { return {} }
        let changes = combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: group)),
                                    engine.peers.communityParticipantJoinedChats(communityId: group, participantId: member))
        |> mapToSignal { [engine] peer, chats -> AppValueSignal in
            let ids = chats.creatorChatIds
            let scope = input.origin(nil, [peer?.id].compactMap { $0 } + ids + chats.joinedChatIds + Array(chats.peers.keys) + chats.peers.values.map { $0.id })
            let active = scope.begin()
            defer { withExtendedLifetime(active) {} }
            let canBan: Bool
            if case let .community(community) = peer { canBan = community.hasPermission(.banUsers) } else { canBan = false }
            let counts: Signal<[PeerId: Int?], NoError> = ids.isEmpty ? .single([:]) :
                engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0) }))
            return scope.observe(counts |> map { counts in
                var entries: LoomRecord = [:]
                for key in ids {
                    guard let chat = chats.peers[key] else { continue }
                    entries[Value.peerKey(key).text] = ["title": .string(title(chat._asPeer())), "members": (counts[key] ?? nil).map(Value.int) ?? .null]
                }
                return ["canBan": .bool(canBan), "joinedIds": .list(chats.joinedChatIds.map(Value.peerKey)),
                        "creatorIds": .list(ids.map(Value.peerKey)), "chats": .record(entries)]
            })
        }
        let disposable = origin.observe(changes |> deliverOnMainQueue).start(next: emit)
        return { disposable.dispose() }
    }

    func moderate(_ input: LoomAppDataAccountHooks.Moderation, _ selection: LoomRecord) -> Value {
        guard input.allowed else { return "blocked" }
        func ids(_ key: String) -> Set<PeerId> {
            Set((selection[key]?.asList ?? []).compactMap(LoomAppDataRecords.peerId))
        }
        let channel = input.channel
        let group = channel.isMonoForum ? channel.linkedMonoforumId ?? channel.id : channel.id
        let community = selection["community"]?.isTruthy == true ? communityTarget(input) : nil
        let origin = input.origin(group, Array(input.targets.union(ids("creatorIds"))) + [community?.0].compactMap { $0 })
        let held = origin.begin()
        defer { withExtendedLifetime(held) {} }
        var work: [Signal<Void, NoError>] = []
        if channel.hasPermission(.banMembers), let manager = hooks.context?.peerChannelMemberCategoriesContextsManager {
            let flags: TelegramChatBannedRightsFlags = selection["banFully"]?.isTruthy == true ? [.banReadMessages] :
                TelegramChatBannedRightsFlags(rawValue: Int32(truncatingIfNeeded: selection["bans"]?.asInt ?? 0))
            work += input.targets.intersection(ids("ban")).map { manager.updateMemberBannedRights(peerId: group, memberId: $0, bannedRights: .init(flags: flags, untilDate: Int32.max)) }
        }
        if selection["delete"]?.isTruthy == true, !input.messages.isEmpty {
            work.append(engine.messages.deleteMessagesInteractively(messageIds: input.messages, type: .forEveryone))
            input.didDelete(input.messages.count)
        }
        if selection["spam"]?.isTruthy == true, !input.messages.isEmpty {
            work.append(engine.peers.reportPeerMessages(messageIds: input.messages, reason: .spam, message: ""))
        }
        for author in input.targets.intersection(ids("history")) {
            work.append(engine.messages.clearAuthorHistory(peerId: channel.id, memberId: author))
        }
        if channel.hasPermission(.deleteAllMessages) {
            for author in input.targets.intersection(ids("reactions")) {
                work.append(engine.messages.deleteAllReactionsWithAuthor(peerId: group, authorId: author) |> map { _ in () })
            }
        }
        if let (id, member) = community {
            work.append(engine.peers.toggleCommunityParticipantBanned(communityId: id, participantId: member, banned: true) |> `catch` { _ in .complete() })
        }
        work.forEach(origin.run)
        return work.isEmpty ? "cancelled" : "applied"
    }
}
