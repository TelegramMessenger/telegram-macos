import LoomAppKit; import PlatformServices
import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import Localization
import LoomCore
import LoomUI

final class ChatInputPlannerEnvironment: LoomEnvironment, LoomTextFontProvider {
    var theme: LoomTheme?

    func localized(_ key: String) -> String { translate(key: key, []) }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        translate(key: key, args.map { value -> CVarArg in
            if case let .int(number) = value { return number }
            return value.text
        })
    }

    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? { theme?.font(FontSpec(style: style, size: size, weight: weight)) }
}

public enum ChatInputPartUpdateTiming { case layout, immediate, coalesced }

public final class ChatInputPartScreen {
    public var onEvent: ((String, [Value]) -> Void)? { didSet { embedded?.onEvent = onEvent } }
    public let kind: String
    public fileprivate(set) var key = ""
    public fileprivate(set) var state: [String: Value]
    fileprivate(set) var revision = 0 { didSet { cachedValue = nil } }
    private var cachedValue: Value?
    public var onRender: (() -> Void)?
    fileprivate var awaitsRender = false
    public var role: String? { didSet { if role != oldValue { document?.scheduleSync() } } }
    public var roleFrame: NSRect? { didSet { if roleFrame != oldValue { document?.scheduleSync() } } }
    public var isAttached: Bool { document != nil }
    fileprivate var appears = false
    public let images: LoomImageSource?
    public let layers: LoomHostedLayerFactory?
    fileprivate weak var document: ChatInputDocumentHost?

    init(kind: String, state: [String: Value], images: LoomImageSource?, layers: LoomHostedLayerFactory? = nil) {
        self.kind = kind
        self.state = state
        self.images = images
        self.layers = layers
    }

    public var prefix: String { key + "." }

    public var value: Value {
        if let cachedValue { return cachedValue }
        let value = Value.record(LoomRecord(state))
        cachedValue = value
        return value
    }

    private(set) var embedded: LoomEmbeddedScreen?
    var documentHost: ChatInputDocumentHost? { document }
    private var make: (([String: Value], NSRect) -> LoomEmbeddedScreen?)?
    private var standaloneFrame = NSRect.zero
    public var canAttach: Bool { !kind.isEmpty }

