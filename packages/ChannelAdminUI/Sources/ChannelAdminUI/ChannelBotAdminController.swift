import TGUIKit
import Postbox
import TelegramContext
import InputDataUI

public func ChannelBotAdminController(context: any AccountContextProtocol, peer: Peer, admin: Peer, rights: String? = nil, callback: @escaping (PeerId) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = ChannelBotAdminLoomLibrary.make(context: context, peer: peer, admin: admin, rights: rights)
    return LoomScreens.make(.bundled(id: "channel.addbot", bundle: .module), environment: environment, account: context,
                            libraries: capabilities.libraries, images: capabilities.images, onResult: { value in
        if let id = value.asString.flatMap(Int64.init) {
            callback(PeerId(id))
        }
    }) as? ModalViewController
}
