import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public func ChannelWallpapersController(context: any AccountContextProtocol, peerId: PeerId, isGroup: Bool, boostLevel: Int32, selected: (Bool, TelegramWallpaper?), callback: @escaping (TelegramWallpaper?) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ChannelWallpapersLoomLibrary.make(context: context, peerId: peerId, boostLevel: boostLevel, selected: selected, onComplete: callback)
    return LoomScreens.make(.bundled(id: "channel.wallpapers", bundle: .module), environment: environment, account: context, state: ["isGroup": .bool(isGroup)], libraries: screen.libraries, images: screen.images, onResult: screen.onResult) as? ModalViewController
}