    public convenience init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, frame: NSRect, state: [String: Value] = [:], images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, layers: LoomHostedLayerFactory? = nil, automaticallyUpdatesAppearance: Bool = true) {
        let kind = source.id.flatMap { ChatInputDocumentKinds.ids[$0] }
        let fallback = kind == nil ? nil : source.id.flatMap(ChatInputDocumentKinds.document)
        let initial = fallback.map { Dictionary(uniqueKeysWithValues: $0.state.map { ($0.name, state[$0.name] ?? $0.initial) }) } ?? state
        self.init(kind: fallback == nil ? "" : kind ?? "", state: initial, images: images, layers: layers)
        standaloneFrame = frame
        make = { state, frame in
            LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame, state: state, images: images, media: media, layers: layers, automaticallyUpdatesAppearance: automaticallyUpdatesAppearance, bundledFallback: fallback)
        }
        if !canAttach, materialize() == nil { return nil }
    }

    public var view: LoomView {
        if let documentHost { return documentHost.view }
        return materialize()!.view
    }

    public var standaloneView: LoomView? { embedded?.view }
    public var theme: LoomTheme? { embedded?.view.theme ?? document?.view.theme }

    public func updateStandaloneFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition = .immediate) {
        standaloneFrame = frame
        if let standaloneView, standaloneView.frame != frame { transition.updateFrame(view: standaloneView, frame: frame) }
    }

    @discardableResult
    func materialize() -> LoomEmbeddedScreen? {
        if let embedded { return embedded }
        guard document == nil, let screen = make?(state, standaloneFrame) else { return nil }
        embedded = screen
        screen.onEvent = onEvent
        screen.view.onUpdate = { [weak self] _ in self?.onRender?() }
        awaitsRender = false
        onRender?()
        return screen
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = [], timing: ChatInputPartUpdateTiming = .layout) -> Bool {
        let changed = ChatInputDocumentKinds.apply(kind: kind, name: name, arguments: arguments, state: &state)
        if changed == true {
            revision += 1
            if embedded == nil {
                awaitsRender = onRender != nil
                document?.partChanged(self, timing: timing)
            }
        }
        return embedded?.handle(name, arguments) ?? (changed != nil)
    }

    public func value(of name: String) -> Value? { embedded?.view.runtime.value(of: name) ?? state[name] }
    public var menuView: LoomView? { embedded?.view ?? document?.view }
    public var menuEvent: PlatformInputEvent? { menuView?.menuEvent }
    public func attach(to document: ChatInputDocumentHost, role: String, frame: NSRect? = nil, animated: Bool = false) {
        guard canAttach else { return }
        if let standaloneView {
            standaloneFrame = standaloneView.frame
            standaloneView.removeFromSuperview()
            embedded = nil
        }
        roleFrame = frame
        self.role = role
        document.attach(self, animated: animated)
    }

    public func detach(fade: Double = 0) { document?.detach(self, fade: fade) }

    func elementRegion(_ id: String, requireWindow: Bool = false, skipHidden: Bool = false) -> InteractionContentAnchor.Region? {
        guard let (view, prefix) = presenter, !requireWindow || view.window != nil,
              let element = view.element(id: prefix + id), !skipHidden || !element.style.hidden else { return nil }
        let rect = view.rect(of: element)
        return rect.intersects(view.visibleRect) ? InteractionContentAnchor.Region(view: view, rect: rect) : nil
    }

    func tooltip(_ text: String, at id: String) {
        guard let (view, prefix) = presenter else { return }
        view.handle("showInputTooltip", [.string(prefix + id), .string(text)])
    }

    public var partRegion: InteractionContentAnchor.Region? {
        if let embedded { return InteractionContentAnchor.Region(view: embedded.view, rect: embedded.view.bounds) }
        return document?.region(for: self)
    }

    public func buttonMorphRegion(circular: Bool = false, onHold: ((Bool) -> Void)? = nil) -> ModalMorphRegion? {
        guard let presenter, presenter.view.window != nil, !presenter.view.isHiddenOrHasHiddenAncestor,
              let element = presenter.view.element(id: presenter.prefix + "button") else { return nil }
        let rect = presenter.view.rect(of: element)
        guard !rect.isEmpty else { return nil }
        let radius = circular ? min(rect.width, rect.height) / 2 : 0
        return ModalMorphRegion(view: presenter.view, rect: rect, cornerRadius: radius, onHold: onHold)
    }

    public var presenter: (view: LoomView, prefix: String)? {
        if let embedded { return (embedded.view, "") }
        return document.map { ($0.view, prefix) }
    }

    public func performPresentationUpdate(appearance: Appearance, _ changes: (LoomTheme) -> Void) {
        if let theme = document?.view.theme { changes(theme) }
        else { materialize()?.performPresentationUpdate(appearance: appearance, changes) }
    }

    public func updateNow() { embedded?.view.updateNow() }
}

typealias ChatInputPressTransform = CATransform3D
typealias ChatInputGlassPress = (ChatInputPressTransform?, LoomGlassPressMotion) -> Void

var composerNow: Value { .double(PlatformClock.now) }

final class ChatInputGlassDrag {
    var press: ChatInputGlassPress?
    var size: () -> NSSize = { NSMakeSize(40, 40) }
    private var active = false

    func drag(_ dx: CGFloat, _ dy: CGFloat, _ ended: Bool) {
        guard let press else { return }
        if ended {
            active = false
            press(nil, .liftOff)
            return
        }
        if !active {
            active = true
            press(LoomView.glassPressTransform(size: size(), stretch: .zero), .liftOn)
        }
        press(LoomView.glassPressTransform(size: size(), stretch: CGPoint(x: dx, y: dy)), .immediate)
    }
}

public final class ChatInputDocumentHost {
    public let screen: LoomEmbeddedScreen
    public var fieldView: LoomView { fieldControl.surface }
    private let fieldControl: ChatInputDocumentTextControl
    private let images: ChatInputDocumentImages
    private var mountedSize: NSSize
    private var registered: [ChatInputPartScreen] = []
    private var layerSources: [LoomHostedLayerFactory] = []

