import TelegramCore
import TelegramTheme
import Postbox
import SwiftSignalKit

public func peerCanBeSharedInFolder(_ peer: Peer) -> Bool {
    guard peer.isChannel || peer.isSupergroup || peer.isGigagroup || peer.isGroup, (peer as? TelegramChannel)?.flags.contains(.requestToJoin) != true else { return false }
    return peer.addressName != nil || peer.groupAccess.canCreateInviteLink
}
