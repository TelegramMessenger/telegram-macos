import Foundation
import InlineStickerLayer
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices; import FoundationUtils
import InputView

public final class ChatPreviewChromeSurface {
    public let view: LoomView

    private let registry = LoomHostText(limit: 16, costLimit: 256 * 1024, keepsTextForRegistration: true)
    private lazy var badgeText = Label(kind: "badge", registry: registry)
    private lazy var authorText = Label(kind: "author", registry: registry)
    private var authorPointer: AuthorPointer? { Self.authorPointers.object(forKey: view) }
    private static let authorPointers = NSMapTable<LoomView, AuthorPointer>.weakToWeakObjects()

    private static let installsAuthorPointer: Void = {
        LoomPlugins.register { view, _ in
            guard view.runtime.value(of: "previewRowRoot")?.isTruthy == true else { return nil }
            let pointer = AuthorPointer()
            authorPointers.setObject(pointer, forKey: view)
            return ChatDrawnRowsHooks.shared.pointerPlugin(pointer)
        }
    }()

    public init(document: Document) {
        _ = Self.installsAuthorPointer
        view = LoomView(document: document, initialState: ["previewRowRoot": .bool(true)],
                        trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.layer?.masksToBounds = true
        view.contentLayer.zPosition = 1
        view.pointerTrackingRects = []
        view.hostAccessibilityChildren = { [weak self] children in
            guard let self, Platform.accessibilityTreeEnabled, !self.view.isConcealed else { return nil }
            let native = Platform.current.accessibility.exposed(self.view.subviews)
            return Platform.current.accessibility.readingOrder((children() ?? []) + self.authorAccessibility + native, header: nil)
        }
        view.accessibilityHitFallback = { [weak self] point in
            self?.authorAccessibility.first(where: { Platform.current.accessibility.screenFrame(of: $0).contains(point) })
        }
        view.onWindowWillChange = { [weak self] _ in
            guard let self else { return }
            self.authorPointer?.cancel(in: self.view)
        }
        view.onHostLayout = { [weak self] in
            guard let self else { return }
            self.authorPointer?.refreshHover(in: self.view)
        }
    }

    public var tracksAuthorPointer: Bool { authorPointer?.text != nil }

    public func hitsAuthor(at point: CGPoint) -> Bool {
        authorPointer?.hits(at: point, in: view) == true
    }

    public func moveAuthorPointer(to point: CGPoint?) {
        authorPointer?.move(to: point, in: view)
    }

    private var authorAccessibility: [AnyObject] {
        guard let pointer = authorPointer, let element = pointer.accessibility(in: view) else { return [] }
        return [element]
    }

    public func update(author: TelegramTextLayout?, authorFrame: CGRect, badge: TelegramTextLayout?, in bounds: NSRect, frame: NSRect,
                       background: PlatformColor?, backgroundFrame: NSRect, animated: Bool, isMemberTagPreview: Bool, dark: Bool) {
        let palette: LoomTheme = dark ? .dark : .light
        view.performPresentationUpdate {
            if !palette.samePalette(view.theme) { view.theme = palette }
            let runtime = view.runtime, exposed = view.window != nil && !view.visibleRect.isEmpty
            if authorPointer?.bind(author, in: view) != false {
                _ = runtime.handle("updatePreviewAuthor", [authorText.value(author, frame: authorFrame, palette: palette.identity), .bool(animated), .bool(exposed)])
            }
            var tag = badgeText.value(badge, frame: frame, palette: palette.identity)
            if case var .record(facts) = tag, let background {
                facts["box"] = .string(ChatLoomTextBubble.color(background.withAlphaComponent(1)))
                facts["boxFrame"] = Self.rect(backgroundFrame).loomValue
                tag = .record(facts)
            }
            _ = runtime.handle("previewBadge", [tag, .bool(animated), .bool(isMemberTagPreview)])
            if view.frame != bounds { view.frame = bounds }
            view.updateNow()
        }
    }

    private static func rect(_ rect: CGRect) -> [Double] {
        [rect.minX, rect.minY, rect.width, rect.height]
    }

    private struct LabelFacts: LoomEncodableRecord {
        let frame: [Double]
        let speech, text: String
        let spans: Value
    }

    fileprivate struct Pointer: Encodable {
        let phase: String
        let press: Value
        let range: [Int]?
        var button = 0
        let control: Bool
        let point: [Double]
    }

    fileprivate struct PointerFacts: LoomEncodableRecord { let labelPointer: Pointer }

    private final class Label {
        private let kind: String
        private let registry: LoomHostText
        private var text: TelegramTextLayout?
        private var spans = Value.null
        private var ids: [String] = []
        private var revision = 0

        init(kind: String, registry: LoomHostText) {
            self.kind = kind
            self.registry = registry
        }

        func value(_ label: TelegramTextLayout?, frame: CGRect, palette: Int) -> Value {
            defer { text = label }
            guard let label else { return .null }
            if text !== label {
                var links: [String: ChatLoomTextBubble.Link] = [:]
                revision += 1
                let id = "preview-\(kind)-\(revision)"
                spans = ChatLoomTextBubble.hostLayout(for: .init(label, drawingSize: label.layoutSize, origin: .zero), id: id, palette: palette,
                                                      families: [.entities], links: &links).map {
                    LoomHostText.spans(id: id, generation: registry.register(id, $0), text: label.value.string)
                } ?? .null
                ids.append(id)
                if ids.count > 4 { registry.unregister(ids.removeFirst()) }
            }
            return LabelFacts(frame: ChatPreviewChromeSurface.rect(frame), speech: label.value.spoken, text: label.value.string, spans: spans).loomValue
        }
    }
}

private final class AuthorPointer: ChatPointerHandler {
    private typealias Link = (Any, LinkType, NSRange, NSRect)

