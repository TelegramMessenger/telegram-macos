import TelegramCore
import TelegramTheme
import Postbox
import SwiftSignalKit

extension ChatListFilter {
    var title: String { if case let .filter(_, title, _, _) = self { title.text } else { L.chatList.filterAllChats } }
    var entities: [MessageTextEntity] { if case let .filter(_, title, _, _) = self { title.entities } else { [] } }
    var folderSharingId: Int32 { if case let .filter(id, _, _, _) = self { id } else { -1 } }
}

public func peerCanBeSharedInFolder(_ peer: Peer) -> Bool {
    guard peer.isChannel || peer.isSupergroup || peer.isGigagroup || peer.isGroup, (peer as? TelegramChannel)?.flags.contains(.requestToJoin) != true else { return false }
    return peer.addressName != nil || peer.groupAccess.canCreateInviteLink
}
