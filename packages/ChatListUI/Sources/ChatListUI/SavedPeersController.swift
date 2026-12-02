import Foundation
import InputDataUI
import TelegramContext

public func SavedPeersController(context: any AccountContextProtocol, search: SavedPeersMediaSearch) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = SavedPeersLoomLibrary.make(context: context, search: search)
    return LoomScreens.make(.bundled(id: "chatlist.savedpeers", bundle: .module), environment: environment, account: context, title: " ", libraries: screen.libraries, images: screen.images) as? LoomScreenController
}
