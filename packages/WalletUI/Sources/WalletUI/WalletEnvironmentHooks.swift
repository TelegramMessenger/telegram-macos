import CoreGraphics
import Postbox
import SwiftSignalKit
import TelegramCore
import LoomAppKit

public struct WalletEnvironmentHooks {
    let restrictsCollectibleTrading: () -> Bool
    let openChat: (PeerId) -> Void
    let openGift: (StarGift.UniqueGift) -> Void
    let openGiftListing: (StarGift.UniqueGift) -> Void
    let prepareOnrampNavigation: (String) -> (() -> Void)?
    let webFilePhoto: (Account, TelegramMediaWebFile, CGFloat, Bool) -> Signal<ImageDataTransformation, NoError>

    public init(
        restrictsCollectibleTrading: @escaping () -> Bool,
        openChat: @escaping (PeerId) -> Void,
        openGift: @escaping (StarGift.UniqueGift) -> Void,
        openGiftListing: @escaping (StarGift.UniqueGift) -> Void,
        prepareOnrampNavigation: @escaping (String) -> (() -> Void)?,
        webFilePhoto: @escaping (Account, TelegramMediaWebFile, CGFloat, Bool) -> Signal<ImageDataTransformation, NoError> = { _, _, _, _ in .complete() }
    ) {
        self.restrictsCollectibleTrading = restrictsCollectibleTrading
        self.openChat = openChat
        self.openGift = openGift
        self.openGiftListing = openGiftListing
        self.prepareOnrampNavigation = prepareOnrampNavigation
        self.webFilePhoto = webFilePhoto
    }
}
