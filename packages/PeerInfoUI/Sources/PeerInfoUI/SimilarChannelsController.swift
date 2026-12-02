import AppAnalytics
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

func SimilarChannelsController(
    context: any AccountContextProtocol,
    peerId: PeerId,
    recommendedChannels: RecommendedChannels?,
    profileTheme: Signal<PeerInfoRowTheme?, NoError> = .single(nil),
    analyticsContext: AnalyticsContext? = nil,
    transparent: Bool = false
) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = SimilarChannelsLoomLibrary.make(context: context, environment: environment, peerId: peerId, recommendedChannels: recommendedChannels, profileTheme: profileTheme, analyticsContext: analyticsContext)
    return LoomScreens.make(
        .bundled(id: "channel.similar", bundle: .module),
        environment: screen.environment,
        account: context,
        state: ["transparent": .bool(transparent)],
        libraries: screen.libraries,
        images: screen.images
    )
}
