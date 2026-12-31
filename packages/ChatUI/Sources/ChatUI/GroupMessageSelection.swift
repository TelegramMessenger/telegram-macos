import AppAnalytics
import ChatPermissions
import InputDataUI
import Localization
import LockdownMode
import LoomCore
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public final class GroupMessageSelection: LoomScreenLibrary, LoomPageBackend {
    private let account: any AccountContextProtocol
    let channel: TelegramChannel
    let messageIds: [EngineMessage.Id]
    let allPeers: Set<EnginePeer.Id>
    let analyticsOrigin: AnalyticsContext
    private var bannable: Set<EnginePeer.Id> = []
    private var group: EnginePeer.Id { channel.isMonoForum ? channel.linkedMonoforumId ?? channel.id : channel.id }

    static func present(_ messages: [EngineMessage], members: [EnginePeer.Id]? = nil, context account: any AccountContextProtocol, for window: PlatformWindow, analyticsContext: AnalyticsContext?, source: LoomModalSource = .automatic, onResult: @escaping () -> Void) -> Bool {
        let members = members ?? MessageDeletion(messages.map { $0._asMessage() }, context: account).members
        guard !members.isEmpty, let channel = messages.first.flatMap({ $0.peers[$0.id.peerId] as? TelegramChannel }) else { return false }
        let input = GroupMessageSelection(account: account, channel: channel, messages: messages, allPeers: Set(members), analyticsContext: analyticsContext)
        if let modal = LoomScreens.controller("chat.delete_group_messages", context: account, native: ["input": input], onResult: { _ in onResult() }) as? LoomScreenModal {
            modal.screen.analyticsContext = input.analyticsOrigin
            modal.analyticsContext = input.analyticsOrigin
            LoomScreens.present(modal, for: window, source: source)
        }
        return true
    }

    static func protectedAdmins(_ list: [ChannelParticipant]) -> Set<EnginePeer.Id> {
        Set(list.filter {
            if case .creator = $0 { return true }
            return $0.adminInfo?.canBeEditedByAccountPeer == false
        }.map(\.peerId))
    }

    static func bans(_ list: [ChannelParticipant]) -> Value {
        .record(LoomRecord(pairs: list.map { (String($0.peerId.toInt64()), LoomAppDataAccountBackend.ban($0, visible: { _ in false })) }))
    }

    init(account: any AccountContextProtocol, channel: TelegramChannel, messages: [EngineMessage], allPeers: Set<EnginePeer.Id>, analyticsContext: AnalyticsContext?) {
        self.account = account
        self.channel = channel
        self.messageIds = messages.map(\.id)
        self.allPeers = allPeers

        let inherited = messages.contains(where: { $0._asMessage().containsSecretMedia }) ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: account.engine, peerId: channel.id, inherited: inherited)
        let linked = [channel.linkedCommunityId, channel.linkedMonoforumId].compactMap { $0 }
        let restricted = messages.reduce(origin) { current, message in
            let next = current.restricting(peerId: message.id.peerId)
            return message.author.map { next.restricting(peerId: $0.id) } ?? next
        }
        self.analyticsOrigin = allPeers.union(linked).reduce(restricted) { $0.restricting(peerId: $1) }
    }

    private var communityTarget: (EnginePeer.Id, EnginePeer.Id)? {
        guard case .group = channel.info, let community = channel.linkedCommunityId,
              allPeers.count == 1, let member = allPeers.first else { return nil }
        return (community, member)
    }

    private func withOrigin<T>(_ peer: EnginePeer.Id? = nil, _ ids: [EnginePeer.Id] = [], _ body: (AnalyticsContext) -> T) -> T {
        let base = peer.map { Analytics.shared.captureContext(engine: account.engine, peerId: $0, inherited: analyticsOrigin) } ?? analyticsOrigin
        let restricted = ids.reduce(base) { $0.restricting(peerId: $1) }
        if restricted.isExcluded { analyticsOrigin.scope?.exclude() }
        return withExtendedLifetime(restricted.beginPresentation()) { body(restricted) }
    }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard request.operation == .messageModeration || request.operation == .moderationChats else { return nil }
        return withOrigin { origin in
            if request.operation == .messageModeration {
                let requests = allPeers.map { account.engine.peers.fetchChannelParticipant(peerId: group, participantId: $0) }
                let answers = Signal<[ChannelParticipant]?, NoError>.single(nil) |> then(combineLatest(requests) |> map { $0.compactMap { $0 } })
                let members = (answers |> deliverOnMainQueue).start(next: { [self] found in
                    bannable = channel.hasPermission(.banMembers) ? allPeers.subtracting(Self.protectedAdmins(found ?? [])) : []
                    emit(LoomAppDataUpdate([
                        "ready": true, "messageCount": .int(messageIds.count),
                        "groupTitle": .string(channel.title), "peerIds": .list(allPeers.map { .string(String($0.toInt64())) }),
                        "bannable": .list(bannable.map { .string(String($0.toInt64())) }), "bans": found.map(Self.bans) ?? .null,
                        "canBan": .bool(!bannable.isEmpty), "canDeleteReactions": .bool(channel.hasPermission(.deleteAllMessages)),
                        "forum": .bool(channel.flags.contains(.isForum)), "defaultBanMask": channel.defaultBannedRights.map { .int(Int($0.flags.rawValue)) } ?? .null
                    ]))
                })
                return { members.dispose() }
            }
            guard let (group, member) = communityTarget else { return {} }
            let engine = account.engine
            let title = LoomTelegramReadHooks.peerDisplayTitle
            let changes = combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: group)),
                                        engine.peers.communityParticipantJoinedChats(communityId: group, participantId: member))
            |> mapToSignal { [self] peer, chats -> Signal<Value, NoError> in
                let ids = chats.creatorChatIds
                return withOrigin(nil, [peer?.id].compactMap { $0 } + ids + chats.joinedChatIds + Array(chats.peers.keys) + chats.peers.values.map { $0.id }) { chatScope in
                    let canBan: Bool
                    if case let .community(community) = peer { canBan = community.hasPermission(.banUsers) } else { canBan = false }
                    let counts: Signal<[EnginePeer.Id: Int?], NoError> = ids.isEmpty ? .single([:]) :
                        engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0) }))
                    return chatScope.preservingPresentation(counts |> map { counts in
                        var entries: [String: Value] = [:]
                        for key in ids {
                            guard let chat = chats.peers[key] else { continue }
                            entries[String(key.toInt64())] = ["title": .string(title(chat._asPeer())), "members": (counts[key] ?? nil).map(Value.int) ?? .null]
                        }
                        return ["canBan": .bool(canBan), "joinedIds": .list(chats.joinedChatIds.map { .string(String($0.toInt64())) }),
                                "creatorIds": .list(ids.map { .string(String($0.toInt64())) }), "chats": .record(entries)]
                    })
                }
            }
            let disposable = origin.preservingPresentation(changes |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
            return { disposable.dispose() }
        }
    }

    public func perform(_ request: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .moderate(selection) = request.fields else { return false }
        guard LockdownMode.effectiveRule(for: .destructiveActions, scope: .extended) != .never else {
            call.send("applied", ["blocked"])
            return true
        }
        func ids(_ key: String) -> Set<EnginePeer.Id> {
            Set((selection[key]?.asList ?? []).compactMap { backend.peerId($0.text) })
        }
        let community = selection["community"]?.isTruthy == true ? communityTarget : nil
        withOrigin(group, Array(allPeers.union(ids("creatorIds"))) + [community?.0].compactMap { $0 }) { origin in
            let engine = account.engine
            var ran = false
            func run<T>(_ signal: Signal<T, NoError>) {
                ran = true
                _ = origin.preservingPresentation(signal).start()
            }
            let members = bannable.intersection(ids("ban"))
            var updates: [EnginePeer.Id: TelegramChatBannedRights] = [:]
            if selection["banFully"]?.isTruthy == true {
                for member in members { updates[member] = .init(flags: [.banReadMessages], untilDate: .max) }
            } else if let bans = selection["bans"]?.asList {
                for ban in bans {
                    guard case let .record(rights) = ban, let member = rights["id"].flatMap({ backend.peerId($0.text) }), members.contains(member),
                          let flags = rights["flags"]?.asInt.flatMap(Int32.init(exactly:)), let until = rights["until"]?.asInt.flatMap(Int32.init(exactly:)) else { continue }
                    updates[member] = .init(flags: .init(rawValue: flags), untilDate: until)
                }
            }
            if !updates.isEmpty { run(account.setRights(updates, in: group)) }
            if selection["delete"]?.isTruthy == true, !messageIds.isEmpty {
                run(engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone))
                Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: true))
            }
            if selection["spam"]?.isTruthy == true, !messageIds.isEmpty {
                run(engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: ""))
            }
            for author in allPeers.intersection(ids("history")) {
                run(engine.messages.clearAuthorHistory(peerId: channel.id, memberId: author))
            }
            if channel.hasPermission(.deleteAllMessages) {
                for author in allPeers.intersection(ids("reactions")) {
                    run(engine.messages.deleteAllReactionsWithAuthor(peerId: group, authorId: author))
                }
            }
            if let (id, member) = community {
                run(engine.peers.toggleCommunityParticipantBanned(communityId: id, participantId: member, banned: true) |> deliverOnMainQueue |> `catch` { [account] _ -> Signal<Void, NoError> in
                    LoomAppUI.info(translate(key: "UnknownError", []), title: translate(key: "Supergroup.DeleteRestriction.BanUser", []), for: account.window)
                    return .complete()
                })
            }
            call.send("applied", [ran ? "applied" : "cancelled"])
        }
        return true
    }
}
