import TelegramCore

package extension PresentationGroupCallState {
    static func initialValue(myPeerId: EnginePeer.Id, title: String?, scheduledTimestamp: Int32?, subscribedToScheduled: Bool, isStream: Bool, isChannel: Bool, isConference: Bool, isMuted: Bool, messagesEnabled: GroupCallParticipantsContext.State.MessagesAreEnabled?) -> PresentationGroupCallState {
        return PresentationGroupCallState(
            myPeerId: myPeerId,
            networkState: .connecting,
            canManageCall: false,
            adminIds: Set(),
            muteState: isMuted ? GroupCallParticipantsContext.Participant.MuteState(canUnmute: true, mutedByYou: false) : nil,
            defaultParticipantMuteState: nil,
            messagesEnabled: messagesEnabled,
            recordingStartTimestamp: nil,
            title: title,
            raisedHand: false,
            scheduleTimestamp: scheduledTimestamp,
            subscribedToScheduled: subscribedToScheduled,
            isVideoEnabled: false,
            isStream: isStream,
            isChannel: isChannel,
            isConference: isConference,
            defaultSendAs: nil,
            sendPaidMessageStars: nil,
            sendAs: []
        )
    }

    mutating func applyGroupCallState(
        _ state: GroupCallParticipantsContext.State,
        adminIds: Set<EnginePeer.Id>?,
        accountPeerId: EnginePeer.Id,
        updateSubscribedToScheduled: Bool = true
    ) {
        if let adminIds {
            self.adminIds = adminIds
        }
        let effectiveAdminIds = adminIds ?? state.adminIds
        self.canManageCall = state.isCreator || effectiveAdminIds.contains(accountPeerId)
        if self.canManageCall && state.defaultParticipantsAreMuted.canChange {
            self.defaultParticipantMuteState = state.defaultParticipantsAreMuted.isMuted ? .muted : .unmuted
        }
        self.messagesEnabled = state.messagesAreEnabled
        self.defaultSendAs = state.defaultSendAs
        self.sendPaidMessageStars = state.messagesAreEnabled.sendPaidMessagesStars
        self.recordingStartTimestamp = state.recordingStartTimestamp
        self.title = state.title
        self.scheduleTimestamp = state.scheduleTimestamp
        if updateSubscribedToScheduled {
            self.subscribedToScheduled = state.subscribedToScheduled
        }
    }
}

package extension GroupCallInfo {
    func summaryInfo(from state: GroupCallParticipantsContext.State) -> GroupCallInfo {
        var info = self
        info.participantCount = state.totalCount
        info.streamDcId = nil
        info.title = state.title
        info.scheduleTimestamp = state.scheduleTimestamp
        info.subscribedToScheduled = state.subscribedToScheduled
        info.recordingStartTimestamp = state.recordingStartTimestamp
        info.sortAscending = state.sortAscending
        info.defaultParticipantsAreMuted = state.defaultParticipantsAreMuted
        info.messagesAreEnabled = state.messagesAreEnabled
        info.isVideoEnabled = state.isVideoEnabled
        info.unmutedVideoLimit = state.unmutedVideoLimit
        return info
    }

    func startedInfo(from state: GroupCallParticipantsContext.State) -> GroupCallInfo {
        var info = self
        info.participantCount = state.totalCount
        info.title = state.title
        info.scheduleTimestamp = nil
        info.subscribedToScheduled = false
        info.recordingStartTimestamp = nil
        info.sortAscending = true
        info.defaultParticipantsAreMuted = self.defaultParticipantsAreMuted ?? state.defaultParticipantsAreMuted
        info.messagesAreEnabled = state.messagesAreEnabled
        info.isCreator = state.isCreator
        return info
    }
}

package extension [GroupCallParticipantsContext.Participant] {
    mutating func appendStream(of chatPeer: EngineRawPeer, joinTimestamp: Int32, sortAscending: Bool) {
        removeAll(where: { $0.id == .peer(chatPeer.id) })
        append(GroupCallParticipantsContext.Participant(
            id: .peer(chatPeer.id),
            peer: .init(chatPeer),
            ssrc: 100,
            videoDescription: GroupCallParticipantsContext.Participant.VideoDescription(
                endpointId: "unified",
                ssrcGroups: [],
                audioSsrc: 100,
                isPaused: false
            ),
            presentationDescription: nil,
            joinTimestamp: joinTimestamp,
            raiseHandRating: nil,
            hasRaiseHand: false,
            activityTimestamp: nil,
            activityRank: nil,
            muteState: GroupCallParticipantsContext.Participant.MuteState(canUnmute: false, mutedByYou: false),
            volume: nil,
            about: nil,
            joinedVideo: false,
            paidStarsTotal: nil
        ))
        sort(by: { GroupCallParticipantsContext.Participant.compare(lhs: $0, rhs: $1, sortAscending: sortAscending) })
    }
}

package func groupAdminIds(_ cachedData: EngineCachedPeerData?) -> [EnginePeer.Id] {
    groupAdminIds((cachedData as? CachedGroupData)?.participants.map { .known($0.participants.map(EngineLegacyGroupParticipant.init)) } ?? .unknown)
}

package func groupAdminIds(_ participants: EnginePeerCachedInfoItem<[EngineLegacyGroupParticipant]>) -> [EnginePeer.Id] {
    guard case let .known(participants) = participants else { return [] }
    return participants.compactMap { if case .member = $0 { nil } else { $0.peerId } }
}
