import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import Localization
import TelegramUtils

final class PeerInfoLinkedPeerItem: PeerInfoRowItem {
    let peer: Peer
    let photoSize = NSMakeSize(36, 36)

    init(_ initialSize: NSSize, stableId: AnyHashable, peer: Peer, viewType: PeerInfoViewType, action: @escaping () -> Void) {
        self.peer = peer
        super.init(initialSize, height: 50, stableId: stableId, type: .next, viewType: viewType, action: action, inset: NSEdgeInsets(left: 20, right: 20))
    }

    var textInset: CGFloat {
        return photoSize.width + min(10, viewType.innerInset.left)
    }

    override var accessibilityLabel: String? {
        let title = peer.displayTitle
        if peer.isScam {
            return title + ", " + L.voiceOver.commonScam
        }
        if peer.isFake {
            return title + ", " + L.voiceOver.commonFake
        }
        if peer.isVerified || peer.verificationIconFileId != nil {
            return title + ", " + L.voiceOver.commonVerified
        }
        return title
    }
}
