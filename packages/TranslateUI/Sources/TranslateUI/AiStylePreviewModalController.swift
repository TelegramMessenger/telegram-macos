import AppAnalytics
import InputDataUI
import LoomCore
import TelegramContext

public func AiStylePreviewModalController(context: any AccountContextProtocol, slug: String, info: StylePreviewInfo, analyticsContext: AnalyticsContext? = nil) -> LoomModalController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = AiStylePreviewLoomLibrary.make(context: context, slug: slug, analyticsContext: analyticsContext)
    return LoomScreens.make(
        .bundled(id: "translate.ai_style_preview", bundle: .module),
        environment: environment,
        account: context,
        title: " ",
        state: [
            "styleTitle": .string(info.title),
            "description": .string(info.description),
            "emojiId": info.emojiFileId.map { .string(String($0)) } ?? .null,
            "author": .string(info.authorUsername ?? ""),
        ],
        libraries: screen.libraries,
        modal: screen.modal
    ) as? LoomModalController
}
