import ImageDecodeXPC; import PlatformServices
import InputDataUI
import Colors; import FoundationUtils
import LoomUI
import ColorPalette
import LoomApp
import TelegramTheme

final class EditImageCanvasMedia: LoomImageSource {
    let cache = EditImageCanvasTextLayoutCache()
    let animator = EditImageCanvasStickerAnimator()
    private let photo: LoomPixelImage?
    private var touches: [EditImageDrawTouch] = []
    private var entities: [EditImageCanvasEntity] = []
    private var frames: [Int64: LoomPixelImage] = [:]
    private var revisions: [Int64: Int] = [:]
    private var revision = 0
    private var sequence = 0
    private var painting: LoomPixelImage?
    private weak var host: LoomLayerHost?
    var blurImage: LoomPixelImage? {
        didSet {
            if oldValue !== blurImage { invalidatePaint() }
        }
    }
    var activeTouch: EditImageDrawTouch? {
        didSet { updateStroke() }
    }

    init(photo: LoomPixelImage? = nil) {
        self.photo = photo
        animator.updated = { [weak self] frames in
            guard let self else { return }
            for id in Set(self.frames.keys).union(frames.keys) where self.frames[id] !== frames[id] {
                self.revisions[id, default: 0] += 1
            }
            self.frames = frames
            self.publishEntities()
        }
    }

    func makeSurface(size: CGSize, scale: CGFloat, sampling: Bool) -> LoomLayerHost? {
        let id = "imagecanvas.surface"
        guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
        let surface = LoomArtwork.host(id, document: document, state: ["width": .double(size.width), "height": .double(size.height), "sampling": .bool(sampling), "overlay": .bool(photo == nil)],
            size: size, scale: scale, images: self, rendersInitially: false)
        host = surface
        return surface
    }

    func overlay(_ items: [EditImageCanvasEntity], size: CGSize, scale: CGFloat = 1) -> LoomLayerHost? {
        guard let surface = makeSurface(size: size, scale: scale, sampling: false) else { return nil }
        entities = items
        publishEntities()
        surface.updateNow()
        return surface
    }

    func resize(_ size: CGSize) {
        guard let host, host.size != size else { return }
        invalidatePaint()
        host.set("width", .double(size.width))
        host.set("height", .double(size.height))
        host.size = size
        host.updateNow()
    }

    func update(_ state: EditImageCanvasState) {
        if touches.count != state.touches.count || !touches.elementsEqual(state.touches, by: ===) {
            touches = state.touches
            invalidatePaint()
        }
        if entities != state.entities {
            let ids = Set(state.entities.map(\.id))
            cache.prune(ids)
            revisions = revisions.filter { ids.contains($0.key) }
            for entity in state.entities where entities.first(where: { $0.id == entity.id })?.content != entity.content {
                revisions[entity.id, default: 0] += 1
            }
            entities = state.entities
            animator.update(entities: entities)
            publishEntities()
        }
        host?.set("editing", state.editingEntityId.map { .string(String($0)) } ?? .null)
        host?.updateNow()
    }

    private func invalidatePaint() {
        painting = nil
        revision += 1
        host?.set("painted", .bool(!touches.isEmpty))
        host?.set("revision", .int(revision))
    }

    func updateStroke() {
        sequence += 1
        guard let touch = activeTouch else {
            host?.set("draft", .null)
            return
        }
        let color = EditImageCanvasColor(touch.color)
        host?.set("draft", ["sequence": .int(sequence), "action": .string(touch.action.rawValue),
            "ink": .string("#" + color.hexString), "alpha": .double(color.alpha), "weight": .double(touch.width),
            "width": .double(touch.canvasSize.width), "height": .double(touch.canvasSize.height),
            "points": .list(touch.lines.map { [.double($0.x), .double($0.y)] })])
    }

