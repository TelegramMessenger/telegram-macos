import AudioPlayerCore
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext

public func audioPlayerListLoomController(context: any AccountContextProtocol, player: APController?, source: AudioPlayerListSource, messageFilter: ((Message) -> Bool)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let playlist = AudioPlayerListLoomLibrary.make(context: context, player: player, source: source, messageFilter: messageFilter)
    return LoomScreens.make(.bundled(id: playlist.document, bundle: .module), environment: environment, account: context, state: playlist.state, libraries: playlist.libraries, layers: playlist.layers, images: playlist.images) as? ModalViewController
}
