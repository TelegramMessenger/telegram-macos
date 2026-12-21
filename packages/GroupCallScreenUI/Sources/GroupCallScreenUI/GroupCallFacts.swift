import InputDataUI
import LoomCore
import OnDeviceSpeech
import Postbox
import Strings
import TelegramCallsCore
import TelegramCore
import TelegramUtils

struct GroupCallActiveVideo: Hashable {
    enum Mode: String {
        case main
        case list
    }

    let endpointId: String
    let mode: Mode
    let order: Int
    var isMirrored = false
    var isNative = false
}

struct GroupCallFacts {
    let state: PresentationGroupCallState
    let isMuted: Bool
    let members: PresentationGroupCallMembers?
    let invited: [(peer: Peer, state: PresentationGroupCallInvitedPeer.State?)]
    let summary: PresentationGroupCallSummaryState?
    let chatPeer: Peer?
    let account: (peer: Peer, about: String?)
    let activeVideos: [GroupCallActiveVideo]
    let encryptionKeyEmoji: [String]
    let messages: [GroupCallMessagesContext.Message]
    let windowIsFullscreen: Bool

    var participants: [(peer: Peer, value: GroupCallParticipantsContext.Participant)] {
        (members?.participants ?? []).compactMap { value in value.peer.map { ($0._asPeer(), value) } }
    }

    var peers: [Peer] {
        [account.peer] + participants.map(\.peer) + invited.map(\.peer) + [chatPeer].compactMap { $0 } + messages.compactMap { $0.author?._asPeer() }
    }

    func peer(_ id: PeerId) -> Peer? { peers.first { $0.id == id } }

    var record: LoomRecord {
        var facts: [String: Value] = [
            "title": Self.text(state.title),
            "participantCount": summary.map { .int($0.participantCount) } ?? .null,
            "isCreator": .bool(summary?.info?.isCreator == true),
            "videoAllowed": .bool(summary?.info?.isVideoEnabled == true),
            "isRecording": .bool(state.recordingStartTimestamp != nil),
            "isStream": .bool(state.isStream),
            "isConference": .bool(state.isConference),
            "scheduleTimestamp": state.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
            "subscribedToScheduled": .bool(state.subscribedToScheduled),
            "networkState": .string(state.networkState == .connected ? "connected" : "connecting"),
            "windowIsFullscreen": .bool(windowIsFullscreen),
            "encryptionKeyEmoji": .list(encryptionKeyEmoji.map(Value.string)),
        ]
        facts["isMuted"] = .bool(isMuted)
        facts["mutePermission"] = state.muteState.map { .bool($0.canUnmute) } ?? .null
        facts["raisedHand"] = .bool(state.raisedHand)
        facts["canManageCall"] = .bool(state.canManageCall)
        facts["hasVideo"] = .bool(state.sources.video != nil)
        facts["hasScreencast"] = .bool(state.sources.screencast != nil)
        facts["screencastDevice"] = Self.text(state.sources.screencast?.deviceIdKey())
        facts["sharingFailed"] = .bool(state.sources.failed)
        facts["presentationEndpoint"] = Self.text(state.presentationEndpointId)
        facts["hasMessagesSetting"] = .bool(state.messagesEnabled != nil)
        facts["commentsEnabled"] = .bool(state.messagesEnabled?.isEnabled == true)
        facts["peer"] = chatPeer.map(Self.chatRecord) ?? .null
        facts["account"] = .record(Self.peerRecord(account.peer, ["about": .string(account.about ?? "")]))
        facts["participants"] = .list(participants.map { .record(participantRecord($0.peer, $0.value)) })
        facts["invited"] = .list(invited.map { .record(Self.peerRecord($0.peer, ["invite": .string(Self.invite($0.state))])) })
        facts["activeVideos"] = .list(activeVideos.map {
            .record(["endpoint": .string($0.endpointId), "mode": .string($0.mode.rawValue), "order": .int($0.order), "mirrored": .bool($0.isMirrored), "native": .bool($0.isNative)])
        })
        return LoomRecord(facts)
    }

