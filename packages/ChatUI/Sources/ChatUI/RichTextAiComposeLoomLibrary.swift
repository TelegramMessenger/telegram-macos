import AppAnalytics
import Cocoa
import InputDataUI
import InstantPageUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public enum RichTextAiComposeLoomLibrary {
    public struct Screen {
        let session: Session
        public let libraries: LoomLibraries
        public let media: LoomNativeControlFactory
        public let mediaMeasure: LoomNativeControlMeasure
        public let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    }

    static let previewPrefix = "richTextCompose.preview:"

    final class Session {
        weak var context: (any AccountContextProtocol)?
        let origin: AnalyticsContext
        let completion: (InstantPage) -> Void
        var page: (id: Int, value: InstantPage)?
        private var cached: (id: Int, width: CGFloat, theme: ObjectIdentifier, layout: InstantPageV2Layout, pageTheme: InstantPageTheme)?

        init(context: any AccountContextProtocol, inherited: AnalyticsContext?, completion: @escaping (InstantPage) -> Void) {
            self.context = context
            self.completion = completion
            origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        }

        func currentContext(_ context: any AccountContextProtocol) -> AnalyticsContext {
            Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        }

        func layout(id: Int, width: CGFloat) -> (layout: InstantPageV2Layout, theme: InstantPageTheme, height: CGFloat)? {
            guard let page, page.id == id else { return nil }
            let width = max(40, width)
            let key = ObjectIdentifier(theme)
            let current: (layout: InstantPageV2Layout, theme: InstantPageTheme)
            if let cached, cached.id == id, cached.width == width, cached.theme == key {
                current = (cached.layout, cached.pageTheme)
            } else {
                let pageTheme = ChatInstantPageTheme.buildInstantPageTheme(for: theme, isIncoming: true, isBubbled: false)
                let layout = layoutInstantPageV2(webpage: RichTextAiComposeLoomLibrary.webpage(page.value), instantPage: page.value, boundingWidth: width, horizontalInset: 0, theme: pageTheme)
                cached = (id, width, key, layout, pageTheme)
                current = (layout, pageTheme)
            }
            let height = current.layout.items.map { $0.frame.maxY }.max() ?? current.layout.contentSize.height
            return (current.layout, current.theme, height)
        }
    }

    public static func make(context: any AccountContextProtocol, analyticsContext: AnalyticsContext?, completion: @escaping (InstantPage) -> Void) -> Screen {
        let session = Session(context: context, inherited: analyticsContext, completion: completion)
        return Screen(session: session, libraries: libraries(session), media: { element, _ in
            guard let id = previewId(element) else { return nil }
            return RichTextAiComposePreview(session: session, id: id)
        }, mediaMeasure: { element, width in
            guard let id = previewId(element), let layout = session.layout(id: id, width: width) else { return nil }
            return CGSize(width: width, height: ceil(layout.height))
        }, modal: { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.analyticsContext = session.origin
            modal.analyticsContext = session.origin
            return modal
        })
    }

    static func libraries(_ session: Session) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.richTextCompose])
        libraries.implementSource("richTextCompose.generation") { args, _, update in
            guard let context = session.context else { return {} }
            if args[1].isTruthy { session.origin.scope?.exclude() }
            guard case let .record(request) = args[0], let id = request["id"]?.asInt, let prompt = request["prompt"]?.asString else { return {} }
            let ancestry = session.currentContext(context)
            let presentation = ancestry.beginPresentation()
            defer { presentation.end() }
            session.page = nil
            let requestSignal = context.engine.messages.composeRichMessageWithAI(instantPage: nil, customPrompt: prompt)
            var receivedPage = false
            let disposable = ancestry.preservingPresentation(requestSignal |> take(1) |> deliverOnMainQueue).start(next: { page in
                receivedPage = true
                session.page = (id, page)
                update(.record(["id": .int(id), "error": .string("")]))
            }, error: { error in
                let code: String
                switch error {
                case .limitExceeded: code = "limitExceeded"
                case .textIsEmpty: code = "textIsEmpty"
                case .textTooLong: code = "textTooLong"
                default: code = "unknown"
                }
                update(.record(["id": .int(id), "error": .string(code)]))
            }, completed: {
                if !receivedPage {
                    update(.record(["id": .int(id), "error": .string("unknown")]))
                }
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("richTextCompose.insert") { args, _ in
            guard let page = session.page, args.first?.asInt == page.id, let context = session.context else { return }
            session.page = nil
            let presentation = session.currentContext(context).beginPresentation()
            defer { presentation.end() }
            session.completion(page.value)
        }
        return libraries
    }

    private static func previewId(_ element: Element) -> Int? {
        let name = element.style.image
        guard name.hasPrefix(previewPrefix) else { return nil }
        return Int(name.dropFirst(previewPrefix.count))
    }

    static func webpage(_ page: InstantPage) -> TelegramMediaWebpage {
        TelegramMediaWebpage(
            webpageId: MediaId(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: "", displayUrl: "", hash: 0, type: nil,
                websiteName: nil, title: nil, text: nil,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                image: nil, file: nil, story: nil, attributes: [],
                instantPage: page
            ))
        )
    }
}

private final class RichTextAiComposePreview: LoomNativeControl {
    private let container: RichTextAiComposePreviewView

    var view: NSView { container }

    init(session: RichTextAiComposeLoomLibrary.Session, id: Int) {
        container = RichTextAiComposePreviewView(session: session, id: id)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.needsLayout = true
    }
}

private final class RichTextAiComposePreviewView: View {
    private let session: RichTextAiComposeLoomLibrary.Session
    private let id: Int
    private let rich = InstantPageV2View(frame: .zero)
    private var applied: (width: CGFloat, theme: ObjectIdentifier)?

    init(session: RichTextAiComposeLoomLibrary.Session, id: Int) {
        self.session = session
        self.id = id
        super.init(frame: .zero)
        rich.context = session.context
        addSubview(rich)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard frame.width > 0, let current = session.layout(id: id, width: frame.width) else { return }
        let key = (width: frame.width, theme: ObjectIdentifier(theme))
        if applied?.width != key.width || applied?.theme != key.theme {
            applied = key
            rich.update(layout: current.layout, theme: current.theme)
        }
        rich.frame = NSMakeRect(0, 0, max(40, frame.width), current.height)
    }
}
