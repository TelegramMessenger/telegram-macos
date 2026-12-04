import LoomCore
import LoomTelegram
import SwiftSignalKit

public struct AiStylePreviewFixture {
    private let slug: String
    private let context: PreviewContext

    public init(slug: String = "concise", title: String? = nil, description: String? = nil, author: String? = nil,
                emojiFileIds: [Int64?] = [], limit: Double? = nil, styleSlugs: [String?]? = [],
                examples: [(String, String)?] = []) {
        self.slug = slug
        context = PreviewContext(
            appConfiguration: AppConfiguration(data: limit.map { ["aicompose_tone_examples_num": $0] }),
            engine: PreviewEngine(messages: PreviewMessages(styleSlugs: styleSlugs, examples: examples)),
            account: PreviewContent(title: title, text: description, author: author,
                                    attributes: [.other] + emojiFileIds.map { .aiTextStyle(.init(emojiFileId: $0)) })
        )
    }

    public func initialState() -> [String: Value] {
        var info: StylePreviewInfo?
        let request = fetchAiStylePreviewInfo(context: context, slug: slug).start(next: { info = $0 })
        request.dispose()
        guard let info else { preconditionFailure("Expected a loaded style preview") }
        return previewState(info: info, slug: slug)
    }

    public func library() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.aiStylePreview])
        AiStylePreviewLoomLibrary.implement(libraries, preview: .init(context: context, slug: slug, analyticsContext: AnalyticsContext()))
        return libraries
    }
}

public struct AppConfiguration {
    let data: [String: Double]?
}

public protocol AccountContextProtocol: AnyObject {
    var engine: PreviewEngine { get }
    var account: PreviewContent { get }
    var appConfiguration: AppConfiguration { get }
    var peerId: Int { get }
    var meUrlPrefix: String { get }
}

private final class PreviewContext: AccountContextProtocol {
    let appConfiguration: AppConfiguration
    let engine: PreviewEngine
    let account: PreviewContent
    let peerId = 1
    let meUrlPrefix = "https://t.me/"

    init(appConfiguration: AppConfiguration, engine: PreviewEngine, account: PreviewContent) {
        self.appConfiguration = appConfiguration
        self.engine = engine
        self.account = account
    }
}

public struct PreviewEngine {
    let messages: PreviewMessages
}

struct PreviewMessages {
    let styleSlugs: [String?]?
    let examples: [(String, String)?]

    func composeAIMessageStyles() -> Signal<[CloudStyle], NoError> {
        guard let styleSlugs else { return .never() }
        return .single(styleSlugs.map { CloudStyle(content: $0.map { .custom(.init(slug: $0)) } ?? .standard) })
    }

    func getAIComposeToneExample(slug: String, num: Int32) -> Signal<PreviewExample?, NoError> {
        let index = Int(num)
        guard examples.indices.contains(index) else { return .never() }
        return .single(examples[index].map { PreviewExample(from: .init(text: $0.0), to: .init(text: $0.1)) })
    }
}

struct CloudStyle {
    struct Custom { let slug: String }
    enum Content { case standard, custom(Custom) }
    let content: Content
}

struct PreviewExample {
    struct Text { let text: String }
    let from: Text
    let to: Text
}

public struct PreviewContent {
    struct TextStyle { let emojiFileId: Int64? }
    enum Attribute { case other, aiTextStyle(TextStyle) }
    let title: String?
    let text: String?
    let author: String?
    let attributes: [Attribute]
}

struct PreviewWebpage {
    enum Content { case Loaded(PreviewContent) }
    let content: Content
}

enum PreviewResult {
    struct Resolved { let webpage: PreviewWebpage }
    case result(Resolved?)
}

func webpagePreview(account: PreviewContent, urls: [String]) -> Signal<PreviewResult, NoError> {
    .single(.result(.init(webpage: .init(content: .Loaded(account)))))
}

public struct AnalyticsContext {
    func beginPresentation() -> Presentation { Presentation() }
    func preservingPresentation<T>(_ signal: Signal<T, NoError>) -> Signal<T, NoError> { signal }
}

struct Presentation {
    func end() {}
}

struct Analytics {
    static let shared = Analytics()
    func unresolvedContext() -> AnalyticsContext { AnalyticsContext() }
    func captureContext(engine: PreviewEngine, peerId: Int, inherited: AnalyticsContext) -> AnalyticsContext { inherited }
}

enum TranslateAppActions {
    static func followResolvedName(_ handle: String, _ username: String, _ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {}
}
