import Foundation
import InputDataUI
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramEngineBackend; import TelegramMediaImages
import TelegramUtils

public final class CallPage: LoomBoundLibrary, LoomPageBackend {
    private weak var context: (any AccountContextProtocol)?
    private let peerId: EnginePeer.Id?
    private var calls: [String: (message: EngineMessage, peerId: EnginePeer.Id)] = [:], messages: [String: EngineMessage.Id] = [:]

    public init?(_ arguments: LoomScreenArguments) { (context, peerId) = (arguments.context, arguments.peer()) }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard let engine = context?.engine else { return nil }
        switch read.fields {
        case let .recentCalls(limit):
            let list = engine.messages.callList(scope: .all, index: EngineMessage.Index.absoluteUpperBound(), itemCount: limit)
            return combineLatest(queue: .mainQueue(), list, backend.visibility).start(next: { [weak self] list, visibility in
                if let self { emit(self.history(list, limit, visibility)) }
            }).dispose
        case .displayAs:
            guard let peerId else { return nil }
            let accountId = engine.account.peerId, peers = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: accountId), TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            let values = combineLatest(queue: .mainQueue(), engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId), peers) |> map { identities, pair -> LoomAppDataUpdate in
                guard let account = pair.0, let chat = pair.1 else { return .emptyUpdate }
                return LoomAppDataUpdate(GroupCallIdentity.records(identities, account: account, chat: chat), native: [account._asPeer()] + identities.map { $0.peer._asPeer() })
            }
            return (backend.visible(peerId, values) |> deliverOnMainQueue).start(next: emit).dispose
        default: return nil
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let context else { return false }
        switch action.fields {
        case .newConference: showNewCallModal(context: context)
        case let .deleteRecentCalls(keys, forEveryone):
            let ids = keys.compactMap { messages[$0] }
            guard ids.count == keys.count else { break }
            _ = context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: forEveryone ? .forEveryone : .forLocalPeer).startStandalone()
        case let .rateCall(key, stars, comment, userInitiated, logs):
            guard let (id, accessHash) = Self.identifier(key) else { break }
            rate(CallId(id: id, accessHash: accessHash), stars: stars, comment, userInitiated: userInitiated, logs: logs, context)
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let context else { return false }
        switch write.fields {
        case let .redial(key): redial(key, call, context)
        case let .clearRecentCalls(forEveryone):
            let messages = context.engine.messages
            let check = messages.callList(scope: .all, index: .absoluteUpperBound(), itemCount: 100) |> take(1) |> castError(ClearCallHistoryError.self) |> mapToSignal { list -> Signal<Never, ClearCallHistoryError> in
                list.items.contains { if case .message = $0 { true } else { false } } ? .fail(.generic) : .complete()
            }
            backend.deliver(call, messages.clearCallHistory(forEveryone: forEveryone) |> then(check))
        case let .joinConference(key):
            guard let (id, accessHash) = Self.identifier(key) else { call.fail("invalid"); break }
            let reference = InternalGroupCallReference.id(id: id, accessHash: accessHash)
            let lookup = context.engine.calls.getCurrentGroupCall(reference: reference) |> take(1) |> mapError { _ in "failed" } |> mapToSignal { summary -> Signal<GroupCallSummary, String> in
                summary.map(Signal.single) ?? .fail("notFound")
            }
            call.complete(lookup, value: {
                _ = context.sharedContext.callHost.joinConference(context, $0.info, reference).startStandalone()
                return .null
            }, error: { .string($0) })
        case let .revokeConferenceLink(key, link):
            guard let (id, accessHash) = Self.identifier(key) else { call.fail("invalid"); break }
            call.complete(context.engine.calls.revokeConferenceInviteLink(reference: .id(id: id, accessHash: accessHash), link: link), value: { .string($0.listenerLink) })
        default: return false
        }
        return true
    }

    private static func identifier(_ key: String) -> (Int64, Int64)? {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let id = Int64(parts[0]), let accessHash = Int64(parts[1]) else { return nil }
        return (id, accessHash)
    }

    private func history(_ list: EngineCallList, _ limit: Int, _ visibility: LoomTelegramReadVisibility) -> LoomAppDataUpdate {
        (calls, messages) = ([:], [:])
        var peers: [EnginePeer] = [], records: [Value] = []
        for case let .message(message, group) in list.items {
            guard visibility.isVisible(message.id.peerId), let raw = message.peers[message.id.peerId] else { continue }
            let id = (raw as? TelegramSecretChat)?.regularPeerId ?? raw.id
            guard let peer = message.peers[id].map(EnginePeer.init) else { continue }
            let shown = group.filter { visibility.isVisible($0.id.peerId) }, keys = shown.map { LoomMediaImages.key($0.id) }, key = LoomMediaImages.key(message.id)
            calls[key] = (message, id)
            zip(keys, shown).forEach { messages[$0] = $1.id }
            records.append(CallHistory.entry(message, messages: shown, peer: peer, id: key, messageIds: keys))
            peers.append(peer)
        }
        return LoomAppDataUpdate(["ready": true, "limit": .int(limit), "more": .bool(list.hasEarlier), "calls": .list(records)], native: peers.map { $0._asPeer() })
    }

    private func redial(_ key: String, _ call: LoomCall, _ context: any AccountContextProtocol) {
        guard let (message, peerId) = calls[key], let action = (message.media.first as? TelegramMediaAction)?.action else { return call.fail("failed") }
        guard case let .conferenceCall(conference) = action else {
            let isVideo = if case .phoneCall(_, _, _, true) = action { true } else { false }
            return call.complete(phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue |> map { applyUIPCallResult($0) })
        }
        guard conference.duration == nil else { return call.reply(.null) }
        let lookup = context.engine.peers.joinCallInvitationInformation(messageId: message.id) |> mapError { error -> String in
            switch error {
            case .flood: "flood"
            case .generic: "generic"
            case .doesNotExist: "doesNotExist"
            }
        } |> deliverOnMainQueue |> mapToSignal { info -> Signal<Void, String> in
            let conference = GroupCallInfo(id: info.id, accessHash: info.accessHash, participantCount: info.totalMemberCount, streamDcId: nil, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil, sortAscending: false, defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: context.peerId)
            return context.sharedContext.callHost.joinConference(context, conference, .message(id: message.id)) |> take(1) |> map { _ in } |> castError(String.self)
        }
        call.complete(lookup, error: { .string($0) })
    }

    private func rate(_ id: CallId, stars: Int, _ comment: String, userInitiated: Bool, logs: Bool, _ context: any AccountContextProtocol) {
        let rate = context.engine.calls.rateCall(callId: id, starsCount: Int32(stars), comment: comment, userInitiated: userInitiated)
        guard logs || !comment.isEmpty else { _ = rate.startStandalone(); return }
        let mediaReference: AnyMediaReference? = logs ? {
            let (file, name) = (Int64.random(in: Int64.min...Int64.max), "\(id.id)_\(id.accessHash).log.json")
            return .standalone(media: TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: file), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: callLogsPath(account: context.account) + "/" + name, randomId: file), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: []))
        }() : nil
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(4244000))
        let message = EnqueueMessage.message(text: comment, attributes: [], inlineStickers: [:], mediaReference: mediaReference, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        _ = (rate |> then(enqueueMessages(account: context.account, peerId: peerId, messages: [message]) |> mapToSignal { _ in .single(()) })).startStandalone()
    }
}

enum GroupCallIdentity {
    static func records(_ peers: [FoundPeer], account: EnginePeer, chat: EnginePeer) -> Value {
        let rawChat = chat._asPeer()
        return .record([
            "ready": true, "isGroup": .bool(rawChat.isGroup), "isSupergroup": .bool(rawChat.isSupergroup),
            "account": peerRecord(account, subscribers: nil),
            "peers": .list(peers.map { peerRecord($0.peer, subscribers: $0.subscribers) })
        ])
    }

    static func peerRecord(_ peer: EnginePeer, subscribers: Int32?) -> Value {
        let raw = peer._asPeer()
        return LoomAppDataInviteRecords.peerName(peer, id: peer.id.toInt64(), avatar: LoomPeerAvatars.name(peer.id), fields: [
            "isChannel": .bool(raw.isChannel), "isGroup": .bool(raw.isGroup), "isSupergroup": .bool(raw.isSupergroup),
            "subscribers": subscribers.map { .int(Int($0)) } ?? .null,
            "isScam": .bool(raw.isScam), "isFake": .bool(raw.isFake), "isVerified": .bool(raw.isVerified),
            "verificationIcon": raw.verificationIconFileId.map { .int(Int($0)) } ?? .null,
        ])
    }
}
