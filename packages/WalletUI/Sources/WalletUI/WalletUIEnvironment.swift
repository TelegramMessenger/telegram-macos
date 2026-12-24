import Foundation
import LoomCore; import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext

public protocol WalletUIEnvironment: AnyObject {
    var account: (any AccountContextProtocol)? { get }
    var restrictsCollectibleTrading: Bool { get }
    func peerTitle(_ peer: Peer, compact: Bool) -> String
    func openChat(_ peerId: PeerId)
    func openAccountProtection()
    func openPasscodeSettings()
    func openGiftValue(_ gift: StarGift.UniqueGift, shown: @escaping () -> Void) -> Disposable
    func openGiftStore(_ gift: StarGift.Gift)
    func openGift(_ gift: StarGift.UniqueGift)
    func openGiftListing(_ gift: StarGift.UniqueGift)
    func openExternalURL(_ url: String)
    func prepareOnrampNavigation(_ url: String) -> (() -> Void)?
    func presentDismissableAlert(window: PlatformWindow, header: String?, text: String?, ok: String) -> () -> Void
    func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat, useActualDimensions: Bool) -> Signal<ImageDataTransformation, NoError>
    func ownerAvatar(_ peer: Peer, size: NSSize, font: LoomFont) -> Signal<LoomPixelImage?, NoError>
}

public extension WalletUIEnvironment {
    var account: (any AccountContextProtocol)? { nil }
}
