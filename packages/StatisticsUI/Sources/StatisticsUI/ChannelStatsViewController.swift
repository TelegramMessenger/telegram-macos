import AppAnalytics
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext

public func ChannelStatsViewController(_ context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = ChannelStatsLoomLibrary.make(context: context, peerId: peerId, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "channel.statistics", bundle: .module), environment: environment, account: context, libraries: screen.libraries, images: screen.images)
}
