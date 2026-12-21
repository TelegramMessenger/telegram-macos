import AppAnalytics
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func AiStylePreviewModalController(context: any AccountContextProtocol, slug: String, info: StylePreviewInfo, analyticsContext: AnalyticsContext? = nil) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let origin = TranslateAnalytics.capture(context, inherited: analyticsContext)
    return LoomScreens.make(
        .bundled(id: "translate.ai_style_preview", bundle: .module), environment: environment, account: context, title: " ", state: [
            "slug": .string(slug), "styleTitle": info.title.map(Value.string) ?? .null, "description": info.description.map(Value.string) ?? .null,
            "emojiFileIds": .list(info.emojiFileIds.map { $0.map { .int(Int($0)) } ?? .null }),
            "author": info.authorUsername.map(Value.string) ?? .null,
        ], modal: origin.makeFeatureModal
    ) as? LoomScreenModal
}

public struct StylePreviewInfo: Equatable { let title, description: String?, emojiFileIds: [Int64?], authorUsername: String? }

public func fetchAiStylePreviewInfo(context: any AccountContextProtocol, slug: String, analyticsContext: AnalyticsContext? = nil) -> Signal<StylePreviewInfo?, NoError> {
    let origin = TranslateAnalytics.capture(context, inherited: analyticsContext)
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let url = context.meUrlPrefix + "addstyle/\(slug)"
    let signal = webpagePreview(account: context.account, urls: [url]) |> filter { result in
        if case .result = result { return true }
        return false
    } |> take(1) |> map { result -> StylePreviewInfo? in
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard case let .result(resolved) = result, let resolved, case let .Loaded(content) = resolved.webpage.content else { return nil }
        let emojiFileIds = content.attributes.reduce(into: [Int64?]()) { ids, attribute in
            if case let .aiTextStyle(style) = attribute { ids.append(style.emojiFileId) }
        }
        return StylePreviewInfo(title: content.title, description: content.text, emojiFileIds: emojiFileIds, authorUsername: content.author)
    }
    return origin.preservingPresentation(signal)
}
