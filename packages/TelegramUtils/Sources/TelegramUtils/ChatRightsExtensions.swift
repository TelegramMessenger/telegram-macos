import Foundation
import Strings
import TelegramCore

public extension ChannelParticipant {
    fileprivate var invitedAtSortKey: Int32 {
        if case let .member(_, invitedAt, _, _, _, _) = self { return invitedAt }
        return .min
    }
}

extension RenderedChannelParticipant: @retroactive ValueComparable {
    public func isValueLess(than rhs: RenderedChannelParticipant) -> Bool {
        participant.invitedAtSortKey < rhs.participant.invitedAtSortKey
    }
}
