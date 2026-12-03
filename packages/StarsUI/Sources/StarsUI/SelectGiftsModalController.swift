import Cocoa
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public func SelectGiftsModalController(context: any AccountContextProtocol, collectionId: Int32, peerId: PeerId, callback: @escaping ([ProfileGiftsContext.State.StarGift], [ProfileGiftsContext.State.StarGift]) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = SelectGiftsLoomLibrary.make(context: context, collectionId: collectionId, peerId: peerId, callback: callback)
    return LoomScreens.make(.bundled(id: "stars.select_gifts", bundle: .module), environment: environment, account: context, libraries: session.libraries, layers: session.layers, images: session.images) as? ModalViewController
}
