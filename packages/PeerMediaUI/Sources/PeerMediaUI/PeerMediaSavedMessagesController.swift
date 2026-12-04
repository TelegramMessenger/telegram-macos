import AppAnalytics
import ChatUI
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext

public func PeerMediaSavedMessagesController<Context: AccountContextProtocol>(
    context: Context,
    peerId: PeerId,
    isEmbeddedInProfile: Bool = false,
    profileTheme: Signal<PeerMediaProfileColors?, NoError> = .single(nil),
    analyticsContext: AnalyticsContext? = nil
) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let feature = PeerMediaSavedMessagesLoomLibrary.make(context: context, peerId: peerId, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "peermedia.savedmessages", bundle: LoomChatRows.loomBundle), environment: environment, account: context, title: " ", libraries: feature.libraries, media: feature.media, mediaMeasure: feature.measure, hostTextRegistry: feature.hostTextRegistry) as? LoomScreenController
}
