import Foundation
import InputDataUI
import InstantPageRendering
import LoomApp; import LoomCore
import PlatformServices
import LoomUI
import TelegramContext
import TelegramCore

let articleEnvironment = LoomUIEnvironment {
    LoomUIContext(theme: .light, localize: { localizedString($0) })
}

final class ArticleAttachment<Content>: LoomHostedControl {
    let content: Content
    private let clean: (Content) -> Void

    init(_ view: LoomHost, _ content: Content, followsAncestorMotion: Bool = false, apply: @escaping (Content, LoomMediaSlot) -> Void = { _, _ in }, clean: @escaping (Content) -> Void = { _ in }) {
        self.content = content
        self.clean = clean
        super.init(view, motion: followsAncestorMotion) { apply(content, $0) }
    }

    deinit { clean(content) }
}

public final class ArticlePreview {
    public var mediaContentConfig: ArticleSlides.Configuration?
    public var openUrl: ((InstantPageUrlItem, _ confirm: Bool) -> Void)?
    public var buttonTapped: ((InstantPageButton) -> Void)?
    public var unsupportedTapped: (() -> Void)?

    public var canCopy = true {
        didSet { inline?.canCopy = canCopy }
    }

    public var context: (any AccountContextProtocol)? {
        didSet {
            guard context !== oldValue else { return }
            inline?.host = { [weak self] in self?.hosted($0) }
        }
    }

    public var view: any LoomPageView { screen.platformView }

    private(set) var screen: LoomEmbeddedScreen!
    private var inline: (any InstantPageInlineSurface)?
    private var inlineRevision = 0
    private var pressEvent: PlatformInputEvent?
    private var forwards = false

    public init?() {
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.article.preview", bundle: .module), environment: articleEnvironment, account: nil, frame: .zero,
            media: { [weak self] element, _ in self?.hosted(element) }, automaticallyUpdatesAppearance: false, rendersInitially: false
        ) else { return nil }
        self.screen = screen
        view.tracksPointerInActiveApp = true
        view.onHostPrimaryPointer = { [weak self] event, _ in
            if let event = event.platformEvent { self?.route(event) }
            return false
        }
    }

    public func update(_ preview: ArticlePreviewLayout) {
        inline = preview.inline
        inline?.openUrl = { [weak self] in self?.openUrl?($0, $1) }
        inline?.buttonTapped = { [weak self] in self?.buttonTapped?($0) }
        inline?.unsupportedTapped = { [weak self] in self?.unsupportedTapped?() }
        inline?.pressPassed = { [weak self] in self?.forwardPress() }
        inline?.view.onHostPrimaryPointer = { [weak self] pointer, point in
            guard let self, let event = pointer.platformEvent else { return false }
            if event.kind == .mouseDown, event.modifiers.contains(.control), let page = self.inline?.view,
               let id = page.interactiveRegion(at: point)?.id, !id.hasPrefix("details_toggle_"), !id.hasSuffix("_copy"),
               let press = event.removingModifiers(.control) {
                page.deliver(press)
                return true
            }
            self.route(event)
            return false
        }
        inline?.canCopy = canCopy
        inline?.host = { [weak self] in self?.hosted($0) }
        inlineRevision += 1
        screen.set("inlinePage", inline == nil ? .null : .int(inlineRevision))
        view.updateNow()
    }
}

private extension ArticlePreview {
    func route(_ event: PlatformInputEvent) {
        switch event.kind {
        case .mouseDown:
            pressEvent = event
            forwards = false
        case .mouseDragged:
            if forwards { view.parentHost?.deliver(event) }
        case .mouseUp:
            if forwards { view.parentHost?.deliver(event) }
            forwards = false
        default:
            break
        }
    }

    func forwardPress() {
        guard let pressEvent else { return }
        ChatMessageContentHooks.clearChatTextSelection()
        forwards = true
        view.parentHost?.deliver(pressEvent)
    }

    func hosted(_ element: LoomMediaSlot) -> (any LoomNativeControl)? {
        let fields = element.image.split(separator: ":", maxSplits: 5)
        switch fields.first {
        case "articleInline":
            return inline.map { ArticleAttachment($0.view, $0) }
        case "articleMedia" where fields.count == 6 && fields[1] == "slides":
            return ArticleSlides(frame: element.frame).map {
                ArticleAttachment($0.view, $0, apply: { [weak self] in self?.showSlides($0, element: $1) }, clean: { $0.clean() })
            }
        case "articleMedia" where fields.count == 6:
            return ChatMessageContentHooks.makeMediaView(element.frame).map {
                ArticleAttachment($0.view, $0, apply: { [weak self] in self?.showMedia($0, element: $1) }, clean: { $0.clear() })
            }
        default:
            return nil
        }
    }

    func showSlides(_ slides: ArticleSlides, element: LoomMediaSlot) {
        let fields = element.image.split(separator: ":", maxSplits: 5)
        guard let context, let mediaContentConfig, let medias = inline?.media(fields[5]) else { return }
        slides.cornerRadius = 8
        slides.configure(medias: medias, context: context, config: mediaContentConfig, size: element.frame.size)
    }

    func showMedia(_ view: any ChatMediaHostView, element: LoomMediaSlot) {
        let fields = element.image.split(separator: ":", maxSplits: 5)
        guard let context, let media = inline?.media(fields[5]).first else { return }
        let value = EngineMedia(media.media), size = element.frame.size, isFile = fields[1] == "file"
        guard let (parent, parameters) = mediaContentConfig?(value, size, media.index, isFile) else {
            view.clear()
            return
        }
        view.update(with: value, size: size, context: context, parent: parent, parameters: parameters,
                    spoiler: fields[3] == "1", payAmount: nil, squareCorners: fields[4] == "1", isFile: isFile)
    }
}
