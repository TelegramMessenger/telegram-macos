import AppAnalytics
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func fetchAiStylePreviewInfo(context: any AccountContextProtocol, slug: String, analyticsContext: AnalyticsContext? = nil) -> Signal<[String: Value]?, NoError> {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let url = context.meUrlPrefix + "addstyle/\(slug)"
    let signal = webpagePreview(account: context.account, urls: [url]) |> filter { result in
        if case .result = result { return true }
        return false
    } |> take(1) |> map { result -> [String: Value]? in
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard case let .result(resolved) = result, let resolved, case let .Loaded(content) = resolved.webpage.content else { return nil }
        let emojiFileIds = content.attributes.reduce(into: [Int64?]()) { ids, attribute in
            if case let .aiTextStyle(style) = attribute { ids.append(style.emojiFileId) }
        }
        return ["slug": .string(slug), "styleTitle": content.title.map(Value.string) ?? .null, "description": content.text.map(Value.string) ?? .null,
                "emojiFileIds": .list(emojiFileIds.map { $0.map { .int(Int($0)) } ?? .null }), "author": content.author.map(Value.string) ?? .null]
    }
    return origin.preservingPresentation(signal)
}
