import Foundation
import Postbox

func slowModePendingIds<S: Sequence>(_ unsentIds: S, peerId: PeerId) -> [MessageId] where S.Element == MessageId {
    return unsentIds.filter { $0.peerId == peerId }.sorted()
}
