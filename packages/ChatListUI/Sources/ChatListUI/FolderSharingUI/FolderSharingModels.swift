import TelegramCore
import TelegramTheme
import SwiftSignalKit

public func peerCanBeSharedInFolder(_ peer: EnginePeer) -> Bool {
    let peer = peer._asPeer()
    guard peer.isChannel || peer.isSupergroup || peer.isGigagroup || peer.isGroup, (peer as? TelegramChannel)?.flags.contains(.requestToJoin) != true else { return false }
    return peer.addressName != nil || peer.groupAccess.canCreateInviteLink
}
