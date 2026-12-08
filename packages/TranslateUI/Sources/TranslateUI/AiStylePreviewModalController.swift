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
            "slug": .string(slug),
            "styleTitle": info.title.map(Value.string) ?? .null,
            "description": info.description.map(Value.string) ?? .null,
            "emojiFileIds": .list(info.emojiFileIds.map { $0.map { .int(Int($0)) } ?? .null }),
            "author": info.authorUsername.map(Value.string) ?? .null,
        ],
        libraries: screen.libraries,
        modal: screen.modal
    ) as? LoomModalController
}