    private func publishEntities() {
        let values: [Value] = entities.map { entity in
            let size = entity.localSize { cache.boxSize(for: $0, referenceSize: $1) }
            var fields: LoomRecord = ["id": .string(String(entity.id)), "image": .string("asset.\(entity.id).\(revisions[entity.id] ?? 0)"),
                "reference": [.double(entity.referenceSize.width), .double(entity.referenceSize.height)],
                "x": .double(entity.position.x), "y": .double(entity.position.y), "rotation": .double(entity.rotation),
                "zoom": .double(entity.scale), "mirror": .bool(entity.mirrored), "size": [.double(size.width), .double(size.height)]]
            switch entity.content {
            case let .shape(shape):
                fields["kind"] = "shape"
                fields["ink"] = .string("#" + shape.color.hexString)
                fields["alpha"] = .double(shape.color.alpha)
                fields["type"] = .int(shape.type.rawValue)
                fields["stroke"] = .bool(shape.drawType == .stroke)
                fields["weight"] = .double(shape.lineWidth)
            case let .vector(vector):
                fields["kind"] = "vector"
                fields["type"] = .int(vector.type.rawValue)
                fields["ink"] = .string("#" + vector.color.hexString)
                fields["alpha"] = .double(vector.color.alpha)
                fields["weight"] = .double(vector.lineWidth)
                fields["start"] = [.double(vector.start.x), .double(vector.start.y)]
                fields["end"] = [.double(vector.end.x), .double(vector.end.y)]
                fields["mid"] = [.double(vector.mid.x), .double(vector.mid.y)]
            case let .bubble(bubble):
                fields["kind"] = "bubble"
                fields["weight"] = .double(bubble.lineWidth)
                fields["ink"] = .string("#" + bubble.color.hexString)
                fields["alpha"] = .double(bubble.color.alpha)
                fields["stroke"] = .bool(bubble.drawType == .stroke)
                fields["tailX"] = .double(bubble.tailPosition.x)
                fields["tail"] = .double(bubble.tailPosition.y)
            case let .reaction(reaction):
                fields["kind"] = "reaction"
                fields["dark"] = .bool(reaction.isDark)
                fields["template"] = .bool(reaction.isTemplate)
            case .text: fields["kind"] = "text"
            default: fields["kind"] = "media"
            }
            return .record(fields)
        }
        host?.set("items", .list(values))
    }

    func imageSize(_: String, scale _: CGFloat) -> CGSize? { nil }

    func handles(_ name: String) -> Bool {
        name == "photo" || name.hasPrefix("paint.") || name.hasPrefix("combined.") || name.hasPrefix("asset.") || name.hasPrefix("theme:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "photo" {
            update(photo, false)
        } else if name.hasPrefix("theme:") {
            update(TelegramThemeImage(rawValue: String(name.dropFirst(6))).flatMap { themeImage($0).cgImage }, false)
        } else if name.hasPrefix("asset."), let key = name.split(separator: ".").dropFirst().first, let id = Int64(key),
                  let entity = entities.first(where: { $0.id == id }),
                  let suffix = name.split(separator: ":").last, let zoom = Double(suffix), zoom.isFinite, zoom > 0 {
            update(editImageCanvasAsset(entity, cache: cache, frame: frames[id], scale: scale * zoom), false)
        } else if name.hasPrefix("paint.") || name.hasPrefix("combined.") {
            if painting == nil, !touches.isEmpty {
                painting = EditImageCanvasPaint.image(touches, size: size, scale: scale, blur: blurImage)
            }
            if name.hasPrefix("combined."), let activeTouch {
                update(EditImageCanvasPaint.image([activeTouch], size: size, scale: scale, blur: blurImage, over: painting), false)
            } else {
                update(painting, false)
            }
        } else {
            update(nil, false)
        }
        return nil
    }
}