    private func participantRecord(_ peer: Peer, _ value: GroupCallParticipantsContext.Participant) -> LoomRecord {
        var facts: [String: Value] = [
            "about": .string(value.about ?? ""),
            "joined": .int(Int(value.joinTimestamp)),
            "joinedVideo": .bool(value.joinedVideo),
            "muted": .bool(value.muteState != nil),
            "canUnmute": .bool(value.muteState?.canUnmute != false),
            "mutedByYou": .bool(value.muteState?.mutedByYou == true),
            "raisedHand": .bool(value.hasRaiseHand),
            "speaking": .bool(members?.speakingParticipants.contains(peer.id) == true),
            "isAdmin": .bool(state.adminIds.contains(peer.id)),
        ]
        facts["volume"] = value.volume.map { .int(Int($0)) } ?? .null
        facts["audioSource"] = value.ssrc.map { .int(Int($0)) } ?? .null
        facts["presentationAudioSource"] = value.presentationDescription?.audioSsrc.map { .int(Int($0)) } ?? .null
        facts["camera"] = Self.text(value.videoEndpointId)
        facts["cameraPaused"] = .bool(value.videoDescription?.isPaused == true)
        facts["screen"] = Self.text(value.presentationEndpointId)
        facts["screenPaused"] = .bool(value.presentationDescription?.isPaused == true)
        return Self.peerRecord(peer, facts)
    }

    private static func chatRecord(_ peer: Peer) -> Value {
        .record([
            "peerId": id(peer.id),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "isCreator": .bool(peer.groupAccess.isCreator),
            "isChannel": .bool(peer.isChannel),
        ])
    }

    private static func invite(_ state: PresentationGroupCallInvitedPeer.State?) -> String {
        guard let state else { return "none" }
        switch state {
        case .requesting: return "requesting"
        case .ringing: return "ringing"
        case .connecting: return "connecting"
        }
    }

    static func messageRecord(_ message: GroupCallMessagesContext.Message) -> Value {
        let author = message.author?._asPeer()
        return .record([
            "id": .string("\(message.stableId)"),
            "authorId": author.map { id($0.id) } ?? .string(""),
            "authorName": .string(author?.compactDisplayTitle ?? ""),
            "avatar": .string(author.map { LoomPeerAvatars.name($0.id) } ?? ""),
            "outgoing": .bool(!message.isIncoming),
            "text": .string(message.text),
            "entityCount": .int(message.entities.count),
            "entities": LoomInputRichText.displayRecords(message.entities),
        ])
    }

    static func captionRecords(_ state: CallCaptionsState) -> Value {
        .list(state.lines.map { .record(["speaker": .int(Int($0.speaker)), "text": .string($0.text)]) })
    }

    static func captionStatus(_ state: CallCaptionsState) -> Value {
        switch state.status {
        case .off: return "off"
        case .downloading: return "downloading"
        case .preparing: return "preparing"
        case .active: return "active"
        case .unavailable: return "unavailable"
        case .failed: return "failed"
        }
    }

    private static func id(_ id: PeerId) -> Value { .string("\(id.toInt64())") }
    private static func text(_ value: String?) -> Value { value.map(Value.string) ?? .null }

    private static func peerRecord(_ peer: Peer, _ extra: [String: Value]) -> LoomRecord {
        var facts = extra
        facts["peerId"] = id(peer.id)
        facts["title"] = .string(peer.displayTitle)
        facts["compactTitle"] = .string(peer.compactDisplayTitle)
        facts["avatar"] = .string(LoomPeerAvatars.name(peer.id))
        facts["verified"] = .bool(peer.isVerified)
        facts["scam"] = .bool(peer.isScam)
        facts["fake"] = .bool(peer.isFake)
        facts["premium"] = .bool(peer.isPremium)
        facts["hasEmojiStatus"] = .bool(peer.emojiStatus != nil)
        facts["isChannel"] = .bool(peer.isChannel)
        return LoomRecord(facts)
    }
}
