import AppAnalytics
import InputDataUI
import TelegramContext
import TelegramCore
import TGUIKit

public func RichTextAiComposeController(context: any AccountContextProtocol, analyticsContext: AnalyticsContext? = nil, completion: @escaping (InstantPage) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let compose = RichTextAiComposeLoomLibrary.make(context: context, analyticsContext: analyticsContext, completion: completion)
    return LoomScreens.make(.bundled(id: "chat.rich_editor.ai_compose", bundle: .module), environment: environment, account: context, libraries: compose.libraries, media: compose.media, mediaMeasure: compose.mediaMeasure, modal: compose.modal) as? ModalViewController
}