final class EditImageCanvasTextEditor: PlatformTextEditorHost {
    private(set) lazy var input: PlatformTextEditor = {
        guard let editors = Platform.textEditors else { preconditionFailure("Missing platform text editor") }
        return editors.makeEditor(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude), attributes: [:], rules: .none)
    }()
    var responder: LoomFocusTarget? { input.surface as? LoomFocusTarget }
    var attributesKey: EditImageCanvasEntity.Text?
    private weak var area: EditImageCanvasArea?
    let entityId: Int64

    init(_ area: EditImageCanvasArea, entityId: Int64) {
        (self.area, self.entityId) = (area, entityId)
        input.host = self
        input.keepTextAsTyped()
        input.showsFocusRing = false
    }

    func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool {
        guard event.isReturn(withCommand: true) else { return false }
        area?.session?.finishTextEditing(commit: true)
        return true
    }

    func editorTextChanged() { if area?.session?.state.editingEntityId == entityId { area?.session?.updateEditorText(input.string) } }

    func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
        let edits = commands.filter { $0.kind != .paste || Platform.current.pasteboard.hasString }
        guard !edits.isEmpty, let view = input.surface as? LoomView else { return false }
        view.showMenu(LoomMenuHost.editingItems(edits), event: event)
        return true
    }
}

final class EditImageCanvasArea {
    let drawView: EditImageCanvasMedia
    private let stage = EditImageCanvasStage()
    private let captions = LoomHostedArtwork(playsMedia: false)
    private var surface: LoomLayerHost?
    weak var host: LoomView?
    private(set) var size = CGSize.zero
    private var publishedSize: CGSize = .zero
    private var caption: LoomLayerHost?
    private(set) var textEditor: EditImageCanvasTextEditor?
    private var editorScale: CGFloat = 1
    weak var session: EditImageCanvasSession?

    private var fillTimer: Timer? { willSet { fillTimer?.invalidate() } }

    init(image: LoomPixelImage) {
        self.drawView = EditImageCanvasMedia(photo: image)
        (stage.nativeContent as? LoomPlatformLayer)?.masksToBounds = true
        surface = drawView.makeSurface(size: .zero, scale: System.backingScale, sampling: false)
        if let surface { (stage.nativeContent as? LoomPlatformLayer)?.addSublayer(surface.layer) }
        stage.resized = { [weak self] size in self?.resize(size) }
        stage.played = { [drawView] in drawView.animator.isActive = $0 }
    }

    func layer(for name: String) -> LoomHostedLayer? {
        switch name {
        case "canvas:area": return stage
        case "canvas:caption": return captions
        default: return nil
        }
    }

    var window: LoomHostWindow? { host?.window }

    private var hostRect: CGRect? {
        guard let host, let element = host.element(id: "canvas-area") else { return nil }
        return host.rect(of: element)
    }

