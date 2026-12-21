import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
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

    func loomTextFont(style: String, weight: String?, size: CGFloat?) -> NSFont? { theme?.font(FontSpec(style: style, size: size, weight: weight)) }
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
    public var role: String? { didSet { if role != oldValue { document?.partOrderChanged() } } }
    public var roleFrame: NSRect? { didSet { if roleFrame != oldValue { document?.rowStructureChanged() } } }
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
    private(set) var standaloneHidden = false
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

    public var view: NSView {
        if let documentHost { return documentHost.view }
        return materialize()!.view
    }

    public var standaloneView: LoomView? { embedded?.view }
    public var theme: LoomTheme? { embedded?.view.theme ?? document?.view.theme }

    public func updateStandaloneFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition = .immediate) {
        standaloneFrame = frame
        if let standaloneView, standaloneView.frame != frame { transition.updateFrame(view: standaloneView, frame: frame) }
    }

    func setStandaloneHidden(_ hidden: Bool) {
        standaloneHidden = hidden
        standaloneView?.isHidden = hidden
    }

    @discardableResult
    func materialize() -> LoomEmbeddedScreen? {
        if let embedded { return embedded }
        guard document == nil, let screen = make?(state, standaloneFrame) else { return nil }
        screen.view.isHidden = standaloneHidden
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
    public var menuEvent: NSEvent? { menuView?.menuEvent }
    public func attach(to document: ChatInputDocumentHost, role: String, frame: NSRect? = nil, animated: Bool = false) {
        guard canAttach else { return }
        if let standaloneView {
            standaloneFrame = standaloneView.frame
            standaloneHidden = standaloneView.isHidden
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

final class ChatInputGlassDrag {
    init() {}
    var press: ((CATransform3D?, LoomGlassPressMotion) -> Void)?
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
    private var orderedParts: [ChatInputPartScreen]?
    private var layerSources: [LoomHostedLayerFactory] = []

    private var order: [String] = []
    private struct RowInputs: Equatable {
        let revision: Int
        let placement: ChatInputDocumentPlacement
        let frame: NSRect?
        let overhang: CGFloat
    }
    private var rows: [String: Value] = [:]
    private var rowInputs: [String: RowInputs] = [:]
    private var needsRowComposition = true
    private var lingering: [String: Value] = [:]
    private var pendingExits: [String: Double] = [:]
    private var keyCounter = 0
    private var lastField: NSRect?
    private var lastFieldFade: Value = .null
    private var lastDocumentSize: NSSize?
    private var lastDocumentTop: CGFloat?
    private var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.input")
    private var skinObserver: NSObjectProtocol?
    private struct GlassInputs: Equatable {
        let size: NSSize
        var overhang: CGFloat
        let tint, appearance, root: Value
        let placement: ChatInputDocumentPlacement?
        let slots: Value
    }
    private var lastGlass: GlassInputs?
    weak var rootGlass: ChatInputRootGlassLoomHost?
    private var layoutMotion: ChatInputDocumentMotion?
    public private(set) var syncScheduled = false
    private var syncEnqueued = false, syncing = false
    private var batchDepth = 0, syncAfterBatch = false
    private var pendingMotion: ChatInputDocumentMotion?
    var extraSlots: (() -> Value)?
    public var onPartsChange: (() -> Void)?
    private var requestedOverhang: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var reservedRootHeight: CGFloat?
    public private(set) var overhang: CGFloat = 0
    var onBoost: ((Int32) -> Void)?
    var onEffectMenu: ((String, Bool) -> Void)?
    var planningRuntime: LoomRuntime { screen.view.runtime }
    var textLock: LoomRecord? { didSet { if textLock != oldValue { scheduleSync() } } }
    private var lastLock: LoomRecord?
    private var lastLockFrame: NSRect?
    private var placements: [String: ChatInputDocumentPlacement] = [:]
    private var placementOrder: [String] = []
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
    private static let enteringRoles: Set<String> = ["accessory", "keyboard"]
    private static let defaultGlassTint: Value = .list([.double(1), .double(1), .double(1), .double(0.4)])

    private func collapsed(_ row: Value, duration: Double?) -> Value? {
        guard case let .record(record) = row, record["kind"] == "accessory" else { return nil }
        let result = ChatInputRootPlanner.shared.resolve("partCollapse", [row, duration.map(Value.double) ?? .null], document: self, cache: false)
        return result["ch"] == nil ? nil : .record(result)
    }

    private func syncFieldFrame() {
        if let field = placements["field"] { fieldView.frame = physical(field.frame.offsetBy(dx: 0, dy: overhang)) }
    }

    private func updateDocumentSize(_ size: NSSize, motion: ChatInputDocumentMotion? = nil) {
        guard size != lastDocumentSize || overhang != lastDocumentTop else { return }
        lastDocumentSize = size
        lastDocumentTop = overhang
        let move = motion ?? .immediate
        planningRuntime.handle("document", [.record(LoomRecord(["on": .bool(true), "w": loomD(size.width), "h": loomD(size.height), "top": loomD(overhang), "d": .double(move.duration), "c": .string(move.curve)]))])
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
        let shift = next - overhang
        overhang = next
        needsRowComposition = true
        if composerKeptHeight { moveCanvas(by: shift) }
        return true
    }

    private static func shifted(_ row: Value, by delta: CGFloat, immediate: Bool) -> Value {
        guard case var .record(record) = row else { return row }
        for key in ["y", "cy"] {
            if let value = record[key]?.asDouble { record[key] = .double(value + Double(delta)) }
        }
        if immediate { record["d"] = .double(0) }
        return .record(record)
    }

    private func moveCanvas(by delta: CGFloat) {
        guard delta != 0 else { return }
        syncFieldFrame()
        guard !rows.isEmpty || lastGlass != nil else { return }
        inCATransaction(animated: false) {
            let size = NSSize(width: composerBounds.width, height: documentHeight)
            updateDocumentSize(size)
            if !rows.isEmpty {
                planningRuntime.handle("parts", [.list(order.compactMap { rows[$0].map { Self.shifted($0, by: delta, immediate: true) } })])
                rows = rows.mapValues { Self.shifted($0, by: delta, immediate: false) }
                lingering = lingering.mapValues { Self.shifted($0, by: delta, immediate: false) }
            }
            lastGlass?.overhang = overhang
            let glass = lastGlass
            if let glass { pushGlass(glass, immediate: true) }
            screen.view.frame = canvasFrame
            screen.view.updateNow()
            if !rows.isEmpty { planningRuntime.handle("parts", [.list(order.compactMap { rows[$0] })]) }
            if let glass { pushGlass(glass) }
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

    func place(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]? = nil, transition: ContainedViewLayoutTransition) {
        var next = next
        if transition.isAnimated {
            for role in Self.enteringRoles {
                if let start = placements[role]?.start, next[role] != nil, next[role]?.start == nil { next[role]?.start = start }
            }
        }
        reserveDocumentHeight()
        if replacePlacements(next, order: nextOrder) { needsRowComposition = true }
        if let field = next["field"] {
            if let layer = fieldView.layer {
                if layer.cornerRadius != field.radius { layer.cornerRadius = field.radius }
                if !layer.masksToBounds { layer.masksToBounds = true }
            }
            let target = physical(field.frame.offsetBy(dx: 0, dy: overhang))
            if fieldView.frame != target {
                if fieldView.frame == .zero || !transition.isAnimated { fieldView.frame = target } else { transition.updateFrame(view: fieldView, frame: target) }
                if let layer = fieldView.layer { ChatInputDocumentGeometry.dropStaleMoves(layer) }
            }
        }
        sync(transition: transition)
    }

    public func viewportChanged() {
        guard reserveDocumentHeight() else { return }
        syncFieldFrame()
        rowStructureChanged()
    }

    public func setOverhang(_ value: CGFloat) {
        guard requestedOverhang != value else { return }
        requestedOverhang = value
        viewportChanged()
    }

    public func hasPart(kind: String) -> Bool { registered.contains { $0.kind == kind } }

    func setPlacements(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]? = nil) {
        if replacePlacements(next, order: nextOrder) { rowStructureChanged() }
    }

    private func replacePlacements(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]?) -> Bool {
        guard placements != next || (nextOrder.map { $0 != placementOrder } ?? false) else { return false }
        placements = next
        if let nextOrder, nextOrder != placementOrder { placementOrder = nextOrder; orderedParts = nil }
        return true
    }

    func placement(_ role: String) -> ChatInputDocumentPlacement? { placements[role] }

    public func attach(_ part: ChatInputPartScreen, animated: Bool) {
        guard part.document !== self else { return }
        part.document?.unregister(part)
        keyCounter += 1
        part.key = "k\(keyCounter)"
        part.appears = animated
        part.document = self
        registered.append(part)
        registrationChanged()
        onPartsChange?()
    }

    public func detach(_ part: ChatInputPartScreen, fade: Double) {
        guard part.document === self else { return }
        if fade > 0, rows[part.key] != nil { pendingExits[part.key] = fade }
        unregister(part)
        onPartsChange?()
    }

    private func unregister(_ part: ChatInputPartScreen) {
        rowInputs[part.key] = nil
        registered.removeAll { $0 === part }
        part.document = nil
        registrationChanged()
    }

    private func registrationChanged() {
        images.sources = registered.compactMap(\.images)
        layerSources = registered.compactMap(\.layers)
        partOrderChanged()
    }

    fileprivate func rowStructureChanged() {
        needsRowComposition = true
        scheduleSync()
    }

    fileprivate func partOrderChanged() {
        orderedParts = nil
        rowStructureChanged()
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

    private func notifyRenderedParts() {
        for part in registered where part.awaitsRender {
            guard case let .record(row)? = rows[part.key], row["st"] == part.value else { continue }
            part.awaitsRender = false
            part.onRender?()
        }
    }

    private func syncField() {
        let placed = placements["field"]
        let visible = placed.map { !$0.hidden } ?? false
        if fieldView.isHidden == visible { fieldView.isHidden = !visible }
        if let placed {
            let fade = ChatInputRootPlanner.shared.resolve("editorFade", [.record(placed.fields), lastFieldFade], document: self)
            if !fade.isEmpty, lastFieldFade != .record(fade) {
                lastFieldFade = .record(fade)
                fieldControl.fade(fade)
            }
        }
        let rect = placed.map { $0.frame.offsetBy(dx: 0, dy: overhang) } ?? physical(fieldView.frame)
        guard rect != lastField else { return }
        lastField = rect
        planningRuntime.handle("field", [.record(LoomRecord(["on": .bool(true), "x": loomD(rect.minX), "y": loomD(rect.minY), "w": loomD(rect.width), "h": loomD(rect.height)]))])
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
        updateDocumentSize(NSSize(width: composerBounds.width, height: documentHeight), motion: motion)
        layoutMotion = motion
        if needsRowComposition {
            needsRowComposition = false
            composeRows(motion: motion)
        } else {
            var ops: [LoomListOp] = []
            for part in registered {
                guard let inputs = rowInputs[part.key], inputs.revision != part.revision,
                      let updated = row(part, motion: motion), updated.changed, rows[part.key] != updated.value else { continue }
                rows[part.key] = updated.value
                ops.append(.update(key: .string(part.key), record: updated.value))
            }
            apply(ops)
        }
        pushGlass()
        syncField()
        syncDisallow()
        flush()
    }

    private func composeRows(motion: ChatInputDocumentMotion?) {
        if orderedParts == nil {
            orderedParts = placementOrder.flatMap { role in registered.filter { $0.role == role } }
        }
        var nextOrder: [String] = [], changed = Set<String>()
        var nextRows: [String: Value] = [:], seeds: [String: Value] = [:], entering: [String: Value] = [:]
        for part in orderedParts ?? [] {
            let key = part.key
            guard nextRows[key] == nil, let item = row(part, motion: motion) else { continue }
            nextOrder.append(key)
            nextRows[key] = item.value
            if item.changed { changed.insert(key) }
            guard let seed = item.seed, seed != .null else { continue }
            if rows[key] == nil { entering[key] = seed } else { seeds[key] = seed }
        }
        for (role, placement) in placements where placement.start != nil { placements[role]?.start = nil }
        for (key, duration) in pendingExits {
            guard let current = rows[key] else { continue }
            if let collapsed = collapsed(current, duration: duration) {
                lingering[key] = collapsed
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                    guard let self, self.lingering.removeValue(forKey: key) != nil else { return }
                    self.rowStructureChanged()
                }
                continue
            }
            guard case var .record(record) = current else { continue }
            record["exit"] = .double(duration)
            seeds[key] = .record(record)
        }
        pendingExits.removeAll(keepingCapacity: true)
        for (key, record) in lingering where nextRows[key] == nil {
            nextOrder.insert(key, at: order.firstIndex(of: key).map { min($0, nextOrder.count) } ?? nextOrder.count)
            nextRows[key] = record
            changed.insert(key)
        }
        push(order: nextOrder, rows: nextRows, entering: entering, seeds: seeds, changed: changed)
        if rowInputs.count > rows.count { rowInputs = rowInputs.filter { rows[$0.key] != nil } }
    }

    func pasteIntoDisallow() {
        guard lastLock != nil else { return }
        planningRuntime.handle("disallowTap", [.bool(true)])
    }

    private func syncDisallow() {
        let lock = fieldView.isHidden ? nil : textLock
        let frame = lock == nil ? nil : physical(fieldControl.editor.scrollView.frame.offsetBy(dx: fieldView.frame.minX, dy: fieldView.frame.minY))
        guard lock != lastLock || frame != lastLockFrame else { return }
        lastLock = lock
        lastLockFrame = frame
        let box = frame ?? .zero
        planningRuntime.handle("disallow", [lock.map(Value.record) ?? .null, loomD(box.minX), loomD(box.minY), loomD(box.width), loomD(box.height)])
    }

    fileprivate func region(for part: ChatInputPartScreen) -> InteractionContentAnchor.Region? {
        guard case let .record(row)? = rows[part.key] else { return nil }
        let rect = NSRect(x: row["x"]?.asDouble ?? 0, y: row["y"]?.asDouble ?? 0, width: row["w"]?.asDouble ?? 0, height: row["h"]?.asDouble ?? 0)
        guard !rect.isEmpty else { return nil }
        return InteractionContentAnchor.Region(view: view, rect: rect)
    }

    fileprivate func partChanged(_ part: ChatInputPartScreen, timing: ChatInputPartUpdateTiming) {
        if syncing || (timing != .immediate && (batchDepth > 0 || syncScheduled)) { scheduleSync(); return }
        guard part.isAttached, rows[part.key] != nil, let result = row(part, motion: nil) else { scheduleSync(); return }
        guard result.changed else { return }
        let key = part.key
        guard rows[key] != result.value else { return }
        rows[key] = result.value
        apply([.update(key: .string(key), record: result.value)])
        if timing != .coalesced { flush() }
    }

    private func row(_ part: ChatInputPartScreen, motion: ChatInputDocumentMotion?) -> (value: Value, changed: Bool, seed: Value?)? {
        guard part.isAttached, let role = part.role, var placement = placements[role], !placement.hidden else { return nil }
        let start = placement.fields["start"] ?? .null
        if start != .null { placement.start = nil }
        let inputs = RowInputs(revision: part.revision, placement: placement, frame: part.roleFrame, overhang: overhang)
        if let previousInputs = rowInputs[part.key], let previous = rows[part.key] {
            if start == .null {
                if previousInputs == inputs { return (previous, false, nil) }
                if previousInputs.placement == placement, previousInputs.frame == inputs.frame, previousInputs.overhang == overhang, case var .record(record) = previous {
                    rowInputs[part.key] = inputs
                    record["st"] = part.value
                    return (.record(record), true, nil)
                }
            }
        }
        let result = ChatInputRootPlanner.shared.resolve("planPart", [
            .string(part.key), .string(part.kind), .string(role), part.value, .record(placement.fields),
            part.roleFrame.map(ChatInputRootPlanner.rectValue) ?? .null, loomD(overhang), (motion ?? layoutMotion ?? .immediate).record,
            .bool(part.appears), rows[part.key] ?? .null, start, .bool(motion != nil)
        ], document: self, cache: false)
        guard let value = result["row"] else { return nil }
        rowInputs[part.key] = inputs
        part.appears = false
        return (value, true, result["seed"])
    }

    private func push(order nextOrder: [String], rows nextRows: [String: Value], entering: [String: Value], seeds: [String: Value], changed: Set<String>) {
        let orderChanged = nextOrder != order
        if (orderChanged && !entering.isEmpty) || !seeds.isEmpty {
            inCATransaction(animated: false) {
                var seedOrder = nextOrder, seedRows = rows
                for key in nextOrder where seedRows[key] == nil {
                    guard let row = nextRows[key] else { continue }
                    seedRows[key] = collapsed(row, duration: nil) ?? entering[key] ?? row
                }
                for (index, key) in order.enumerated() where nextRows[key] == nil && seeds[key] != nil {
                    seedOrder.insert(key, at: min(index, seedOrder.count))
                }
                seedRows.merge(seeds) { _, seed in seed }
                planningRuntime.handle("parts", [.list(seedOrder.compactMap { seedRows[$0] })])
                flush()
            }
        }
        if orderChanged || !seeds.isEmpty {
            order = nextOrder
            rows = nextRows
            planningRuntime.handle("parts", [.list(order.compactMap { rows[$0] })])
            return
        }
        var updates: [LoomListOp] = []
        for key in nextOrder where changed.contains(key) {
            guard let next = nextRows[key], rows[key] != next else { continue }
            rows[key] = next
            updates.append(.update(key: .string(key), record: next))
        }
        apply(updates)
    }

    private func apply(_ ops: [LoomListOp]) {
        guard !ops.isEmpty else { return }
        if !planningRuntime.applyListOps("parts", ops) {
            planningRuntime.handle("parts", [.list(order.compactMap { rows[$0] })])
        }
    }

    func glassChanged(immediate: Bool) {
        if syncing || (!immediate && (batchDepth > 0 || syncScheduled)) { scheduleSync(); return }
        pushGlass()
        flush()
    }

    private func pushGlass() {
        let glassTint = rootGlass?.tint ?? Self.defaultGlassTint
        let inputs = GlassInputs(size: composerBounds.size, overhang: overhang,
                                 tint: glassTint, appearance: .string(rootGlass?.appearance ?? ""),
                                 root: rootGlass?.members ?? .list([]), placement: placements["glass"], slots: extraSlots?() ?? .null)
        guard inputs != lastGlass else { return }
        lastGlass = inputs
        pushGlass(inputs)
    }

    private func pushGlass(_ inputs: GlassInputs, immediate: Bool = false) {
        planningRuntime.handle("glass", [[
            "on": true, "w": loomD(composerBounds.width), "h": loomD(documentHeight),
            "tint": inputs.tint, "appearance": inputs.appearance, "extra": inputs.slots, "overhang": loomD(inputs.overhang),
            "root": inputs.root, "bottom": inputs.placement.map { loomD($0.frame.maxY + inputs.overhang) } ?? .null,
            "hidden": .bool(inputs.placement?.hidden == true), "immediate": .bool(immediate)
        ]])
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

    var keysForTesting: [String] { order }
    func rowForTesting(_ key: String) -> Value? { rows[key] }
}
