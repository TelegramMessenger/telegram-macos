import IdentifiedEquatable
import Foundation
import TelegramCore

extension RequestWebViewResult : @retroactive ValueEquatable {
    public func isValueEqual(to rhs: RequestWebViewResult) -> Bool {
        let lhs = self
        return lhs.queryId == rhs.queryId  && lhs.flags == rhs.flags && lhs.url == rhs.url
    }
}
