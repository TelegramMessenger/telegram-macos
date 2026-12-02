import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TGUIKit

public func selectGroupCallJoiner(context: any AccountContextProtocol, peerId: PeerId, completion: @escaping (PeerId, Date?, Bool) -> Void, canBeScheduled: Bool = false) {
    let combined = combineLatest(queue: .mainQueue(), context.engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: peerId), context.account.postbox.loadedPeerWithId(peerId))
    _ = showModalProgress(signal: combined, for: context.window).start(next: { displayAsList, peer in
        if displayAsList.count > 1 || canBeScheduled {
            if let controller = GroupCallDisplayAsController(context: context, mode: .create, peerId: peerId, list: displayAsList, completion: completion, canBeScheduled: canBeScheduled, isCreator: peer.groupAccess.isCreator) {
                showModal(with: controller, for: context.window)
            }
        } else {
            completion(context.peerId, nil, false)
        }
    })
}
