import Cocoa
import MapKit
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LocationUI
import AppAnalytics

func installLocationUIHooks() {
    let confirmSend: (any LocationChatInteraction, AnalyticsContext, @escaping () -> Void) -> Void = { interaction, analyticsContext, invoke in
        let accountContext = interaction.locationContext
        let getAnalyticsContext = {
            Analytics.shared.captureContext(engine: accountContext.engine, peerId: interaction.locationPeerId, inherited: analyticsContext)
        }
        let analyticsPresentation = getAnalyticsContext().beginPresentation()
        defer { analyticsPresentation.end() }
        guard let chatInteraction = interaction as? ChatInteraction else {
            invoke()
            return
        }
        confirmChatPaidMessages(chatInteraction, count: 1, analyticsContext: getAnalyticsContext(), invoke: invoke)
    }
    var hooks = LocationHooks(confirmSend: { interaction, invoke in
        confirmSend(interaction, Analytics.shared.unresolvedContext(), invoke)
    })
    hooks.confirmSendWithContext = confirmSend
    installLocationHooks(hooks)
}

