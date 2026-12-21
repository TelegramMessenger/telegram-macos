import Cocoa
import ChatInputPanel
import TelegramCore
import Postbox
import InputDataUI
import Localization
import LoomCore
import LoomUI
import RichTextEditorCore
import RichTextEditorViews
import InstantPageRendering
import TelegramTheme

enum ChatRichDraftPreviewDefaults {
    static let maximumHeight: CGFloat = 180
}

final class ChatReadOnlyRichDraftMount: ChatInputRichDraftPreview {
    private final class NativeLeaf: LoomNativeControl {
        let view: NSView

        init(_ view: NSView) {
            self.view = view
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private static let source = LoomScreenSource.bundled(id: "chat.input.rich-draft.readonly", bundle: .module)
    let screen: LoomEmbeddedScreen
    private let document: LoomEmbeddedScreen
    private let scrollView: NSScrollView
    private let pageView: ArticlePreview
    private var page: InstantPage?
    private var presentationTheme = theme
    private weak var chatInteraction: ChatInteraction?
    private var publishedViewport: Value = .null

    var maxContentHeight: CGFloat = ChatRichDraftPreviewDefaults.maximumHeight
    var richDraftVInset: CGFloat { CGFloat(screen.view.runtime.value(of: "verticalInset")?.asDouble ?? 0) }
    var onSend: (() -> Void)?
    var onEditorHeightChange: (() -> Void)?
    var onEditorContentChange: (() -> Void)?
    var editorResponder: NSResponder? { nil }
    var isInlineEditing: Bool { false }

    init?() {
        let environment = InputDataUIHooks.shared.loomEnvironment(theme) ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { translate(key: $0, []) })
        }
        guard let pageView = ArticlePreview() else { return nil }
        pageView.view.allowsHitTest = { _ in false }
        let passivePage = NativeLeaf(pageView.view)
        guard let document = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero,
                                                state: ["isPageDocument": .bool(true)], media: { element, _ in
            element.style.image == "chat.rich-draft.readonly.page" ? passivePage : nil
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else { return nil }

        let scrollView = NSScrollView(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = document.view
        document.view.usesAppKitAccessibility = true
        document.view.claimsHitBeforeSubviews = { _ in true }
        document.view.onHostScrollWheel = { [weak scrollView] event in
            guard let scrollView else { return false }
            scrollView.scrollWheel(with: event)
            return true
        }

        let viewport = NativeLeaf(scrollView)
        guard let screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero, media: { element, _ in
            element.style.image == "chat.rich-draft.readonly.scroll" ? viewport : nil
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else { return nil }
        screen.view.usesAppKitAccessibility = true

        self.screen = screen
        self.document = document
        self.scrollView = scrollView
        self.pageView = pageView
        screen.view.updateNow()
    }

    func currentOutgoing() -> [RichTextOutgoingBlock]? { nil }
    func currentMedia() -> [String: Media] { [:] }
    func reseedEditorOnNextUpdate() {}
    func undoInline() {}
    func redoInline() {}

    func relayout(width: CGFloat) -> CGFloat {
        guard let page else { return 0 }
        return update(instantPage: page, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
    }

    private func makeMediaConfig(_ chatInteraction: ChatInteraction, _ presentationTheme: TelegramPresentationTheme) -> (Media, CGSize, Int, Bool) -> (parent: Message, parameters: ChatMediaLayoutParameters)? {
        return { [weak chatInteraction] media, size, _, _ in
            guard let interaction = chatInteraction else { return nil }
            let context = interaction.interactionContext
            let parent = Message(stableId: 0, stableVersion: 0,
                                 id: MessageId(peerId: interaction.peerId, namespace: Namespaces.Message.Local, id: 0),
                                 globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil,
                                 timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                                 forwardInfo: nil, author: nil, text: "", attributes: [], media: [media],
                                 peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                                 associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: presentationTheme)
            if let map = media as? TelegramMediaMap {
                let resource = ChatLoomDrawnRichText.mapSnapshot(map, size: size)
                let parameters = ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: presentation, automaticDownload: true, execute: {}, imageSize: size.width > 0 && size.height > 0 ? size : nil, cornerRadius: 8)
                return (parent, parameters)
            }
            return (parent, ChatMediaLayoutParameters(presentation: presentation, media: media))
        }
    }

    func update(instantPage: InstantPage, width: CGFloat, chatInteraction: ChatInteraction?, theme presentationTheme: TelegramPresentationTheme) -> CGFloat {
        self.page = instantPage
        self.presentationTheme = presentationTheme
        self.chatInteraction = chatInteraction
        screen.presentationOverride = presentationTheme
        document.presentationOverride = presentationTheme
        pageView.context = chatInteraction?.interactionContext
        pageView.mediaContentConfig = chatInteraction.map { self.makeMediaConfig($0, presentationTheme) }
        let runtime = screen.view.runtime
        guard runtime.handle("measureDraft", [.double(width)]),
              let widths = runtime.value(of: "widths")?.asList, widths.count == 2,
              let fullWidth = widths[0].asFiniteDouble, let reservedWidth = widths[1].asFiniteDouble else { return 0 }
        let webpage = RichTextPreviewLayout.webpage(instantPage)
        let ipTheme = ChatInstantPageTheme.buildInstantPageTheme(for: presentationTheme, isIncoming: true, isBubbled: false)
        func measure(_ pageWidth: CGFloat, reservesScroller: Bool) -> (InstantPageV2Layout, Value)? {
            let layout = layoutInstantPageV2(webpage: webpage, instantPage: instantPage, boundingWidth: pageWidth, horizontalInset: 0, theme: ipTheme)
            let bottom = layout.items.map { $0.frame.maxY }.max() ?? layout.contentSize.height
            guard runtime.handle("fitDraft", [.double(width), .double(pageWidth), .double(layout.contentSize.height), .double(bottom),
                                              .double(maxContentHeight), .bool(reservesScroller)]),
                  let viewport = runtime.value(of: "viewport") else { return nil }
            return (layout, viewport)
        }
        guard var (layout, viewport) = measure(fullWidth, reservesScroller: false),
              case let .record(initial) = viewport else { return 0 }
        if initial["needsReserve"]?.isTruthy == true {
            guard let reserved = measure(reservedWidth, reservesScroller: true) else { return 0 }
            (layout, viewport) = reserved
        }
        guard case let .record(metrics) = viewport,
              let height = metrics["height"]?.asFiniteDouble, let documentWidth = metrics["documentWidth"]?.asFiniteDouble,
              let documentHeight = metrics["documentHeight"]?.asFiniteDouble, let inset = metrics["scrollInset"]?.asFiniteDouble else { return 0 }
        let insets = NSEdgeInsets(top: inset, left: 0, bottom: inset, right: 0)
        if scrollView.contentInsets.top != inset { scrollView.contentInsets = insets }
        pageView.update(layout: layout, theme: ipTheme)
        document.view.frame = NSRect(x: 0, y: 0, width: documentWidth, height: documentHeight)
        if viewport != publishedViewport {
            publishedViewport = viewport
            document.view.runtime.set("viewport", viewport)
            document.view.updateNow()
        }
        return CGFloat(height)
    }
}
