import InputDataUI
import Postbox
import TelegramContext
import TelegramUtils
import TGUIKit

public func CreateChannelController(context: any AccountContextProtocol, requires: CreateChannelRequires = [], onComplete: @escaping (PeerId) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = CreateChannelLoomLibrary.make(context: context, requires: requires)
    return LoomScreens.make(.bundled(id: "channel.create", bundle: .module), environment: environment, account: context, libraries: screen.libraries, images: screen.images, onResult: {
        CreateChannelLoomLibrary.deliverResult($0, onComplete: onComplete)
    })
}
