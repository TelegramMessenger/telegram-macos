import Foundation
import InlineText
import InputTextView
import LoomApp
import LoomTelegram
import LoomUI; import InputDataUI
import PlatformServices; import FoundationUtils
import InputView

final class ChatPreviewChromeSurface {
    private(set) var page: LoomApplicationPage!
    var view: any LoomPageView { page.platformView }
    lazy var backdrop = ChatPreviewBackdrop(page: page)

    private let registry = LoomHostText(limit: 16, costLimit: 256 * 1024, keepsTextForRegistration: true)
    private lazy var badgeText = ChatPreviewLabel(kind: "badge", registry: registry)
    private lazy var authorText = ChatPreviewLabel(kind: "author", registry: registry)
    private let hover = ChatTextLinkHover()
    private var parts: [String: any LoomPageView] = [:]

    init(document: Document) {
        page = LoomApplicationPage(id: "chat.preview.row", document: document, context: context(.light), initialState: [:], frame: .zero, media: { [weak self] element, _ in
            self?.parts[element.style.image].map { LoomViewSlot($0) }
        }, trust: .app, hostTextRegistry: registry)
        page.startSources()
        view.layer?.masksToBounds = true
        view.pointerTrackingRects = []
        view.onHostPointerMove = { [weak self] in self?.moveHover(to: $0) }
    }

    private func context(_ theme: LoomTheme) -> LoomUIContext {
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.theme.images = { [weak self] in self?.page == nil ? nil : self?.backdrop.images[$0] }
        return context
    }

    private func moveHover(to point: CGPoint?) {
        guard let target = point.flatMap({ view.linkTarget(at: $0) }), authorText.links[target] != nil else { return hover.cancel() }
        authorText.hover(target, with: hover, over: view)
    }

    func openAuthor(_ target: String, id: String) { authorText.open(target, in: view, id: id) }

    func place(_ parts: [(id: String, view: any LoomPageView, speech: String?)]) {
        let named = parts.map { ("preview:\($0.id):\(ObjectIdentifier($0.view).hashValue)", $0) }
        self.parts = Dictionary(uniqueKeysWithValues: named.map { ($0, $1.view) })
        view.publish("previewParts", .list(named.map { source, part in
            .record(["source": .string(source), "id": .string(part.id), "speech": part.speech.map(Value.string) ?? .null, "x": .double(part.view.frame.minX),
                     "y": .double(part.view.frame.minY), "w": .double(part.view.frame.width), "h": .double(part.view.frame.height)])
        }))
    }

    func update(author: TelegramTextLayout?, authorFrame: CGRect, badge: TelegramTextLayout?, frame: NSRect,
                background: PlatformColor?, backgroundFrame: NSRect, animated: Bool, isMemberTagPreview: Bool, dark: Bool) {
        let palette: LoomTheme = dark ? .dark : .light
        if !palette.samePalette(view.theme) { page.update(context: context(palette), themeOnly: true) }
        let exposed = view.window != nil && !view.visibleRect.isEmpty
        view.dispatch("updatePreviewAuthor", [authorText.value(author, frame: authorFrame, palette: palette.identity), .bool(animated), .bool(exposed)])
        view.pointerTrackingRects = authorText.links.isEmpty ? [] : nil
        var tag = badgeText.value(badge, frame: frame, palette: palette.identity)
        if case var .record(facts) = tag, let background {
            facts["box"] = .string(ChatLoomTextBubble.color(background.withAlphaComponent(1)))
            facts["boxFrame"] = ChatPreviewLabel.rect(backgroundFrame).loomValue
            tag = .record(facts)
        }
        view.dispatch("previewBadge", [tag, .bool(animated), .bool(isMemberTagPreview)])
        view.updateNow()
    }
}

final class ChatPreviewLabel {
    private struct Facts: LoomEncodableRecord {
        let frame: [Double]
        let speech, text: String
        let linked: Bool
        let spans: Value
    }

    private let kind: String
    private let registry: LoomHostText
    private(set) var links: [String: ChatLoomTextBubble.Link] = [:]
    private var text: TelegramTextLayout?
    private var spans = Value.null
    private var ids: [String] = []
    private var revision = 0

    init(kind: String, registry: LoomHostText) {
        self.kind = kind
        self.registry = registry
    }

    static func rect(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height] }

    func value(_ label: TelegramTextLayout?, frame: CGRect, palette: Int) -> Value {
        defer { text = label }
        guard let label else { links = [:]; return .null }
        if text !== label {
            links = [:]
            revision += 1
            let id = "preview-\(kind)-\(revision)"
            spans = ChatLoomTextBubble.hostLayout(for: .init(label, drawingSize: label.layoutSize, origin: .zero), id: id, palette: palette,
                                                  families: [.entities, .links], links: &links).map {
                LoomHostText.spans(id: id, generation: registry.register(id, $0), text: label.value.string)
            } ?? .null
            ids.append(id)
            if ids.count > 4 { registry.unregister(ids.removeFirst()) }
        }
        return Facts(frame: Self.rect(frame), speech: label.value.spoken, text: label.value.string, linked: !links.isEmpty, spans: spans).loomValue
    }

    func hover(_ target: String, with hover: ChatTextLinkHover, over view: any LoomPageView) {
        guard let link = links[target] else { return }
        hover.begin(link: link.value, range: link.range, in: link.layout, over: view, isCurrent: { [weak self] in self?.links[target] != nil })
    }

    func open(_ target: String, in view: any LoomPageView, id: String) {
        guard let link = links[target] else { return }
        if let window = view.window, let rect = view.pageRect(id: id),
           rect.width >= 1, rect.height >= 1, let image = LoomModalMorph.controlImage(view, rect: rect) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(rect, to: nil)))
        }
        link.layout.interactions.processURL(link.value)
    }
}