    private(set) var text: TelegramTextLayout?
    private var generation = 0
    private var lastPoint: CGPoint?
    private var hoveredRange: NSRange?
    private var hasLinks = false
    private var capturesPrimary = false
    private var press = Value.null
    private var tracksMotion = false
    private let hover = ChatTextLinkHover()
    private var element: (node: AuthorAccessibility, exposed: AnyObject)?
    private var windowWatch: PlatformWindowWatch?

    func bind(_ text: TelegramTextLayout?, in view: LoomView) -> Bool {
        guard self.text !== text else { return true }
        generation &+= 1
        let binding = generation
        let previous = self.text
        self.text = text
        press = .null
        tracksMotion = false
        leave(previous)
        guard generation == binding else { return false }
        element = nil
        hasLinks = false
        hasLinks = text?.value.linkRuns.isEmpty == false
        if let lastPoint, exposesAuthor(at: lastPoint, in: view) { Platform.current.cursor.set(.arrow) }
        return true
    }

    func frame(in view: LoomView) -> CGRect? {
        guard case let .record(part)? = view.runtime.value(of: "previewAuthor"),
              let key = part["key"]?.asString, let ink = view.element(id: "preview-" + key) else { return nil }
        return view.rect(of: ink)
    }

    func hits(at point: CGPoint, in view: LoomView) -> Bool {
        hasLinks && frame(in: view)?.contains(point) == true
    }

    func refreshHover(in view: LoomView) {
        if let lastPoint { move(to: lastPoint, in: view) }
    }

    func move(to point: CGPoint?, in view: LoomView) {
        lastPoint = point
        guard let text else { return }
        guard let point, exposesAuthor(at: point, in: view) else {
            leave(text)
            return
        }
        let link = hits(at: point, in: view) ? self.link(text, at: point, in: view) : nil
        if hoveredRange != link?.2 {
            if hoveredRange != nil {
                hoveredRange = nil
                text.interactions.hoverOnLink(.exited)
                guard self.text === text, hoveredRange == nil else { return }
            }
            hoveredRange = link?.2
            if let link { text.interactions.hoverOnLink(.entered(link.0)) }
            guard self.text === text, hoveredRange == link?.2 else { return }
        }
        if let link {
            hover.begin(link: link.0, range: link.2, in: text, over: view, isCurrent: { [weak self, weak view, weak text] in
                guard let self, let view, let text, let lastPoint = self.lastPoint else { return false }
                return self.text === text && self.exposesAuthor(at: lastPoint, in: view)
            })
        } else {
            hover.cancel()
        }
        guard self.text === text else { return }
        Platform.current.cursor.set(link == nil ? .arrow : .pointingHand)
    }

    private func exposesAuthor(at point: CGPoint, in view: LoomView) -> Bool {
        view.bounds.contains(point) && chatLayerPointerIsExposed(view, at: point) &&
            view.hitTest(view.convert(point, to: view.superview)) === view
    }

    private func leave(_ text: TelegramTextLayout?) {
        hover.cancel()
        guard hoveredRange != nil else { return }
        hoveredRange = nil
        text?.interactions.hoverOnLink(.exited)
    }

    func cancel(in view: LoomView) {
        _ = dispatch("cancelled", at: .zero, in: view)
        move(to: nil, in: view)
    }

