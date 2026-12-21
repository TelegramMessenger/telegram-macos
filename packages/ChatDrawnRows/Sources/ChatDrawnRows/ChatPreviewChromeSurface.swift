import Cocoa
import InlineStickerLayer
import InputTextView
import LoomCore
import LoomUI
import LoomAppKit; import ColorEquality; import FoundationUtils
import InputView

public final class ChatPreviewChromeSurface {
    public let view: LoomView

    private var ink: LabelInk?
    private var authorInk: LabelInk?
    private var authorPointer: AuthorPointer? { view.plugin(AuthorPointer.self) }

    private static let installsAuthorPointer: Void = {
        LoomPlugins.register { view, _ in
            view.runtime.value(of: "previewRowRoot")?.isTruthy == true ? AuthorPointer() : nil
        }
    }()
    private var tints: [String: CGColor] = [:]

    public init(document: Document) {
        _ = Self.installsAuthorPointer
        view = LoomView(document: document, initialState: ["previewRowRoot": .bool(true)],
                        trust: .app, startsSources: false, rendersInitially: false)
        view.acceptsFocus = false
        view.backgroundToken = "clear"
        view.layer?.masksToBounds = true
        view.contentLayer.zPosition = 1
        view.pointerTrackingRects = []
        view.hostedLayers = { [weak self] element in
            if let ink = self?.ink, element.style.image == "preview:badge:" + ink.key { return ink }
            if let ink = self?.authorInk, element.style.image == "preview:author:" + ink.key { return ink }
            return nil
        }
        view.hostAccessibilityChildren = { [weak self] children in
            guard let self, Platform.accessibilityTreeEnabled, !self.view.isHiddenOrHasHiddenAncestor else { return nil }
            let native = NSAccessibility.unignoredChildren(from: self.view.subviews)
            return Platform.current.accessibility.readingOrder((children() ?? []) + self.authorAccessibility + native, header: nil)
        }
        view.accessibilityHitFallback = { [weak self] point in
            self?.authorAccessibility.first(where: { $0.accessibilityFrame().contains(point) })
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

    private var authorAccessibility: [NSAccessibilityElement] {
        guard let pointer = authorPointer, let element = pointer.accessibility(in: view) else { return [] }
        return [element]
    }

    public func updateAuthor(_ label: TelegramTextLayout?, frame: CGRect, animated: Bool) {
        let speech = label.map { $0.value.spoken }
        let binding = label.map { _ in Value.record(["frame": Self.rect(frame), "speech": .string(speech ?? "")]) } ?? .null
        guard authorPointer?.bind(label, in: view) != false,
              view.runtime.handle("updatePreviewAuthor", [binding, .bool(animated), .bool(view.window != nil && !view.visibleRect.isEmpty)]) else { return }
        if let label, case let .record(part)? = view.runtime.value(of: "previewAuthor"), let key = part["key"]?.asString {
            let current = authorInk.flatMap { $0.key == key ? $0 : nil } ?? LabelInk(key: key)
            current.bind(label, animated: false, changed: false)
            authorInk = current
        } else {
            authorInk = nil
        }
    }

    private static func rect(_ rect: CGRect) -> Value {
        .list([rect.minX, rect.minY, rect.width, rect.height].map { .double(Double($0)) })
    }

    public func update(_ label: TelegramTextLayout?, in bounds: NSRect, frame: NSRect, background: NSColor?, backgroundFrame: NSRect,
                       animated: Bool, isMemberTagPreview: Bool, dark: Bool) {
        let badge = label.map {
            Value.record(["text": .string($0.value.string), "speech": .string($0.value.spoken),
                          "frame": Self.rect(frame), "box": .bool(background != nil), "boxFrame": Self.rect(backgroundFrame)])
        } ?? .null
        let runtime = view.runtime
        guard runtime.handle("previewBadge", [badge, .bool(animated), .bool(isMemberTagPreview)]) else { return }
        if let label, case let .record(part)? = runtime.value(of: "activeBadgeInk"), let key = part["key"]?.asString {
            let current = ink.flatMap { $0.key == key ? $0 : nil } ?? LabelInk(key: key)
            current.bind(label, animated: runtime.value(of: "badgeAnimatesGlyphs")?.isTruthy == true,
                         changed: runtime.value(of: "badgeTextChanged")?.isTruthy == true)
            ink = current
        } else {
            ink?.endMotion()
            ink = nil
        }
        func tintKey(_ value: Value?) -> String? {
            guard case let .record(part)? = value else { return nil }
            return part["key"]?.asString
        }

        let activeTint = tintKey(runtime.value(of: "activeBadgeBox"))
        let fadingTints = runtime.value(of: "retiringBadgeParts")?.asList?.compactMap { tintKey($0) } ?? []
        tints = tints.filter { $0.key == activeTint || fadingTints.contains($0.key) }
        if let activeTint, let background {
            tints[activeTint] = background.withAlphaComponent(1).cgColor
        }
        var palette: LoomTheme = dark ? .dark : .light
        for (key, tint) in tints {
            palette.colors["previewBadge-" + key] = tint
        }
        view.performPresentationUpdate {
            if !palette.samePalette(view.theme) { view.theme = palette }
            if view.frame != bounds { view.frame = bounds }
            view.updateNow()
        }
    }

    private final class LabelInk: LoomHostedLayer {
        let key: String
        let layer: CALayer = SimpleLayer()

        private let drawing = TelegramTextLayer()
        private var motion: MemberTagTextMotion?
        private var request: (previous: String?, animated: Bool)?

        init(key: String) {
            self.key = key
            layer.addSublayer(drawing)
        }

        func bind(_ layout: TelegramTextLayout, animated: Bool, changed: Bool) {
            if changed || motion != nil {
                request = (drawing.text?.label.string, animated)
            }
            drawing.update(layout)
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            let bounds = CGRect(origin: .zero, size: size)
            drawing.textSize = size
            drawing.bounds = bounds.insetBy(dx: -2, dy: -3)
            drawing.position = CGPoint(x: bounds.midX, y: bounds.midY)
            if drawing.contentsScale != scale {
                drawing.contentsScale = scale
                drawing.setNeedsDisplay()
            }
            if let request, let layout = drawing.text {
                self.request = nil
                let motion = self.motion ?? MemberTagTextMotion()
                self.motion = motion
                motion.update(layout, previousText: request.previous, source: drawing, animated: request.animated)
            }
        }

        func endMotion() {
            request = nil
            motion = nil
        }
    }
}

private final class AuthorPointer: LoomViewPlugin {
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
    private var element: AuthorAccessibility?
    private var windowKeyObserver: NSObjectProtocol?

    deinit {
        if let windowKeyObserver { NotificationCenter.default.removeObserver(windowKeyObserver) }
    }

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

    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool {
        if capturesPrimary { _ = dispatch("cancelled", at: point, in: view) }
        capturesPrimary = false
        move(to: point, in: view)
        guard let text, hits(at: point, in: view) else { return false }
        capturesPrimary = dispatch("down", at: point, in: view, link: link(text, at: point, in: view),
                                   control: event.modifierFlags.contains(.control))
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
        let range = link.map { Value.list([.int($0.2.location), .int($0.2.length)]) } ?? .null
        let input = Value.record(["labelPointer": .record([
            "phase": .string(phase), "press": press, "range": range, "button": .int(0), "control": .bool(control),
            "point": .list([.double(Double(point.x - origin.x)), .double(Double(point.y - origin.y))])
        ])])
        let runtime = view.runtime
        guard runtime.handle("bind", [input]), case let .record(result)? = runtime.value(of: "output") else { return false }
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

    func accessibility(in view: LoomView) -> NSAccessibilityElement? {
        guard let text, case let .record(part)? = view.runtime.value(of: "previewAuthor"),
              let speech = part["speech"]?.asString, !speech.isEmpty else { return nil }
        if let element { return element }
        let element = AuthorAccessibility(text: text, speech: speech, pointer: self, view: view)
        self.element = element
        return element
    }

    func didRender(_ view: LoomView) { refreshHover(in: view) }
    func transform(for element: Element) -> CATransform3D? { nil }
    func detach(_ view: LoomView) {
        cancel(in: view)
        observeWindow(nil, in: view)
    }

    func windowChanged(_ view: LoomView) {
        observeWindow(view.window, in: view)
    }

    private func observeWindow(_ window: NSWindow?, in view: LoomView) {
        if let windowKeyObserver { NotificationCenter.default.removeObserver(windowKeyObserver) }
        windowKeyObserver = window.map {
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: $0, queue: .main) { [weak self, weak view] _ in
                guard let self, let view else { return }
                self.cancel(in: view)
            }
        }
    }

    var blocksScrollFastPath: Bool { false }
}

private final class AuthorAccessibility: NSAccessibilityElement {
    private weak var text: TelegramTextLayout?
    private weak var pointer: AuthorPointer?
    private weak var view: LoomView?
    private let speech: String
    private var links: [ChatTextLinkElement]?

    init(text: TelegramTextLayout, speech: String, pointer: AuthorPointer, view: LoomView) {
        self.text = text
        self.speech = speech
        self.pointer = pointer
        self.view = view
        super.init()
    }

    override func isAccessibilityElement() -> Bool {
        guard let text, pointer?.text === text, let view else { return false }
        return Platform.accessibilityTreeEnabled && !view.isHiddenOrHasHiddenAncestor && pointer?.frame(in: view) != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { speech }
    override func accessibilityParent() -> Any? { view.flatMap { NSAccessibility.unignoredAncestor(of: $0) } }
    override func accessibilityFrame() -> CGRect {
        guard let view, let window = view.window, let frame = pointer?.frame(in: view) else { return .zero }
        return window.convertToScreen(view.convert(frame, to: nil))
    }

    override func accessibilityChildren() -> [Any]? {
        guard let text, isAccessibilityElement() else { return nil }
        if let links { return links }
        let links = ChatTextLinkElement.elements(of: text, parent: { [weak self] in self },
            isActive: { [weak self] in self?.isAccessibilityElement() == true },
            screenFrame: { [weak self, weak text] range in
                guard let self, let text, let view = self.view, let window = view.window,
                      let frame = self.pointer?.frame(in: view),
                      let relative = ChatTextLinkGeometry.frame(of: range, lines: text.drawnLines, origins: text.drawnOrigins, lineHeight: text.drawnLineHeight) else { return .zero }
                return window.convertToScreen(view.convert(relative.offsetBy(dx: frame.minX, dy: frame.minY), to: nil))
            })
        self.links = links
        return links
    }
}