    private static let stackRoles: Set<String> = ["accessory", "chips", "staged", "expand"]
    private var exits: [String: Double] = [:]
    private var keyCounter = 0
    private var lastPlacements: [Value?] = []
    private var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.input")
    private var skinObserver: NSObjectProtocol?
    weak var rootGlass: ChatInputRootGlassLoomHost?
    public private(set) var syncScheduled = false
    private var syncEnqueued = false, syncing = false, rendered = false
    private var batchDepth = 0, syncAfterBatch = false
    private var pendingMotion: ChatInputDocumentMotion?
    var extraSlots: (() -> Value)?
    var onStage: ((Bool) -> Void)?
    public var onPartsChange: (() -> Void)?
    private var requestedOverhang: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var reservedRootHeight: CGFloat?
    public private(set) var overhang: CGFloat = 0
    var onBoost: ((Int32) -> Void)?
    var onEffectMenu: ((String, Bool) -> Void)?
    var planningRuntime: LoomRuntime { screen.view.runtime }
    var textLock: LoomRecord? { didSet { if textLock != oldValue { scheduleSync() } } }
    public var view: LoomView { screen.view }

    public var composerBounds: NSRect { NSRect(origin: .zero, size: mountedSize) }

    public var composerFrame: NSRect {
        let frame = view.frame
        let y = view.superview?.isFlipped != false ? frame.maxY - mountedSize.height : frame.minY
        return NSRect(origin: NSPoint(x: frame.minX, y: y), size: mountedSize)
    }

    public var composerCanvasBounds: NSRect { NSRect(x: 0, y: overhang, width: composerBounds.width, height: composerBounds.height) }

