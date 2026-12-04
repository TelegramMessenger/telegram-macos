import IdentifiedEquatable
import Foundation
import Postbox

extension Message : @retroactive ValueEquatable {
    public func isValueEqual(to rhs: Message) -> Bool {
        let lhs = self
        return isEqualMessages(lhs, rhs)
    }
}
