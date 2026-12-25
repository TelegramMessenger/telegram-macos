enum GroupCallAudience {
    case group
    case channel
    case conference

    init(isConference: Bool, isChannel: Bool) {
        self = isConference ? .conference : isChannel ? .channel : .group
    }

    var pickerPurpose: String {
        switch self {
        case .group: "groupCall.add"
        case .channel: "groupCall.channel"
        case .conference: "groupCall.conference"
        }
    }

    func pickerLimit(freePlaces: Int) -> Int? {
        switch self {
        case .group: 1
        case .channel: 100
        case .conference: freePlaces > 0 ? freePlaces : nil
        }
    }

    func outcome(picked: Int, invited: Int) -> GroupCallInvitationOutcome? {
        guard picked > 0 else { return nil }
        return invited > 0 || self == .channel ? .invited : .failed
    }
}

enum GroupCallInvitationOutcome {
    case invited
    case failed
}

struct GroupCallGuests<ID: Hashable> {
    let audience: GroupCallAudience
    let account: ID

    func inCall(_ participants: [ID]) -> Set<ID> {
        Set(audience == .channel ? participants : participants + [account])
    }

    func called(among picked: [ID], isPerson: (ID) -> Bool) -> [ID] {
        picked.filter { $0 != account && isPerson($0) }
    }
}

enum GroupCallInviteLink: String {
    case chat
    case listener
    case speaker
}

struct GroupCallInvitationRights: Equatable {
    var hasPeer = false
    var canAddMembers = false
    var canMakeVoiceChat = false
    var hasAddress = false
    var isSupergroup = false
    var unmutedForAll = false

    var links: [GroupCallInviteLink] {
        guard !hasPeer || hasAddress else { return [.chat] }
        return canMakeVoiceChat && !(isSupergroup && unmutedForAll) ? [.listener, .speaker] : [.listener]
    }

    func copiedLinks(for audience: GroupCallAudience) -> [GroupCallInviteLink] {
        switch audience {
        case .group: hasPeer && (canMakeVoiceChat || canAddMembers) ? links : []
        case .channel: canMakeVoiceChat ? links : []
        case .conference: links
        }
    }
}

enum GroupCallAdmission: Equatable {
    enum Refusal: String {
        case notAllowed
        case restricted
        case notMutualContact
        case limitExceeded
        case tooMuchJoined
        case kicked
        case generic
    }

    case admitted
    case declined
    case refused(Refusal)

    init?(isMember: Bool, mayAdd: Bool) {
        guard isMember || !mayAdd else { return nil }
        self = isMember ? .admitted : .refused(.notAllowed)
    }
}
