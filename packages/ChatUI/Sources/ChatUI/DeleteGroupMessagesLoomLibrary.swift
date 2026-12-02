import AlertsUI
import AppAnalytics
import Cocoa
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum DeleteGroupMessagesLoomLibrary {
    struct Input {
        let account: any AccountContextProtocol
        let channel: TelegramChannel
        let messages: [Message]
        let allPeers: Set<PeerId>
        let reactionAuthor: PeerId?
        let analyticsOrigin: AnalyticsContext

        init(account: any AccountContextProtocol, channel: TelegramChannel, messages: [Message], allPeers: Set<PeerId>, reactionAuthor: PeerId?, analyticsContext: AnalyticsContext?) {
            self.account = account
            self.channel = channel
            self.messages = messages
            self.allPeers = allPeers
            self.reactionAuthor = reactionAuthor

            let inherited = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
            var origin = Analytics.shared.captureContext(engine: account.engine, peerId: channel.id, inherited: inherited)
            for message in messages {
                origin = origin.restricting(peerId: message.id.peerId)
                if let author = message.author {
                    origin = origin.restricting(peerId: author.id)
                }
            }
            for peerId in allPeers.union([reactionAuthor, channel.linkedCommunityId, channel.linkedMonoforumId].compactMap { $0 }) {
                origin = origin.restricting(peerId: peerId)
            }
            self.analyticsOrigin = origin
        }

        var community: (id: PeerId, participant: PeerId)? {
            guard let id = channel.linkedCommunityId, case .group = channel.info, allPeers.count == 1, let participant = allPeers.first else { return nil }
            return (id, participant)
        }
    }

    static func make(context input: Input) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupMessageModeration])
        libraries.implementSource("groupMessageModeration.options") { _, call, update in
            let presentation = input.analyticsOrigin.beginPresentation()
            defer { presentation.end() }
            let peers = input.allPeers.compactMap { id in
                input.messages.lazy.compactMap { message in
                    message.peers[id] ?? (message.author?.id == id ? message.author : nil) ?? (message.effectiveAuthor?.id == id ? message.effectiveAuthor : nil)
                }.first
            }
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                if let avatars = screen.images as? LoomPeerAvatars {
                    avatars.update(peers)
                } else {
                    let avatars = LoomPeerAvatars(account: input.account.account, fallback: screen.images)
                    avatars.update(peers)
                    screen.images = avatars
                }
            }
            let rights = allGroupPermissionList(peer: input.channel).map { $0.0 }
            let media = banSendMediaSubList().map { $0.0 }
            let defaultBans = input.channel.defaultBannedRights?.flags
            let initialRights = defaultBans?.union([.banSendText, .banSendMedia]).union(TelegramChatBannedRightsFlags(media))
            func permission(_ right: TelegramChatBannedRightsFlags) -> Value {
                let dependencies = ChatPanelsHooks.shared.groupPermissionDependencies(right)
                return .record([
                    "id": .int(Int(right.rawValue)),
                    "title": .string(ChatPanelsHooks.shared.stringForGroupPermission(right, input.channel)),
                    "enabled": .bool(defaultBans?.contains(right) == false),
                    "media": .bool(right == .banSendMedia),
                    "dependencies": .list((rights + media).filter { dependencies.contains($0) }.map { .int(Int($0.rawValue)) }),
                ])
            }
            update(.record([
                "ready": .bool(true),
                "reaction": .bool(input.reactionAuthor != nil),
                "messageCount": .int(input.messages.count),
                "groupTitle": .string(input.channel.compactDisplayTitle),
                "authorName": peers.count == 1 ? .string(peers[0].compactDisplayTitle) : .null,
                "peerIds": .list(input.allPeers.map { .string(String($0.toInt64())) }),
                "peers": .list(peers.map { .record([
                    "id": .string(String($0.id.toInt64())),
                    "title": .string($0.displayTitle),
                    "avatar": .string(LoomPeerAvatars.name($0.id)),
                ]) }),
                "canBan": .bool(input.channel.hasPermission(.banMembers)),
                "canDeleteReactions": .bool(input.channel.hasPermission(.deleteAllMessages)),
                "canRestrict": .bool(defaultBans != nil),
                "rights": .list(rights.map(permission)),
                "mediaRights": .list(media.map(permission)),
                "initialRights": .list((rights + media).filter { initialRights?.contains($0) == true }.map { .int(Int($0.rawValue)) }),
            ]))
            return {}
        }
        libraries.implementSource("groupMessageModeration.community") { _, _, update in
            guard let (communityId, participantId) = input.community else { return {} }
            let context = input.account
            let analyticsOrigin = input.analyticsOrigin
            let signal = combineLatest(
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)),
                context.engine.peers.communityParticipantJoinedChats(communityId: communityId, participantId: participantId)
            )
            |> mapToSignal { communityPeer, joinedChats -> Signal<(EnginePeer?, CommunityParticipantJoinedChats, [PeerId: Int?]), NoError> in
                let peerIds = [communityPeer?.id].compactMap { $0 } + joinedChats.creatorChatIds + joinedChats.joinedChatIds + Array(joinedChats.peers.keys) + joinedChats.peers.values.map { $0.id }
                let origin = peerIds.reduce(analyticsOrigin) { $0.restricting(peerId: $1) }
                if origin.isExcluded {
                    analyticsOrigin.scope?.exclude()
                }
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                guard !joinedChats.creatorChatIds.isEmpty else {
                    return .single((communityPeer, joinedChats, [:]))
                }
                return origin.preservingPresentation(context.engine.data.subscribe(EngineDataMap(joinedChats.creatorChatIds.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0) })))
                |> map { (communityPeer, joinedChats, $0) }
            }
            let disposable = analyticsOrigin.preservingPresentation(signal |> deliverOnMainQueue).start(next: { communityPeer, joinedChats, counts in
                let chatCount = Set(joinedChats.creatorChatIds + joinedChats.joinedChatIds).count
                let available: Bool
                if case let .community(community) = communityPeer {
                    available = community.hasPermission(.banUsers) && chatCount > 0
                } else {
                    available = false
                }
                update(.record([
                    "available": .bool(available),
                    "chatCount": .int(chatCount),
                    "creatorIds": .list(joinedChats.creatorChatIds.map { .string(String($0.toInt64())) }),
                    "chats": .list(joinedChats.creatorChatIds.compactMap { id in
                        guard let peer = joinedChats.peers[id] else { return nil }
                        return .record([
                            "title": .string(peer._asPeer().displayTitle),
                            "members": .int(counts[id].flatMap { $0 } ?? 0),
                        ])
                    }),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("groupMessageModeration.authorize") { args, call in
            let event = args[0].text
            let window = (call.origin as? NSView)?.window as? Window ?? input.account.window
            let presentation = input.analyticsOrigin.beginPresentation()
            defer { presentation.end() }
            LockdownMode.authorize(.destructiveActions, scope: .extended, confirm: { answer in
                confirmLockdownAction(for: window, title: args[1].text, information: args[2].text, action: args[3].text, completion: answer)
            }, blocked: {}, completion: { allowed in
                let result = allowed ? "allowed" : (LockdownMode.effectiveRule(for: .destructiveActions, scope: .extended) == .never ? "blocked" : "cancelled")
                call.send(event, [.string(result)])
            })
        }
        libraries.implementAction("groupMessageModeration.apply") { args, call in
            let result = apply(args[1], input: input)
            call.send(args[0].text, [.string(result)])
        }
        return libraries
    }

    private static func peerIds(_ value: Value?) -> Set<PeerId> {
        Set((value?.asList ?? []).compactMap { $0.asString.flatMap(Int64.init).map { PeerId($0) } })
    }

    private static func apply(_ selection: Value, input: Input) -> String {
        guard LockdownMode.effectiveRule(for: .destructiveActions, scope: .extended) != .never else { return "blocked" }
        guard case let .record(selection) = selection else { return "cancelled" }

        let context = input.account
        let channel = input.channel
        let allPeers = input.allPeers
        let messageIds = input.messages.map { $0.id }
        let messagesPeerId = channel.isMonoForum ? channel.linkedMonoforumId ?? channel.id : channel.id
        let banPeers = channel.hasPermission(.banMembers) ? peerIds(selection["ban"]).intersection(allPeers) : []
        let historyPeers = peerIds(selection["history"]).intersection(allPeers)
        let reactionPeers = channel.hasPermission(.deleteAllMessages) ? peerIds(selection["reactions"]).intersection(allPeers) : []
        let community = selection["community"]?.isTruthy == true ? input.community : nil
        let affectedPeers = allPeers.union(peerIds(selection["creatorIds"])).union([community?.id].compactMap { $0 })
        let analyticsOrigin = input.analyticsOrigin
        let operationOrigin = affectedPeers.reduce(Analytics.shared.captureContext(engine: context.engine, peerId: messagesPeerId, inherited: analyticsOrigin)) { $0.restricting(peerId: $1) }
        if operationOrigin.isExcluded {
            analyticsOrigin.scope?.exclude()
        }
        let presentation = operationOrigin.beginPresentation()
        defer { presentation.end() }

        var signals: [Signal<Void, NoError>] = []
        if !banPeers.isEmpty {
            let bans: TelegramChatBannedRightsFlags
            if selection["banFully"]?.isTruthy == true {
                bans = [.banReadMessages]
            } else {
                let allowed = Set((selection["rights"]?.asList ?? []).compactMap { $0.asInt })
                let rights = (allGroupPermissionList(peer: channel) + banSendMediaSubList()).map { $0.0 }
                bans = TelegramChatBannedRightsFlags(rights.filter { !allowed.contains(Int($0.rawValue)) })
            }
            for peerId in banPeers {
                signals.append(context.peerChannelMemberCategoriesContextsManager.updateMemberBannedRights(peerId: messagesPeerId, memberId: peerId, bannedRights: .init(flags: bans, untilDate: Int32.max)))
            }
        }

        var applied = false
        if selection["delete"]?.isTruthy == true, let firstMessageId = messageIds.first {
            if let reactionAuthor = input.reactionAuthor {
                _ = operationOrigin.preservingPresentation(context.engine.messages.deleteReaction(messageId: firstMessageId, authorId: reactionAuthor)).start()
                applied = true
            } else {
                signals.append(context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone))
                Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: true))
            }
        }
        if selection["spam"]?.isTruthy == true, !messageIds.isEmpty {
            signals.append(context.engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: ""))
        }
        for peerId in historyPeers {
            signals.append(context.engine.messages.clearAuthorHistory(peerId: channel.id, memberId: peerId))
        }
        for peerId in reactionPeers {
            _ = operationOrigin.preservingPresentation(context.engine.messages.deleteAllReactionsWithAuthor(peerId: messagesPeerId, authorId: peerId)).start()
            applied = true
        }
        if let (id, participant) = community {
            _ = operationOrigin.preservingPresentation(context.engine.peers.toggleCommunityParticipantBanned(communityId: id, participantId: participant, banned: true)).start()
            applied = true
        }
        if !signals.isEmpty {
            _ = operationOrigin.preservingPresentation(combineLatest(signals)).start()
            applied = true
        }
        return applied ? "applied" : "cancelled"
    }
}
