import AppAnalytics
import Cocoa
import InputDataUI
import TGUIKit
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia

public struct StylePreviewInfo: Equatable {
    var title: String
    var description: String
    var emojiFileId: Int64?
    var authorUsername: String?
}

public func fetchAiStylePreviewInfo(context: any AccountContextProtocol, slug: String, analyticsContext: AnalyticsContext? = nil) -> Signal<StylePreviewInfo?, NoError> {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    let url = context.meUrlPrefix + "addstyle/\(slug)"
    let signal = webpagePreview(account: context.account, urls: [url])
    |> filter { result in
        if case .result = result { return true }
        return false
    }
    |> take(1)
    |> map { result -> StylePreviewInfo? in
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard case let .result(resolved) = result, let resolved else {
            return nil
        }
        guard case let .Loaded(content) = resolved.webpage.content else {
            return nil
        }
        var info = StylePreviewInfo(
            title: content.title ?? slug,
            description: content.text ?? "",
            emojiFileId: nil,
            authorUsername: content.author
        )
        for attr in content.attributes {
            if case let .aiTextStyle(styleAttr) = attr {
                info.emojiFileId = styleAttr.emojiFileId
                break
            }
        }
        return info
    }
    return origin.preservingPresentation(signal)
}

public enum AiStylePreviewLoomLibrary {
    private struct Preview {
        weak var context: (any AccountContextProtocol)?
        let slug: String
        let analyticsContext: AnalyticsContext

        func origin(for context: any AccountContextProtocol) -> AnalyticsContext {
            Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        }
    }

    static func make(context: any AccountContextProtocol, slug: String, analyticsContext: AnalyticsContext?) -> (libraries: LoomLibraries, modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController) {
        let libraries = LoomLibraries([LoomTelegramLibraries.aiStylePreview])
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        implement(libraries, preview: Preview(context: context, slug: slug, analyticsContext: origin))
        return (libraries, { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.analyticsContext = origin
            modal.analyticsContext = origin
            return modal
        })
    }

    private static func implement(_ libraries: LoomLibraries, preview: Preview) {
        libraries.implementSource("aiStylePreview.status") { _, _, update in
            guard let context = preview.context else { return {} }
            let origin = preview.origin(for: context)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let limit: Int32 = context.appConfiguration.getGeneralValue("aicompose_tone_examples_num", orElse: 3)
            update(.record(["limit": .int(Int(limit)), "installed": .bool(false)]))

            let signal = context.engine.messages.composeAIMessageStyles() |> take(1) |> deliverOnMainQueue
            let disposable = origin.preservingPresentation(signal).start(next: { styles in
                let installed = styles.contains { style in
                    if case let .custom(custom) = style.content {
                        return custom.slug == preview.slug
                    }
                    return false
                }
                update(.record(["limit": .int(Int(limit)), "installed": .bool(installed)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("aiStylePreview.example") { args, _, update in
            guard let context = preview.context,
                  let index = args.first?.asInt, index >= 0, let number = Int32(exactly: index) else { return {} }
            let origin = preview.origin(for: context)
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let signal = context.engine.messages.getAIComposeToneExample(slug: preview.slug, num: number) |> take(1) |> deliverOnMainQueue
            let disposable = origin.preservingPresentation(signal).start(next: { example in
                let value: Value = example.map { .record(["before": .string($0.from.text), "after": .string($0.to.text)]) } ?? .null
                update(.record(["index": .int(index), "example": value]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("aiStylePreview.openAuthor") { args, _ in
            guard let context = preview.context else { return }
            TranslateAppActions.followResolvedName(args[0].text, args[1].text, context, analyticsContext: preview.origin(for: context))
        }
    }
}
