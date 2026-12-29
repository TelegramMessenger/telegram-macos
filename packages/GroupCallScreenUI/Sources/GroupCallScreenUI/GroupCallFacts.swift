import InputDataUI
import LoomCore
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

struct GroupCallVideoRequest: Equatable {
    let peerId: EnginePeer.Id
    let endpointId: String
    let isScreencast, isLocal: Bool
    let minimum, maximum: PresentationGroupCallRequestedVideo.Quality
    let modes: [GroupCallActiveVideo.Mode]

    init?(_ value: Value) {
        guard case let .record(fields) = value, let id = fields["peerId"]?.asString.flatMap(Int64.init),
              let endpointId = fields["endpoint"]?.asString, let modes = fields["modes"]?.asList,
              let minimum = Self.quality(fields["minimum"]), let maximum = Self.quality(fields["maximum"]) else { return nil }
        peerId = EnginePeer.Id(id)
        self.endpointId = endpointId
        isScreencast = fields["screencast"]?.isTruthy == true
        isLocal = fields["local"]?.isTruthy == true
        self.minimum = minimum
        self.maximum = maximum
        self.modes = modes.compactMap { $0.asString.flatMap(GroupCallActiveVideo.Mode.init) }
    }

    func channel(in participants: [GroupCallParticipantsContext.Participant]) -> PresentationGroupCallRequestedVideo? {
        guard !isLocal, let sender = participants.first(where: { $0.id == .peer(peerId) }) else { return nil }
        let channel = isScreencast ? sender.requestedPresentationVideoChannel(minQuality: minimum, maxQuality: maximum) : sender.requestedVideoChannel(minQuality: minimum, maxQuality: maximum)
        return channel?.endpointId == endpointId ? channel : nil
    }

    private static func quality(_ value: Value?) -> PresentationGroupCallRequestedVideo.Quality? {
        switch value?.asString {
        case "full": .full
        case "medium": .medium
        case "thumbnail": .thumbnail
        default: nil
        }
    }
}

struct GroupCallFacts {
    let state: PresentationGroupCallState
    let isMuted: Bool
    let members: PresentationGroupCallMembers?
    let invited: [(peer: EnginePeer, state: PresentationGroupCallInvitedPeer.State?)]
    let summary: PresentationGroupCallSummaryState?
    let chatPeer: EnginePeer?
    let account: (peer: EnginePeer, about: String?)
    let activeVideos: [GroupCallActiveVideo]
    let encryptionKeyEmoji: [String]
    let messages: [GroupCallMessagesContext.Message]
    let windowIsFullscreen: Bool

    var participants: [(peer: EnginePeer, value: GroupCallParticipantsContext.Participant)] {
        (members?.participants ?? []).compactMap { value in value.peer.map { ($0, value) } }
    }

    var peers: [EnginePeer] {
        [account.peer] + participants.map(\.peer) + invited.map(\.peer) + [chatPeer].compactMap { $0 } + messages.compactMap(\.author)
    }

    func peer(_ id: EnginePeer.Id) -> EnginePeer? { peers.first { $0.id == id } }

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
        facts["screencastDevice"] = Self.text(state.sources.screencast)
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

    private func participantRecord(_ peer: EnginePeer, _ value: GroupCallParticipantsContext.Participant) -> LoomRecord {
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

    private static func chatRecord(_ peer: EnginePeer) -> Value {
        .record([
            "peerId": id(peer.id),
            "title": .string(peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "isCreator": .bool(peer.ownsCall),
            "isChannel": .bool(peer.isBroadcast),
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
        let author = message.author
        return .record([
            "id": .string("\(message.stableId)"),
            "authorId": author.map { id($0.id) } ?? .string(""),
            "authorName": .string(author?._asPeer().compactDisplayTitle ?? ""),
            "avatar": .string(author.map { LoomPeerAvatars.name($0.id) } ?? ""),
            "outgoing": .bool(!message.isIncoming),
            "text": .string(message.text),
            "entityCount": .int(message.entities.count),
            "entities": LoomInputRichText.displayRecords(message.entities),
        ])
    }

    private static func id(_ id: EnginePeer.Id) -> Value { .string("\(id.toInt64())") }
    private static func text(_ value: String?) -> Value { value.map(Value.string) ?? .null }

    private static func peerRecord(_ peer: EnginePeer, _ extra: [String: Value]) -> LoomRecord {
        var facts = extra
        facts["peerId"] = id(peer.id)
        facts["title"] = .string(peer._asPeer().displayTitle)
        facts["compactTitle"] = .string(peer._asPeer().compactDisplayTitle)
        facts["avatar"] = .string(LoomPeerAvatars.name(peer.id))
        facts["verified"] = .bool(peer._asPeer().isVerified)
        facts["scam"] = .bool(peer._asPeer().isScam)
        facts["fake"] = .bool(peer._asPeer().isFake)
        facts["premium"] = .bool(peer._asPeer().isPremium)
        facts["hasEmojiStatus"] = .bool(peer._asPeer().emojiStatus != nil)
        facts["isChannel"] = .bool(peer.isBroadcast)
        return LoomRecord(facts)
    }
}

private extension EnginePeer {
    var ownsCall: Bool {
        if case let .legacyGroup(group) = self, case .creator = group.role { return true }
        if case let .channel(channel) = self { return channel.flags.contains(.isCreator) }
        return false
    }
}

extension EnginePeer {
    var isBroadcast: Bool {
        if case let .channel(channel) = self, case .broadcast = channel.info { return true }
        return false
    }
}
