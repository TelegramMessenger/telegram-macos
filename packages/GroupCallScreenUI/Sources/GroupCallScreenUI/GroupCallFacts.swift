import InputDataUI
import LoomApp
import LoomTelegramAPI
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
        let own = account.peer, raw = own._asPeer()
        return LoomAppData.groupCallFacts(title: state.title, participantCount: summary?.participantCount, isCreator: summary?.info?.isCreator == true,
            videoAllowed: summary?.info?.isVideoEnabled == true, isRecording: state.recordingStartTimestamp != nil, isStream: state.isStream,
            isConference: state.isConference, scheduleTimestamp: state.scheduleTimestamp, subscribedToScheduled: state.subscribedToScheduled,
            networkState: state.networkState == .connected ? "connected" : "connecting", windowIsFullscreen: windowIsFullscreen, encryptionKeyEmoji: encryptionKeyEmoji,
            isMuted: isMuted, mutePermission: state.muteState?.canUnmute, raisedHand: state.raisedHand, canManageCall: state.canManageCall,
            hasVideo: state.sources.video != nil, hasScreencast: state.sources.screencast != nil, screencastDevice: state.sources.screencast,
            sharingFailed: state.sources.failed, presentationEndpoint: state.presentationEndpointId, messagesEnabled: state.messagesEnabled?.isEnabled,
            peer: chatPeer.map(Self.chatRecord) ?? .null,
            account: LoomAppData.groupCallAccount(peerId: Self.id(own.id), title: raw.displayTitle, compactTitle: raw.compactDisplayTitle, avatar: LoomPeerAvatars.name(own.id),
                nameMarks: LoomPeerRecord.marks(raw, includeLiteMode: true), isChannel: own.isBroadcast, about: account.about ?? ""),
            participants: participants.map { participantRecord($0.peer, $0.value) }, invited: invited.map { Self.invitedRecord($0.peer, $0.state) },
            activeVideos: activeVideos.map { LoomAppData.groupCallVideo(endpoint: $0.endpointId, mode: $0.mode.rawValue, order: $0.order, mirrored: $0.isMirrored, native: $0.isNative) })
    }

    private func participantRecord(_ peer: EnginePeer, _ value: GroupCallParticipantsContext.Participant) -> Value {
        let raw = peer._asPeer()
        return LoomAppData.groupCallParticipant(peerId: Self.id(peer.id), title: raw.displayTitle, compactTitle: raw.compactDisplayTitle,
            avatar: LoomPeerAvatars.name(peer.id), nameMarks: LoomPeerRecord.marks(raw, includeLiteMode: true), isChannel: peer.isBroadcast,
            about: value.about ?? "", joined: value.joinTimestamp, joinedVideo: value.joinedVideo, muted: value.muteState != nil,
            canUnmute: value.muteState?.canUnmute != false, mutedByYou: value.muteState?.mutedByYou == true, raisedHand: value.hasRaiseHand,
            speaking: members?.speakingParticipants.contains(peer.id) == true, isAdmin: state.adminIds.contains(peer.id), volume: value.volume,
            audioSource: value.ssrc.map { Int($0) }, presentationAudioSource: value.presentationDescription?.audioSsrc.map { Int($0) },
            camera: value.videoEndpointId, cameraPaused: value.videoDescription?.isPaused == true, screen: value.presentationEndpointId, screenPaused: value.presentationDescription?.isPaused == true)
    }

    private static func invitedRecord(_ peer: EnginePeer, _ state: PresentationGroupCallInvitedPeer.State?) -> Value {
        let raw = peer._asPeer()
        return LoomAppData.groupCallInvited(peerId: id(peer.id), title: raw.displayTitle, compactTitle: raw.compactDisplayTitle,
            avatar: LoomPeerAvatars.name(peer.id), nameMarks: LoomPeerRecord.marks(raw, includeLiteMode: true), isChannel: peer.isBroadcast, invite: invite(state))
    }

    private static func chatRecord(_ peer: EnginePeer) -> Value {
        LoomAppData.groupCallChat(peerId: id(peer.id), title: peer._asPeer().displayTitle, avatar: LoomPeerAvatars.name(peer.id), isCreator: peer.ownsCall, isChannel: peer.isBroadcast)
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
        return LoomAppData.groupCallMessage(id: "\(message.stableId)", authorId: author.map { id($0.id) } ?? "", authorName: author?._asPeer().compactDisplayTitle ?? "",
            avatar: author.map { LoomPeerAvatars.name($0.id) } ?? "", outgoing: !message.isIncoming, text: message.text,
            entityCount: message.entities.count, entities: LoomInputRichText.displayRecords(message.entities))
    }

    private static func id(_ id: EnginePeer.Id) -> String { "\(id.toInt64())" }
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
