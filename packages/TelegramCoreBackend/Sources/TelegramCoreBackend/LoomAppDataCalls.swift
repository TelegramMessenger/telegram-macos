import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    final class RecentCalls {
        var entries: [String: (Message, PeerId)] = [:], messages: [String: MessageId] = [:]
        func identifier(_ id: MessageId) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }
    }
    public func newConference() { hooks.newConference { [engine] in engine.calls.createConferenceCall() } }
    func recentCalls() -> AppDataSignal {
        scoped(\.callHistory, { _ in RecentCalls() }) { backend, history in
            let record = backend.hooks.callEntry, list = backend.engine.messages.callList(scope: .all, index: EngineMessage.Index.absoluteUpperBound(), itemCount: 100)
            return (combineLatest(list, backend.hooks.visibility) |> deliverOnMainQueue) |> map { list, visibility in
                history.entries.removeAll(keepingCapacity: true)
                history.messages.removeAll(keepingCapacity: true)
                var peers: [Peer] = [], records: [Value] = []
                for item in list.items {
                    guard case let .message(entry, group) = item else { continue }
                    let message = entry._asMessage()
                    guard visibility.isVisible(message.id.peerId), let raw = message.peers[message.id.peerId] else { continue }
                    let id = (raw as? TelegramSecretChat)?.regularPeerId ?? raw.id
                    guard let peer = message.peers[id] else { continue }
                    let messages = group.filter(visibility.isVisible).map { $0._asMessage() }, key = history.identifier(message.id)
                    history.entries[key] = (message, id)
                    let ids = messages.map { item in
                        let key = history.identifier(item.id)
                        history.messages[key] = item.id
                        return key
                    }
                    records.append(record(message, messages, peer, key, ids))
                    peers.append(peer)
                }
                return LoomAppDataUpdate(["ready": true, "calls": .list(records)], native: peers)
            }
        }
    }
    func redial(_ id: String, _ call: LoomCall) {
        guard let (message, peerId) = callHistory?.entries[id] else { return call.fail("failed") }
        let start = hooks.redial, messageId = message.id
        if let action = message.media.first as? TelegramMediaAction, case let .conferenceCall(conference) = action.action {
            guard conference.duration == nil else { return call.reply(.null) }
            let accountPeerId = engine.account.peerId
            let lookup = engine.peers.joinCallInvitationInformation(messageId: messageId) |> mapError { error -> String in
                switch error {
                case .flood: return "flood"
                case .generic: return "generic"
                case .doesNotExist: return "doesNotExist"
                }
            } |> deliverOnMainQueue |> mapToSignal { info -> Signal<Void, String> in
                let conference = GroupCallInfo(id: info.id, accessHash: info.accessHash, participantCount: info.totalMemberCount, streamDcId: nil, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, recordingStartTimestamp: nil, sortAscending: false, defaultParticipantsAreMuted: nil, messagesAreEnabled: nil, isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, isCreator: false, defaultSendAs: accountPeerId)
                return start(peerId, messageId, conference)
            }
            complete(call, lookup, error: { $0 })
        } else { complete(call, start(peerId, messageId, nil), error: { $0 }) }
    }
    func conference(_ id: String, revoke link: String?, _ call: LoomCall) {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let number = Int64(parts[0]), let hash = Int64(parts[1]) else { return call.fail("invalid") }
        let reference = InternalGroupCallReference.id(id: number, accessHash: hash)
        if let link { complete(call, engine.calls.revokeConferenceInviteLink(reference: reference, link: link), value: { .string($0.listenerLink) }) } else {
            let lookup = engine.calls.getCurrentGroupCall(reference: reference) |> mapError { _ in "failed" } |> mapToSignal { summary -> Signal<GroupCallSummary, String> in
                    guard let summary else { return .fail("notFound") }
                    return .single(summary)
                } |> take(1)
            complete(call, lookup, value: { [hooks] summary in
                hooks.joinConference(summary.info, reference)
                return .null
            }, error: { $0 })
        }
    }
    func rateCall(_ requestAction: LoomActionRequest) {
        guard case .rateCall(let inputCall, let starsCount, let inputComment, let inputUserInitiated, let inputLogs) = requestAction.fields else { return }
        let parts = inputCall.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let id = Int64(parts[0]), let hash = Int64(parts[1]) else { return }
        let callId = CallId(id: id, accessHash: hash), comment = inputComment, userInitiated = inputUserInitiated, includeLogs = inputLogs
        let rate = engine.calls.rateCall(callId: callId, starsCount: Int32(starsCount), comment: comment, userInitiated: userInitiated)
        guard includeLogs || !comment.isEmpty else { _ = rate.startStandalone(); return }
        let mediaReference: AnyMediaReference? = includeLogs ? {
            guard let directory = hooks.callLogsDirectory else { return nil }
            let (id, name) = (Int64.random(in: Int64.min...Int64.max), "\(callId.id)_\(callId.accessHash).log.json")
            return .standalone(media: TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileReferenceMediaResource(localFilePath: directory + "/" + name, randomId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/text", size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: []))
        }() : nil
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(4244000))
        let message = EnqueueMessage.message(text: comment, attributes: [], inlineStickers: [:], mediaReference: mediaReference, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        _ = (rate |> then(enqueueMessages(account: engine.account, peerId: peerId, messages: [message]) |> mapToSignal { _ in .single(()) })).startStandalone()
    }

    public enum GroupCallEdit {
        case title(String, Bool), identity(PeerId), comments(Bool), record(Bool, String?, Bool?), mute(Bool), input(String), noise(Bool)
        case captions(Bool), resetLink
    }

    struct ActiveCall {
        let settings: AppValueSignal, captions: AppValueSignal, streamPeer: PeerId?, credentials: Promise<GroupCallStreamCredentials?>, edit: (GroupCallEdit) -> Void
        let end: () -> Signal<Bool, NoError>
    }
    public func activeCall(peerId: PeerId?, creator: Bool, settings: (Signal<Peer?, NoError>, Signal<Peer, NoError>) -> AppValueSignal, captions: AppValueSignal, edit: @escaping (GroupCallEdit) -> Void, end: @escaping () -> Signal<Bool, NoError>) -> (key: String, close: () -> Void) {
        let peer: Signal<Peer?, NoError> = peerId.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) |> map { $0?._asPeer() } } ?? .single(nil)
        let account = engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId)) |> mapToSignal { peer -> Signal<Peer, NoError> in
                guard let peer else { return .complete() }
                return .single(peer._asPeer())
            }
        let credentials = Promise<GroupCallStreamCredentials?>(nil)
        if creator, let peerId {
            credentials.set(.single(nil) |> then(engine.calls.getGroupCallStreamCredentials(peerId: peerId, isLiveStream: false, revokePreviousCredentials: false)
                |> map(Optional.init) |> `catch` { _ in .single(nil) }))
        }
        return register(\.activeCalls, ActiveCall(settings: settings(peer, account), captions: captions, streamPeer: creator ? peerId : nil, credentials: credentials, edit: edit, end: end))
    }

    struct Room {
        let peer: PeerId?, state: (Int, @escaping (Value) -> Void) -> () -> Void, levels: (@escaping (Value) -> Void) -> () -> Void
        let connection: (@escaping (Value) -> Void) -> () -> Void, perform: (String, [Value]) -> Void, ban: (PeerId, PeerId) -> Void
    }
    public func callRoom(peer: PeerId?, state: @escaping (Int, @escaping (Value) -> Void) -> () -> Void, levels: @escaping (@escaping (Value) -> Void) -> () -> Void,
                         connection: @escaping (@escaping (Value) -> Void) -> () -> Void,
                         perform: @escaping (String, [Value]) -> Void, ban: @escaping (PeerId, PeerId) -> Void) -> (
        String, () -> Void, ([PeerId]) -> Signal<[PeerId: Peer], NoError>, (PeerId) -> Signal<PeerView, NoError>) {
        let (key, close) = register(\.rooms, Room(peer: peer, state: state, levels: levels, connection: connection, perform: perform, ban: ban))
        return (key, close, engine.invitedCallPeers, engine.loomProfileView)
    }
}

private extension TelegramEngine {
    func invitedCallPeers(_ ids: [PeerId]) -> Signal<[PeerId: Peer], NoError> {
        account.postbox.transaction { transaction in ids.reduce(into: [:]) { $0[$1] = transaction.getPeer($1) } }
    }
}
