import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import InputDataUI

public func BoostChannelModalController(context: any AccountContextProtocol, peer: Peer, boosts: ChannelBoostStatus, myStatus: MyBoostStatus?, infoOnly: Bool = false, onlyFeatures: Bool = false, source: BoostChannelSource = .basic, presentation: TelegramPresentationTheme = theme) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = BoostLoomLibrary.make(context: context, peer: peer, boosts: boosts, myStatus: myStatus, infoOnly: infoOnly, onlyFeatures: onlyFeatures, source: source, presentation: presentation, environment: environment)
    return LoomScreens.make(.bundled(id: "boosts.overview", bundle: .module), environment: screen.environment, account: context, state: screen.state, libraries: screen.libraries, images: screen.images, meta: screen.meta) as? ModalViewController
}