    func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool {
        if capturesPrimary { _ = dispatch("cancelled", at: point, in: view) }
        capturesPrimary = false
        move(to: point, in: view)
        guard let text, hits(at: point, in: view) else { return false }
        capturesPrimary = dispatch("down", at: point, in: view, link: link(text, at: point, in: view),
                                   control: event.modifiers.contains(.control))
        return capturesPrimary
    }

    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool {
        move(to: point, in: view)
        guard capturesPrimary else { return false }
        if tracksMotion { _ = dispatch("dragged", at: point, in: view) }
        return true
    }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        move(to: point, in: view)
        guard capturesPrimary else { return false }
        capturesPrimary = false
        let hit = tracksMotion ? text.flatMap { link($0, at: point, in: view) } : nil
        _ = dispatch("up", at: point, in: view, link: hit)
        return true
    }

    private func link(_ text: TelegramTextLayout, at point: CGPoint, in view: LoomView) -> Link? {
        guard let frame = frame(in: view) else { return nil }
        return text.link(at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
    }

    private func dispatch(_ phase: String, at point: CGPoint, in view: LoomView, link: Link? = nil, control: Bool = false) -> Bool {
        let origin = frame(in: view)?.origin ?? .zero
        let pointer = ChatPreviewChromeSurface.Pointer(phase: phase, press: press, range: link.map { [$0.2.location, $0.2.length] }, control: control,
                                                       point: [point.x - origin.x, point.y - origin.y])
        let runtime = view.runtime
        guard runtime.handle("bind", [ChatPreviewChromeSurface.PointerFacts(labelPointer: pointer).loomValue]), case let .record(result)? = runtime.value(of: "output") else { return false }
        press = result["press"] ?? .null
        tracksMotion = result["trackMotion"]?.isTruthy == true
        if result["open"]?.isTruthy == true, let text, let link {
            if let window = view.window {
                let rect = link.3.offsetBy(dx: origin.x, dy: origin.y)
                if rect.width >= 1, rect.height >= 1, let image = LoomModalMorph.controlImage(view, rect: rect) {
                    LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(rect, to: nil)))
                }
            }
            text.interactions.processURL(link.0)
        }
        return result["consume"]?.isTruthy == true
    }

    func accessibility(in view: LoomView) -> AnyObject? {
        guard let text, case let .record(part)? = view.runtime.value(of: "previewAuthor"),
              let speech = part["speech"]?.asString, !speech.isEmpty else { return nil }
        if let element { return element.exposed }
        let node = AuthorAccessibility(text: text, speech: speech, pointer: self, view: view)
        let exposed = Platform.current.accessibility.element(for: node)
        node.exposed = exposed
        element = (node, exposed)
        return exposed
    }

    func didRender(_ view: LoomView) { refreshHover(in: view) }
    func detach(_ view: LoomView) {
        cancel(in: view)
        windowWatch = nil
    }

    func windowChanged(_ view: LoomView) {
        let watch = windowWatch ?? PlatformWindowWatch([.focus]) { [weak self, weak view] _ in
            guard let self, let view, self.windowWatch?.state.isKey == false else { return }
            self.cancel(in: view)
        }
        windowWatch = watch
        watch.watch(view.window)
    }
}

private final class AuthorAccessibility: PlatformAccessibilityNode {
    private weak var text: TelegramTextLayout?
    private weak var pointer: AuthorPointer?
    private weak var view: LoomView?
    private let speech: String
    private var links: [ChatTextLinkElement]?
    weak var exposed: AnyObject?

    init(text: TelegramTextLayout, speech: String, pointer: AuthorPointer, view: LoomView) {
        self.text = text
        self.speech = speech
        self.pointer = pointer
        self.view = view
    }

    var isElement: Bool {
        guard let text, pointer?.text === text, let view else { return false }
        return Platform.accessibilityTreeEnabled && !view.isConcealed && pointer?.frame(in: view) != nil
    }

    var role: PlatformAccessibilityRole { .staticText }
    var value: Any? { speech }
    var parent: Any? { view.flatMap(Platform.current.accessibility.exposedAncestor) }
    var screenFrame: CGRect {
        guard let view, let window = view.window, let frame = pointer?.frame(in: view) else { return .zero }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    var children: [Any]? {
        guard let text, isElement else { return nil }
        if let links { return links.map(\.exposed) }
        let links = ChatTextLinkElement.elements(of: text, parent: { [weak self] in self?.exposed },
            isActive: { [weak self] in self?.isElement == true },
            screenFrame: { [weak self, weak text] range in
                guard let self, let text, let view = self.view, let window = view.window,
                      let frame = self.pointer?.frame(in: view),
                      let relative = ChatTextLinkGeometry.frame(of: range, lines: text.drawnLines, origins: text.drawnOrigins, lineHeight: text.drawnLineHeight) else { return .zero }
                return window.convertToScreen(view.convert(relative.offsetBy(dx: frame.minX, dy: frame.minY), to: nil))
            })
        self.links = links
        return links.map(\.exposed)
    }
}
