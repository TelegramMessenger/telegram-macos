import TGUIKit
import AppAnalytics
import TelegramContext
import InputDataUI
import LoomCore

func StickerPackTitleController(context: any AccountContextProtocol, title: String, renaming: Bool, value: String, analyticsContext: AnalyticsContext, journey: AnalyticsStickerJourney? = nil, apply: @escaping (String) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "stickers.packtitle", bundle: .module), environment: environment, account: context, title: title, state: ["name": .string(value), "renaming": .bool(renaming)], libraries: StickerPackTitleLoomLibrary.make(analyticsContext: analyticsContext, journey: journey), modal: StickerPackTitleLoomLibrary.makeModal(analyticsContext: analyticsContext), onResult: { result in
        if let name = result.asString {
            apply(name)
        }
    }) as? ModalViewController
}
