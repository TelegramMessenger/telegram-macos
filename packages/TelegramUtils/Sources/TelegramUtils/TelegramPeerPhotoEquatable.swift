import IdentifiedEquatable
import Foundation
import Postbox
import TelegramCore

extension TelegramPeerPhoto : @retroactive ValueEquatable {
    public func isValueEqual(to rhs: TelegramPeerPhoto) -> Bool {
        let lhs = self
        if lhs.date != rhs.date {
            return false
        }
        if !lhs.image.isEqual(to: rhs.image) {
            return false
        }
        if lhs.index != rhs.index {
            return false
        }
        if lhs.messageId != rhs.messageId {
            return false
        }
        if lhs.reference != rhs.reference {
            return false
        }
        if lhs.totalCount != rhs.totalCount {
            return false
        }
        return true
    }
}
