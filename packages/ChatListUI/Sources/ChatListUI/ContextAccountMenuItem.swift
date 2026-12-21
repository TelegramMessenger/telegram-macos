import Cocoa
import LoomAppKit
import SwiftSignalKit
import TelegramContext
import TelegramUtils

public func makeAccountMenuItem(_ account: AccountWithInfo) -> ContextMenuItem {
    let size = NSMakeSize(18, 18)
    let item = ContextMenuItem(account.peer.displayTitle.prefixWithDots(20), image: NSImage(size: size))
    let photo = PeerPhoto.peer(account.peer, account.peer.smallProfileImage, account.peer.namePeerColor, peerDisplayLetters(account.peer), nil, nil)
    let avatar = peerAvatarImage(account: account.account, photo: photo, displayDimensions: NSMakeSize(size.width * System.backingScale, size.height * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false)
    item.contextObject = (avatar |> deliverOnMainQueue).start(next: { [weak item] image, _ in
        if let image { item?.image = NSImage(cgImage: image, size: size) }
    })
    return item
}
