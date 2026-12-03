import AppAnalytics
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext

public func PeerMediaPollsController<Context: AccountContextProtocol>(context: Context, peerId: PeerId, isEmbeddedInProfile: Bool = false, profileTheme: Signal<PeerMediaProfileColors?, NoError> = .single(nil), analyticsContext: AnalyticsContext? = nil) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let polls = PeerMediaPollsLoomLibrary.make(context: context, peerId: peerId, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "peermedia.polls", bundle: .module), environment: environment, account: context, title: " ", libraries: polls.libraries, media: polls.media, mediaMeasure: polls.measure) as? LoomScreenController
}
