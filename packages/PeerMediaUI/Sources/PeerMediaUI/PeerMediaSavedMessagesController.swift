import AppAnalytics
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
    let history = SavedMessagesHistory(context: context, peerId: peerId, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme, analyticsContext: analyticsContext)
    return history.driver.makeScreen("peermedia.savedmessages", search: history.search)
}
