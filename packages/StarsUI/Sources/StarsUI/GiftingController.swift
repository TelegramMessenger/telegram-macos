import InputDataUI
import Postbox
import TelegramContext
import TelegramCore

public func GiftingController(context: any AccountContextProtocol, peerId: PeerId, isBirthday: Bool, starGiftsContext: ProfileGiftsContext? = nil) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = GiftingLoomLibrary.make(context: context, peerId: peerId, isBirthday: isBirthday, starGiftsContext: starGiftsContext)
    return LoomScreens.make(.bundled(id: "stars.gifting", bundle: .module), environment: environment, account: context, state: ["selfGift": .bool(peerId == context.peerId)], libraries: capabilities.libraries, media: capabilities.media, layers: capabilities.layers, images: capabilities.images, hostTextRegistry: capabilities.hostTextRegistry, hidesInactiveHeaderTitle: true, aboveNativesInScrolls: true) as? LoomModalController
}
