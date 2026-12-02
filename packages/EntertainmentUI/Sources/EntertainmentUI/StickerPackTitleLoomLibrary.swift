import Cocoa
import TGUIKit
import AppAnalytics
import InputDataUI
import TelegramContext
import LoomCore
import LoomTelegram

enum StickerPackTitleLoomLibrary {
    private final class Session {
        let journey: AnalyticsStickerJourney?
        let presentation: AnalyticsPresentation
        var resolved = false

        init(journey: AnalyticsStickerJourney?, presentation: AnalyticsPresentation) {
            self.journey = journey
            self.presentation = presentation
        }

        deinit {
            if !resolved {
                journey?.endInteraction()
            }
            presentation.end()
        }
    }

    static func make(analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney?) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let session = Session(journey: journey, presentation: analyticsContext.beginPresentation())
        libraries.implementAction("stickerPack.titleBlocked") { _, _ in
            session.journey?.blocked(.emptyName)
        }
        libraries.implementAction("stickerPack.titleAccepted") { _, _ in
            session.resolved = true
            session.journey?.nameAccepted()
        }
        libraries.implementAction("stickerPack.titleCancelled") { _, _ in
            session.resolved = true
            session.journey?.cancelNaming()
        }
        return libraries
    }

    static func makeModal(analyticsContext: AnalyticsContext) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController {
        return { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.analyticsContext = analyticsContext
            modal.analyticsContext = analyticsContext
            return modal
        }
    }
}
