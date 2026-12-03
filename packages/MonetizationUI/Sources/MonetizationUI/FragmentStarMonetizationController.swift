import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public func FragmentStarMonetizationController(context: any AccountContextProtocol, peerId: PeerId, revenueContext: StarsRevenueStatsContext?) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let capabilities = FragmentStarMonetizationLoomLibrary.make(context: context, peerId: peerId, revenueContext: revenueContext)
    return LoomScreens.make(.bundled(id: "monetization.stars", bundle: .module), environment: environment, account: context, libraries: capabilities.libraries, layers: capabilities.layers, images: capabilities.images)
}