    public func canvasRect(forComposer rect: NSRect) -> NSRect {
        NSRect(x: rect.minX, y: composerCanvasBounds.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    func composerRect(forCanvas rect: NSRect) -> NSRect { canvasRect(forComposer: rect) }

    private func canvasFrame(forComposer frame: NSRect) -> NSRect {
        let flipped = view.superview?.isFlipped != false
        return NSRect(x: frame.minX, y: flipped ? frame.maxY - documentHeight : frame.minY,
                      width: frame.width, height: documentHeight)
    }

    private var canvasFrame: NSRect { canvasFrame(forComposer: composerFrame) }

    public func placeComposer(frame: NSRect, transition: ContainedViewLayoutTransition) {
        mountedSize = frame.size
        reserveDocumentHeight()
        let target = canvasFrame(forComposer: frame)
        if view.frame != target { transition.updateFrame(view: view, frame: target) }
    }
    private var canvas: LoomRecord {
        ["w": loomD(mountedSize.width), "h": loomD(documentHeight), "top": loomD(overhang), "tint": rootGlass?.tint ?? .null,
         "appearance": .string(rootGlass?.appearance ?? ""), "extra": extraSlots?() ?? .null, "lock": textLock.map(Value.record) ?? .null]
    }

    func placement(_ role: String) -> LoomRecord? {
        guard case let .record(placements)? = planningRuntime.value(of: "placements"), case let .record(placement)? = placements[role] else { return nil }
        return placement
    }

    var composerFieldFrame: NSRect? { placement("field").map { $0.inputFrame("frame") } }

    private func syncFieldFrame() {
        if let field = composerFieldFrame { fieldView.frame = physical(field.offsetBy(dx: 0, dy: overhang)) }
    }

    private func skinChanged() {
        let next = LoomSkinHost.chatMetrics(for: "chat.input")
        guard next != stripMetrics else { return }
        stripMetrics = next
        ChatInputRootPlanner.shared.invalidate()
        planningRuntime.set("stripMetrics", next)
    }

    @discardableResult
    private func reserveDocumentHeight() -> Bool {
        let viewportHeight = view.window?.contentView?.bounds.height ?? view.superview?.bounds.height ?? 0
        let height = composerBounds.height
        let composerKeptHeight = reservedRootHeight == height
        reservedRootHeight = height
        documentHeight = max(height + requestedOverhang, viewportHeight)
        let next = documentHeight - height
        guard next != overhang else { return false }
        overhang = next
        if composerKeptHeight { moveCanvas() }
        return true
    }

    private func moveCanvas() {
        syncFieldFrame()
        guard rendered else { return }
        inCATransaction(animated: false) {
            planningRuntime.handle("composerShift", [.record(canvas)])
            screen.view.frame = canvasFrame
            screen.view.updateNow()
            planningRuntime.handle("composerSettle")
            screen.view.updateNow()
        }
    }

    public convenience init?(context: any AccountContextProtocol, frame: NSRect, textView: InputEditingSession) {
        guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: base, frame: frame, textView: textView)
    }

    public init?(environment base: LoomUIEnvironment, frame: NSRect, textView: InputEditingSession) {
        guard ChatInputDocumentKinds.hasRequiredDocuments(),
              let fieldControl = ChatInputDocumentTextControl(editor: textView) else { return nil }
        let environment = LoomUIEnvironment(overrides: base.resolver.directory, signer: base.resolver.signer, requireSignatures: base.resolver.requireSignatures, overrideTrust: base.resolver.overrideTrust) { [weak fieldControl] in
            var context = base.tracksTheme ? base.refreshTheme() : base.context
            ChatInputDocumentHost.wrap(&context, control: fieldControl)
            return context
        }
        let images = ChatInputDocumentImages()
        weak var owner: ChatInputDocumentHost?
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.input", bundle: ChatInputPanelBundle.bundle), environment: environment, account: nil, frame: frame, state: [:], images: images, layers: { element in
            owner?.layerSources.lazy.compactMap { $0(element) }.first
        }, rendersInitially: false) else { return nil }
        self.screen = screen
        self.images = images
        self.fieldControl = fieldControl
        self.mountedSize = frame.size
        owner = self
        screen.view.keepsLayoutOnResize = true
        screen.view.acceptsFocus = false
        screen.view.onUpdate = { [weak self] _ in self?.notifyRenderedParts() }
        screen.view.externalGlassPress = { [weak self] element, transform, motion in
            self?.pressGlass(from: element, transform: transform, motion: motion) ?? false
        }
        screen.view.addSubview(fieldView)
        if stripMetrics != .record(LoomRecord()) { planningRuntime.set("stripMetrics", stripMetrics) }
        screen.onEvent = { [weak self] name, args in
            if name == "boost" {
                if let count = args.first?.asInt.flatMap(Int32.init(exactly:)) { self?.onBoost?(count) }
            } else if name.hasPrefix("part"), let key = args.first?.asString {
                self?.registered.first { $0.key == key }?.onEvent?(name, args)
            } else if name == "effectMenu", let key = args.first?.asString {
                self?.onEffectMenu?(key, args.dropFirst().first?.isTruthy == true)
            } else if name == "composerStaged" {
                self?.onStage?(args.first == .bool(true))
            } else {
                ChatInputRootPlanner.shared.receive(name, args)
            }
        }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.skinChanged()
        }
    }

    deinit { if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) } }

    static func wrap(_ context: inout LoomUIContext, control: ChatInputDocumentTextControl?) {
        let make = context.makeNativeControl, measure = context.measureNativeControl, preview = context.previewNativeControl
        context.nativeControls.insert(.textField)
        context.makeNativeControl = { [weak control] element, changed in
            element.kind == .textField && element.style.id == "chat.input.text" ? control : make?(element, changed)
        }
        context.measureNativeControl = { [weak control] element, width in
            element.kind == .textField && element.style.id == "chat.input.text" ? control?.surface.frame.size : measure?(element, width)
        }
        context.previewNativeControl = { element, size, scale in
            element.kind == .textField && element.style.id == "chat.input.text" ? nil : preview?(element, size, scale)
        }
    }

    public func updateTextEditor(frame: NSRect, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        fieldControl.updateEditor(frame: frame, textHeight: textHeight, transition: transition)
    }

    func place(overlays: Value? = nil, transition: ContainedViewLayoutTransition? = nil) {
        if let overlays { planningRuntime.handle("composerOverlays", [overlays]) }
        let next = ["placements", "overlays"].map(planningRuntime.value(of:)), changed = next != lastPlacements
        lastPlacements = next
        guard let transition else {
            if changed { scheduleSync() }
            return
        }
        reserveDocumentHeight()
        if let field = placement("field") {
            if let layer = fieldView.layer {
                if layer.cornerRadius != field.length("radius") { layer.cornerRadius = field.length("radius") }
                if !layer.masksToBounds { layer.masksToBounds = true }
            }
            let target = physical(field.inputFrame("frame").offsetBy(dx: 0, dy: overhang))
            if fieldView.frame != target {
                if fieldView.frame == .zero || !transition.isAnimated { fieldView.frame = target } else { transition.updateFrame(view: fieldView, frame: target) }
                fieldView.layer?.dropStaleMoves()
            }
        }
        sync(transition: transition)
    }

    public func viewportChanged() {
        guard reserveDocumentHeight() else { return }
        syncFieldFrame()
        scheduleSync()
    }

    public func setOverhang(_ value: CGFloat) {
        guard requestedOverhang != value else { return }
        requestedOverhang = value
        viewportChanged()
    }

    public func hasPart(kind: String) -> Bool { registered.contains { $0.kind == kind } }

    public func attach(_ part: ChatInputPartScreen, animated: Bool) {
        guard part.document !== self else { return }
        part.document?.unregister(part)
        keyCounter += 1
        let role = part.role.flatMap { Self.stackRoles.contains($0) ? $0 : nil } ?? "k\(keyCounter)"
        part.key = registered.contains { $0.key == role } ? "k\(keyCounter)" : role
        part.appears = animated
        part.document = self
        registered.append(part)
        registrationChanged()
        onPartsChange?()
    }

    public func detach(_ part: ChatInputPartScreen, fade: Double) {
        guard part.document === self else { return }
        if fade > 0 { exits[part.key] = fade }
        unregister(part)
        onPartsChange?()
    }

    private func unregister(_ part: ChatInputPartScreen) {
        registered.removeAll { $0 === part }
        part.document = nil
        registrationChanged()
    }

    private func registrationChanged() {
        images.sources = registered.compactMap(\.images)
        layerSources = registered.compactMap(\.layers)
        scheduleSync()
    }

    public func scheduleSync() {
        syncScheduled = true
        enqueueSync()
    }

    private func enqueueSync() {
        guard batchDepth == 0, !syncing, syncScheduled, !syncEnqueued else { return }
        syncEnqueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.syncEnqueued = false
            guard self.syncScheduled else { return }
            self.sync(motion: nil)
        }
    }

    public func batch(_ changes: () -> Void) {
        batchDepth += 1
        changes()
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        guard syncAfterBatch else { return enqueueSync() }
        let motion = pendingMotion
        syncAfterBatch = false
        pendingMotion = nil
        sync(motion: motion)
    }

    private func flush() {
        let view = screen.view
        let frame = canvasFrame
        if view.frame != frame { view.frame = frame }
        if view.hasPendingUpdate { view.updateNow() }
    }

    func row(_ part: ChatInputPartScreen) -> LoomRecord? {
        planningRuntime.value(of: "parts")?.asList?.lazy.compactMap { value -> LoomRecord? in
            guard case let .record(row) = value, row["key"]?.asString == part.key else { return nil }
            return row
        }.first
    }

    private func notifyRenderedParts() {
        for part in registered where part.awaitsRender && row(part)?["st"] == part.value {
            part.awaitsRender = false
            part.onRender?()
        }
    }

    public func sync(transition: ContainedViewLayoutTransition) { sync(motion: transition.isAnimated ? ChatInputDocumentMotion(transition) : nil) }

    public func sync(motion: ChatInputDocumentMotion?) {
        if batchDepth > 0 {
            syncAfterBatch = true
            pendingMotion = motion ?? pendingMotion
            return
        }
        guard !syncing else { return }
        if reserveDocumentHeight() { syncFieldFrame() }
        syncScheduled = false
        syncing = true
        defer { syncing = false; enqueueSync() }
        rendered = true
        let input = canvas.merging([
            "motion": motion?.record ?? .null, "exits": .record(LoomRecord(exits.mapValues(Value.double))),
            "parts": .list(registered.map { part in
                ["key": .string(part.key), "kind": .string(part.kind), "role": part.role.map(Value.string) ?? .null, "st": part.value,
                 "frame": part.roleFrame.map(ChatInputRootPlanner.rectValue) ?? .null, "appears": .bool(part.appears)]
            })
        ])
        exits.removeAll(keepingCapacity: true)
        let plan = ChatInputRootPlanner.shared.resolve("composerSync", [.record(input)], document: self, cache: false)
        if plan["seeded"] == .bool(true) {
            inCATransaction(animated: false, flush)
            planningRuntime.handle("composerSettle")
        }
        if let keys = plan["keys"]?.asList { for part in registered where part.appears && keys.contains(.string(part.key)) { part.appears = false } }
        fieldView.isHidden = plan["visible"] != .bool(true)
        if case let .record(fade)? = plan["fade"] { fieldControl.fade(fade) }
        flush()
    }

    @discardableResult
    func drive(_ name: String, _ args: [Value]) -> LoomRecord {
        let plan = ChatInputRootPlanner.shared.resolve(name, args, document: self, cache: false), live = rendered && !syncing
        if plan["seeded"] == .bool(true) {
            if live { inCATransaction(animated: false, flush) }
            planningRuntime.handle("composerSettle")
        }
        if live, !view.hasPendingUpdate { return plan }
        if live, batchDepth == 0, !syncScheduled { inCATransaction(animated: plan["animated"] == .bool(true), flush) } else { scheduleSync() }
        return plan
    }

    func pasteIntoDisallow() {
        planningRuntime.handle("disallowTap", [.bool(true)])
    }

    fileprivate func region(for part: ChatInputPartScreen) -> InteractionContentAnchor.Region? {
        guard let row = row(part) else { return nil }
        let rect = NSRect(x: row.length("x"), y: row.length("y"), width: row.length("w"), height: row.length("h"))
        guard !rect.isEmpty else { return nil }
        return InteractionContentAnchor.Region(view: view, rect: rect)
    }

    fileprivate func partChanged(_ part: ChatInputPartScreen, timing: ChatInputPartUpdateTiming) {
        guard !syncing, timing == .immediate || (batchDepth == 0 && !syncScheduled),
              planningRuntime.applyListOps("parts", [.patch(key: .string(part.key), fields: ["st": part.value])]) else { return scheduleSync() }
        if timing != .coalesced { flush() }
    }

    func glassChanged(immediate: Bool) {
        guard !syncing, immediate || (batchDepth == 0 && !syncScheduled) else { return scheduleSync() }
        planningRuntime.handle("composerGlassGroup", [.record(canvas)])
        flush()
    }

    private func pressGlass(from element: Element, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard let rootGlass else { return false }
        var current: Element? = element
        while let e = current {
            let id = e.style.id
            if id.hasSuffix(".box"), let part = registered.first(where: { $0.prefix + "box" == id }), let role = part.role {
                guard case let .record(targets)? = planningRuntime.value(of: "glassPressTargets"),
                      let slot = ChatInputRootGlassLoomHost.Slot.allCases.first(where: { $0.id == targets[role]?.asString }) else { return false }
                rootGlass.press(slot, transform: transform, motion: motion)
                return true
            }
            current = e.parent
        }
        return false
    }

    public func pressContent(roles: Set<String>, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        for part in registered where part.role.map(roles.contains) == true {
            screen.view.pressGlass(id: part.prefix + "icon", transform: transform, motion: motion)
        }
    }

    func allowsHit(at point: NSPoint, viewport: NSRect?) -> Bool {
        if let viewport, let parent = view.superview,
           !parent.isMousePoint(view.convert(point, to: parent), in: viewport) { return false }
        if composerCanvasBounds.contains(point) { return true }
        return liveCanvasBounds.contains(point) && view.interactiveElement(at: point) != nil
    }

    private var liveCanvasBounds: NSRect {
        NSRect(x: 0, y: overhang - requestedOverhang, width: composerBounds.width,
               height: composerBounds.height + requestedOverhang)
    }

    private func physical(_ rect: NSRect) -> NSRect {
        let view = screen.view
        guard view.userInterfaceLayoutDirection == .rightToLeft else { return rect }
        return NSRect(x: view.bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    public func fieldContains(_ local: NSPoint) -> Bool {
        guard !fieldView.isHidden else { return false }
        return fieldView.frame.contains(local)
    }
}
