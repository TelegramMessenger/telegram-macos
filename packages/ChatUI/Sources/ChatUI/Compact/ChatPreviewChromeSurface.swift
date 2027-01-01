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
    private(set) lazy var body = ChatPreviewBody(chrome: self, registry: registry)

    private let registry = LoomHostText(limit: 16, costLimit: 256 * 1024, keepsTextForRegistration: true)
    private lazy var badgeText = ChatPreviewLabel(kind: "badge", registry: registry)
    private lazy var stampText = ChatPreviewLabel(kind: "stamp", registry: registry)
    private lazy var authorText = ChatPreviewLabel(kind: "author", registry: registry)
    private let hover = ChatTextLinkHover()
    private var parts: [String: any LoomPageView] = [:]
    private let app: LoomUIContext?
    private let libraries = LoomLibraries()
    private var look: (isDark: Bool, selection: PlatformColor?) = (false, nil)
    private var stamp: ChatPreviewStamp?
    private var stampImages: [String: LoomPixelImage] = [:]
    private var stampRevision = 0
    private static let owners = NSMapTable<AnyObject, ChatPreviewChromeSurface>.weakToWeakObjects()

    static func owner(of view: AnyObject) -> ChatPreviewChromeSurface? { owners.object(forKey: view) }

    init(document: Document, app: LoomUIContext? = nil) {
        self.app = app
        libraries.linkValue = { [weak self] in (self?.authorText.links[$0] ?? self?.body.links[$0])?.value }
        page = LoomApplicationPage(id: "chat.preview.row", document: document, context: context(), initialState: [:], frame: .zero, media: { [weak self] element, _ in
            self?.parts[element.style.image].map { LoomViewSlot($0) }
        }, trust: .app, hostTextRegistry: registry)
        page.startSources()
        view.layer?.masksToBounds = true
        view.pointerTrackingRects = []
        view.onHostPointerMove = { [weak self] in self?.moveHover(to: $0) }
        view.preservesPointerFocus = { [weak self] in self?.body.frame.contains($0) != true }
        Self.owners.setObject(self, forKey: view)
    }

    private func context() -> LoomUIContext {
        var context = LoomUIContext(theme: look.isDark ? .dark : .light, localize: { $0 })
        context.theme.images = { [weak self] name in
            guard let self, page != nil else { return nil }
            return backdrop.images[name] ?? stampImages[name]
        }
        context.libraries = libraries
        if let selection = look.selection { context.theme.colors["selection"] = selection.cgColor }
        (context.textMenu, context.copyText, context.copyAttributedText) = (app?.textMenu, app?.copyText, app?.copyAttributedText)
        return context
    }

    func wear(dark: Bool, selection: PlatformColor) {
        guard dark != look.isDark || selection != look.selection else { return }
        look = (dark, selection)
        page.update(context: context(), themeOnly: true)
    }

    func show(_ stamp: ChatPreviewStamp?, at frame: CGRect) {
        guard let stamp else {
            self.stamp = nil
            return view.publish("previewStamp", .null)
        }
        if self.stamp?.stateImage !== stamp.stateImage || self.stamp?.readImage !== stamp.readImage { stampRevision &+= 1 }
        self.stamp = stamp
        let sources = (state: "preview-state-\(stampRevision)", read: "preview-read-\(stampRevision)")
        stampImages = [sources.state: stamp.stateImage, sources.read: stamp.readImage].compactMapValues { $0 }
        let rect = ChatScreenLoomLayout.rectValue
        let date = stampText.value(stamp.date, frame: stamp.dateFrame ?? .zero, palette: view.theme.identity)
        view.publish("previewStamp", .record([
            "frame": rect(frame), "date": stamp.dateFrame == nil ? .null : date, "background": .string(ChatLoomTextBubble.color(stamp.background)),
            "state": stamp.stateFrame.map(rect) ?? .null, "read": stamp.readFrame.map(rect) ?? .null,
            "stateSource": stamp.stateImage == nil ? .null : .string(sources.state), "readSource": stamp.readImage == nil ? .null : .string(sources.read),
            "radius": .double(Double(stamp.radius)), "tooltip": stamp.tooltip.map(Value.string) ?? .null
        ]))
    }

    func openLink(atWindowPoint point: NSPoint) -> Bool {
        guard let target = view.linkTarget(at: view.convert(point, from: nil)), body.links[target] != nil else { return false }
        body.open(target)
        return true
    }

    private func moveHover(to point: CGPoint?) {
        guard let target = point.flatMap({ view.linkTarget(at: $0) }), let link = authorText.links[target] ?? body.links[target] else { return hover.cancel() }
        hover.begin(link: link.value, range: link.range, in: link.layout, over: view, isCurrent: { [weak self] in
            self?.authorText.links[target] != nil || self?.body.links[target] != nil
        })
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
                background: PlatformColor?, backgroundFrame: NSRect, animated: Bool, isMemberTagPreview: Bool) {
        let palette = view.theme
        let exposed = view.window != nil && !view.visibleRect.isEmpty
        view.dispatch("updatePreviewAuthor", [authorText.value(author, frame: authorFrame, palette: palette.identity), .bool(animated), .bool(exposed)])
        view.pointerTrackingRects = authorText.links.isEmpty && body.text == nil ? [] : nil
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
