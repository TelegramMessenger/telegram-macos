import Postbox
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramLinks
import InputDataUI
import LoomCore

public func PassportController(_ context: any AccountContextProtocol, _ peer: Peer, request: inAppSecureIdRequest?, _ form: EncryptedSecureIdForm?) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = PassportLoomLibrary.make(context: context, peer: peer, request: request, form: form)
    return LoomScreens.make(.bundled(id: "passport.main", bundle: .module), environment: environment, account: context, libraries: session.libraries, images: session.images, meta: session.meta)
}