    func hostRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: hostRect?.minX ?? 0, dy: hostRect?.minY ?? 0)
    }

    func localPoint(fromWindow point: CGPoint) -> CGPoint? {
        guard let host, let rect = hostRect else { return nil }
        let local = host.convert(point, from: nil)
        return rect.contains(local) ? CGPoint(x: local.x - rect.minX, y: local.y - rect.minY) : nil
    }

    func resize(_ size: CGSize) {
        guard self.size != size else { return }
        self.size = size
        var words = EditImageCanvasWords()
        words.add(size)
        session?.send(.resize, words, publish: false)
        if session?.state.page.selection != nil, publishedSize != size {
            publishedSize = size
            DispatchQueue.main.async { [weak self] in
                self?.session?.publishState()
            }
        }
    }

    var zoom: CGFloat { session?.state.page.zoom ?? 1 }
    var contentFrame: CGRect { session?.state.page.frame ?? .zero }
    var viewScale: CGFloat { session?.state.page.scale ?? 1 }

    deinit {
        fillTimer?.invalidate()
        textEditor?.input.surface.removeFromSuperview()
    }

    func toCanvas(_ point: CGPoint) -> CGPoint {
        CGPoint(x: contentFrame.minX + point.x * viewScale, y: contentFrame.minY + point.y * viewScale)
    }

    func layoutContent() {
        let frame = contentFrame
        withoutLayerActions { surface?.layer.position = frame.origin }
        drawView.resize(frame.size)
    }

    func update(state: EditImageCanvasState) {
        drawView.update(state)
        publishedSize = size
        let edited = state.editingEntityId.flatMap(state.entity)
        if textEditor?.entityId != edited?.id { stopEditor() }
        if let entity = edited, let text = entity.text {
            let starting = textEditor == nil
            if starting, Platform.textEditors != nil {
                let editor = EditImageCanvasTextEditor(self, entityId: entity.id)
                host?.attachSlot(editor.input.surface, below: nil)
                textEditor = editor
            }
            if let editor = textEditor {
                applyEditor(editor, entity: entity, text: text, resetString: starting)
                if starting { host?.window?.makeFirstResponder(editor.responder) }
            }
        }
    }

    private func applyEditor(_ editor: EditImageCanvasTextEditor, entity: EditImageCanvasEntity, text: EditImageCanvasEntity.Text, resetString: Bool) {
        let input = editor.input, content = input.layout
        let layout = drawView.cache.layout(for: entity.id, text: text, referenceSize: entity.referenceSize)
        let placement = layout.placement(in: size, scale: viewScale * entity.scale, locked: resetString ? nil : editorScale)
        editorScale = placement.dimension("scale")
        var key = text
        key.string = ""
        if resetString || editor.attributesKey != key {
            editor.attributesKey = key
            var paragraph = PlatformParagraph()
            paragraph.alignment = text.alignment.platformAlignment
            var attributes: [NSAttributedString.Key: Any] = [.font: text.font.font(size: placement.dimension("size")),
                .foregroundColor: layout.color.ink, .paragraphStyle: paragraph.attribute]
            if case let .record(shade) = placement["shade"] {
                attributes[PlatformTextShadow.key] = PlatformTextShadow(color: PlatformColor.black.withAlphaComponent(shade.dimension("alpha")),
                    offset: CGSize(width: 0, height: shade.dimension("y")), blur: shade.dimension("blur")).attribute
            }
            content.linePadding = placement.dimension("padding")
            input.caretColor = layout.metrics.layoutName("cursor") == "accent" ? nightAccentPalette.accent : .white
            input.defaultAttributes = attributes
            if resetString {
                content.text.setAttributedString(NSAttributedString(string: text.string, attributes: attributes))
                input.setSelectedRange(NSRange(location: content.text.length, length: 0))
            } else {
                content.text.setAttributes(attributes, range: NSRange(location: 0, length: content.text.length))
            }
            input.typingAttributes = attributes
        }

        let rect = placement.frame("frame")
        content.size = CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude)
        input.surface.frame = hostRect(rect)
        caption?.layer.removeFromSuperlayer()
        caption = EditImageCanvasTextLayout.caption(text, fragments: EditImageCanvasTextLayout.lineFragments(content.lineFragments), size: rect.size, unit: placement.dimension("unit"), scale: System.backingScale)
        if let layer = caption?.layer {
            layer.position = rect.origin
            (captions.nativeContent as? LoomPlatformLayer)?.addSublayer(layer)
        }
        input.redraw(afterEdit: false)
    }

    private func stopEditor() {
        if let editor = textEditor, let window = host?.window, window.focusTarget === editor.responder { window.makeFirstResponder(nil) }
        textEditor?.input.surface.removeFromSuperview()
        textEditor = nil
        caption?.layer.removeFromSuperlayer()
        caption = nil
    }

    func pointer(_ phase: String, at point: CGPoint) {
        let event = Platform.current.input.currentEvent
        switch phase {
        case "down": press(at: point, clickCount: event?.clickCount ?? 1)
        case "drag": drag(to: point)
        case "up": release(event: event)
        case "menu": secondaryPress(at: point, event: event)
        default: break
        }
    }

    private func send(_ command: EditImageCanvasCommand, at point: CGPoint, event: PlatformInputEvent? = nil) {
        var words = EditImageCanvasWords()
        words.add(point)
        session?.send(command, words, event: event)
    }

    func press(at point: CGPoint, clickCount: Int = 1) {
        guard let session else { return }
        fillTimer = nil
        var words = EditImageCanvasWords()
        words.add(point)
        words.add(clickCount)
        words.words.append(session.nextNumber())
        session.send(.down, words)
        guard drawView.activeTouch != nil else { return }

        let timer = Timer(fire: Date(timeIntervalSinceNow: 0.7), interval: 0.7, repeats: false) { [weak self] _ in
            self?.fillCanvas()
        }
        fillTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func fillCanvas() {
        fillTimer = nil
        guard let session else { return }
        var words = EditImageCanvasWords()
        words.words.append(session.nextNumber())
        session.send(.hold, words)
    }

    func addPoint(_ point: CGPoint) {
        fillTimer = nil
        drawView.activeTouch?.addPoint(point)
        drawView.updateStroke()
    }

    func drag(to point: CGPoint) {
        send(.drag, at: point)
    }

    func release(event: PlatformInputEvent? = nil) {
        fillTimer = nil
        session?.send(.up, event: event)
    }

    func secondaryPress(at point: CGPoint, event: PlatformInputEvent?) {
        send(.menu, at: point, event: event)
    }

    func magnify(_ magnification: CGFloat, at point: CGPoint, ended: Bool) {
        var words = EditImageCanvasWords()
        words.add(magnification)
        words.add(point)
        words.add(ended)
        session?.send(.pinch, words)
    }

    func rotate(_ degrees: CGFloat, ended: Bool) {
        var words = EditImageCanvasWords()
        words.add(degrees)
        words.add(ended)
        session?.send(.twist, words)
    }

    func scroll(_ dx: CGFloat, _ dy: CGFloat) {
        var words = EditImageCanvasWords()
        words.add(dx, dy)
        session?.send(.pan, words)
    }

    func makeSnapshot(image: LoomPixelImage, state: EditImageCanvasState) -> LoomPixelImage? {
        let size = contentFrame.size
        guard size.width > 0, size.height > 0 else { return nil }
        let media = EditImageCanvasMedia(photo: image)
        media.blurImage = drawView.blurImage
        guard let sampling = media.makeSurface(size: size, scale: 1, sampling: true) else { return nil }
        media.update(state)
        return LoomArtwork.image(of: sampling, space: deviceColorSpace)
    }
}

