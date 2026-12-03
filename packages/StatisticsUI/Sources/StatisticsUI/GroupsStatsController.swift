import AppAnalytics
import InputDataUI
import Postbox
import TelegramContext
import TGUIKit

public func GroupStatsViewController(_ context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let presentation = GroupStatsLoomLibrary.make(context: context, peerId: peerId, analyticsContext: analyticsContext)
    let controller = LoomScreens.make(.bundled(id: "statistics.groups", bundle: .module), environment: environment, account: context, libraries: presentation.libraries, images: presentation.images)
    controller?.analyticsContext = presentation.analyticsContext
    return controller
}
