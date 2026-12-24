public enum ModerationParticipantRole {
    case creator
    case member
    case administrator(canEdit: Bool, promotedByAccount: Bool)
}

public struct ModerationEligibility {
    public let isChannel: Bool
    public let canBanMembers: Bool
    public let isSelf: Bool
    public let isUserOrBot: Bool

    public init(isChannel: Bool, canBanMembers: Bool, isSelf: Bool, isUserOrBot: Bool) {
        self.isChannel = isChannel
        self.canBanMembers = canBanMembers
        self.isSelf = isSelf
        self.isUserOrBot = isUserOrBot
    }

    public var mayOffer: Bool {
        !isChannel && canBanMembers && !isSelf && isUserOrBot
    }

    public func mayModerate(_ role: ModerationParticipantRole, accountIsCreator: Bool) -> Bool {
        guard mayOffer else { return false }
        switch role {
        case .creator:
            return false
        case .member:
            return true
        case let .administrator(canEdit, promotedByAccount):
            return accountIsCreator || canEdit || promotedByAccount
        }
    }
}

public enum ModerationRightsVerification {
    public static func matches<Flags: OptionSet>(expectedFlags: Flags, expectedUntilDate: Int32, received: (flags: Flags, untilDate: Int32)?, ignoredFlags: Flags, readMessagesFlag: Flags) -> Bool where Flags.Element == Flags {
        let normalizedExpected = expectedFlags.subtracting(ignoredFlags)
        guard let received else { return normalizedExpected.isEmpty }
        let expectedDate = expectedUntilDate == 0 ? Int32.max : expectedUntilDate
        let actualDate = received.untilDate == 0 ? Int32.max : received.untilDate
        if expectedFlags.contains(readMessagesFlag) {
            return received.flags.contains(readMessagesFlag) && actualDate == expectedDate
        }
        return received.flags == normalizedExpected && (normalizedExpected.isEmpty || actualDate == expectedDate)
    }
}