final class EditImageCanvasAnimatedPhoto: LoomHostedArtwork {
    private final class Still: SimpleLayer {
        var place: (() -> Void)?
        override func layoutSublayers() { place?() }
    }

    let media = EditImageCanvasMedia()
    private(set) var stickers: LoomLayerHost?
    private var size = CGSize.zero
    private let still = Still()

    init() {
        super.init(still)
        still.contentsGravity = .resizeAspect
        still.place = { [weak self] in self?.place() }
    }

    func show(_ photo: LoomPixelImage, _ entities: [EditImageCanvasEntity]) {
        guard let stickers = media.overlay(entities, size: photo.size, scale: still.contentsScale) else { return }
        (self.stickers, size) = (stickers, photo.size)
        withoutLayerActions {
            still.contents = photo
            still.addSublayer(stickers.layer)
            place()
        }
        media.animator.update(entities: entities.filter { $0.sticker != nil }, width: photo.size.width)
    }

    private func place() {
        guard let stickers, still.bounds.width > 0, still.bounds.height > 0 else { return }
        let fit = min(still.bounds.width / size.width, still.bounds.height / size.height), fitted = CGSize(width: size.width * fit, height: size.height * fit)
        withoutLayerActions {
            stickers.scale = still.contentsScale
            media.resize(fitted)
            stickers.layer.position = CGPoint(x: (still.bounds.width - fitted.width) / 2, y: (still.bounds.height - fitted.height) / 2)
        }
    }

    override func playbackChanged() { media.animator.isActive = isPlayable }
}

private final class EditImageCanvasStage: LoomSlotArtwork {
    var resized: ((CGSize) -> Void)?, played: ((Bool) -> Void)?

    override func playbackChanged() { played?(isPlayable) }
    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) { resized?(size) }
}
