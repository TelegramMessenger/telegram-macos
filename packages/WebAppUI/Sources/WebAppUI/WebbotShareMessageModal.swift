import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public enum WebbotShareMessageStatus {
    case success
    case failed
}

public func WebbotShareMessageModal(context: any AccountContextProtocol, bot: EnginePeer, preparedMessage: PreparedInlineMessage, window: Window, analyticsContext: AnalyticsContext? = nil, analyticsJourney: AnalyticsPreparedShareJourney? = nil, callback: @escaping (WebbotShareMessageStatus) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let share = WebbotShareMessageModalLoomLibrary.make(context: context, bot: bot, preparedMessage: preparedMessage, window: window, analyticsContext: analyticsContext, analyticsJourney: analyticsJourney, callback: callback)
    return LoomScreens.make(.bundled(id: "webapp.sharemessage", bundle: .module), environment: environment, account: context, libraries: share.libraries, media: share.media, mediaMeasure: share.mediaMeasure, modal: share.modal, onResult: share.onResult) as? ModalViewController
}
