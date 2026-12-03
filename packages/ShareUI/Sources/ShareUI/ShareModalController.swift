import Cocoa
import TGUIKit
import TelegramTheme
import ChatModeTypes
import InputDataUI
import AppAnalytics
import LoomCore

public func ShareModalController(
    _ share: ShareObject,
    presentation: TelegramPresentationTheme? = nil,
    completion: ((Bool) -> Void)? = nil,
    analyticsContext: AnalyticsContext? = nil,
    resultCompletion: ((SharePickerResult) -> Void)? = nil,
    forwardJourney: AnalyticsForwardPickerJourney? = nil,
    shareJourney: AnalyticsShareJourney? = nil
) -> ModalViewController? {
    guard let config = ShareModalLoomLibrary.make(
        share: share,
        presentation: presentation,
        completion: completion,
        analyticsContext: analyticsContext,
        resultCompletion: resultCompletion,
        forwardJourney: forwardJourney,
        shareJourney: shareJourney
    ) else { return nil }
    return LoomScreens.make(
        .bundled(id: "share.modal", bundle: .module),
        environment: config.environment,
        account: share.context as AnyObject,
        buttonTitle: config.buttonTitle,
        state: config.state,
        libraries: config.libraries,
        media: config.media,
        images: config.images,
        modal: config.modal,
        buttonTheme: config.buttonTheme,
        meta: config.meta,
        onClose: config.onClose
    ) as? ModalViewController
}
