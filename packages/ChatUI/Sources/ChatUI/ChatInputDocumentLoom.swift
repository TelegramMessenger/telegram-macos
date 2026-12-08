import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import LoomCore
import LoomUI

enum ChatInputPartUpdateTiming {
    case layout
    case immediate
    case coalesced
}

final class ChatInputPartAnchor: NSView {
    weak var part: ChatInputDocumentPart?
    var hosting = false

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        hosting ? super.hitTest(point) : nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        part?.anchorMoved()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        part?.anchorMoved()
    }
}

final class ChatInputDocumentPart {
    let kind: String
    let anchor = ChatInputPartAnchor()
    fileprivate(set) var key = ""
    fileprivate(set) var state: [String: Value]
    fileprivate(set) var revision = 0 {
        didSet { cachedValue = nil }
    }
    private var cachedValue: Value?
    var onRender: (() -> Void)?
    fileprivate var awaitsRender = false
    fileprivate weak var screen: ChatInputPartScreen?
    var role: String? {
        didSet { if role != oldValue { document?.partOrderChanged() } }
    }
    var roleFrame: NSRect? {
        didSet { if roleFrame != oldValue { document?.rowStructureChanged() } }
    }
    fileprivate(set) var attached = false
    fileprivate var appears = false
    let libraries: LoomLibraries?
    let images: LoomImageSource?
    let media: LoomNativeControlFactory?
    fileprivate weak var document: ChatInputDocumentHost?

    init(kind: String, state: [String: Value], libraries: LoomLibraries?, images: LoomImageSource?, media: LoomNativeControlFactory?) {
        self.kind = kind
        self.state = state
        self.libraries = libraries
        self.images = images
        self.media = media
        anchor.part = self
    }

    var prefix: String {
        kind == "glass" ? "" : key + "."
    }

    var value: Value {
        if let cachedValue { return cachedValue }
        let value = Value.record(LoomRecord(state))
        cachedValue = value
        return value
    }

    @discardableResult
    func handle(_ name: String, _ arguments: [Value], timing: ChatInputPartUpdateTiming = .layout) -> Bool {
        if let slots = ChatInputPartHandlers.setters[kind]?[name],
           slots.enumerated().allSatisfy({ state[$0.element] == ($0.offset < arguments.count ? arguments[$0.offset] : .null) }) {
            return true
        }
        guard ChatInputPartHandlers.apply(kind: kind, name: name, arguments: arguments, state: &state) else { return false }
        revision += 1
        awaitsRender = onRender != nil
        document?.partChanged(self, timing: timing)
        return true
    }

    func anchorMoved() {
        guard !attached, document == nil, screen?.embedded == nil, anchor.window != nil else { return }
        screen?.materialize()
    }
}

final class ChatInputPartScreen {
    private(set) var embedded: LoomEmbeddedScreen?
    let part: ChatInputDocumentPart?
    private let make: (([String: Value]) -> LoomEmbeddedScreen?)?

    init?(_ source: LoomScreenSource, environment: LoomUIEnvironment, account: AnyObject?, frame: NSRect, state: [String: Value] = [:], libraries: LoomLibraries? = nil, images: LoomImageSource? = nil, media: LoomNativeControlFactory? = nil, mediaMeasure: LoomNativeControlMeasure? = nil, automaticallyUpdatesAppearance: Bool = true) {
        let make: ([String: Value]) -> LoomEmbeddedScreen? = { [weak account] state in
            LoomEmbeddedScreen(source, environment: environment, account: account, frame: frame, state: state, libraries: libraries, images: images, media: media, mediaMeasure: mediaMeasure, automaticallyUpdatesAppearance: automaticallyUpdatesAppearance)
        }
        if let id = source.id, let kind = ChatInputDocumentKinds.ids[id], let document = ChatInputDocumentKinds.document(id) {
            let part = ChatInputDocumentPart(kind: kind, state: ChatInputDocumentKinds.initialState(document, state: state), libraries: libraries, images: images, media: media)
            part.anchor.frame = frame
            self.part = part
            self.make = make
            self.embedded = nil
            part.screen = self
        } else {
            guard let embedded = make(state) else { return nil }
            self.embedded = embedded
            self.part = nil
            self.make = nil
        }
    }

    var view: NSView {
        if let part { return part.anchor }
        return embedded!.view
    }

    @discardableResult
    func materialize() -> LoomEmbeddedScreen? {
        if let embedded { return embedded }
        guard let part, part.document == nil, let make, let screen = make(part.state) else { return nil }
        screen.view.frame = part.anchor.bounds
        screen.view.autoresizingMask = [.width, .height]
        part.anchor.hosting = true
        part.anchor.addSubview(screen.view)
        embedded = screen
        screen.view.onUpdate = { [weak self] _ in self?.onRender?() }
        part.awaitsRender = false
        part.onRender?()
        return screen
    }

    var loomView: LoomView? {
        materialize()?.view
    }

    @discardableResult
    func handle(_ name: String, _ arguments: [Value] = [], timing: ChatInputPartUpdateTiming = .layout) -> Bool {
        if let embedded {
            if let part, ChatInputPartHandlers.apply(kind: part.kind, name: name, arguments: arguments, state: &part.state) {
                part.revision += 1
            }
            return embedded.handle(name, arguments)
        }
        return part?.handle(name, arguments, timing: timing) ?? false
    }

    var onRender: (() -> Void)? {
        didSet {
            part?.onRender = onRender
            if part == nil {
                embedded?.view.onUpdate = { [weak self] _ in self?.onRender?() }
            }
        }
    }

    func value(of name: String) -> Value? {
        embedded?.view.runtime.value(of: name) ?? part?.state[name]
    }

    var menuView: LoomView? {
        embedded?.view ?? part?.document?.view
    }

    var menuEvent: NSEvent? {
        menuView?.menuEvent
    }

    var role: String? {
        get { part?.role }
        set { part?.role = newValue }
    }

    var roleFrame: NSRect? {
        get { part?.roleFrame }
        set { part?.roleFrame = newValue }
    }

    var isAttached: Bool {
        part?.attached ?? false
    }

    func attach(to document: ChatInputDocumentHost, role: String, frame: NSRect? = nil, animated: Bool = false) {
        guard let part else { return }
        part.roleFrame = frame
        part.role = role
        document.attach(part, animated: animated)
    }

    func detach(fade: Double = 0) {
        guard let part, part.attached, let document = part.document else { return }
        document.detach(part, fade: fade)
    }

    var menuAnchor: NSView? {
        if let embedded { return embedded.view }
        guard let part, let document = part.document else { return nil }
        return document.menuAnchor(for: part)
    }

    func placeAttachActionAnchor(_ current: inout ChatInputActionAnchor?) -> ChatInputActionAnchor? {
        guard let part, part.attached, let document = part.document else { return nil }
        return document.placeAttachActionAnchor(&current, for: part)
    }

    var presenter: (view: LoomView, prefix: String)? {
        if let embedded {
            return (embedded.view, "")
        }
        guard let part, let document = part.document else { return nil }
        return (document.view, part.prefix)
    }

    func pressContent(roles: Set<String>, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard embedded == nil, let part, let document = part.document else { return }
        document.pressContent(roles: roles, transform: transform, motion: motion)
    }

    func forwardGlassPress(id: String, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard embedded == nil, let part, let document = part.document else { return false }
        return document.forwardGlassPress(id: id, transform: transform, motion: motion)
    }

    var glassPresenter: (view: LoomView, prefix: String)? {
        if embedded == nil, let part, let document = part.document, !document.rendersOwnGlass, let host = document.glassHost {
            return (host, "")
        }
        return presenter
    }

    func performPresentationUpdate(appearance: Appearance, _ changes: (LoomTheme) -> Void) {
        if let embedded {
            embedded.performPresentationUpdate(appearance: appearance, changes)
        } else if let theme = part?.document?.view.theme {
            changes(theme)
        } else if let screen = materialize() {
            screen.performPresentationUpdate(appearance: appearance, changes)
        }
    }

    func updateNow() {
        embedded?.view.updateNow()
    }
}

final class ChatInputGlassDrag {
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

    static func showMenu(_ menu: ContextMenu?, screen: ChatInputPartScreen) {
        guard let menu, let anchor = screen.menuAnchor, let event = screen.menuEvent ?? NSApp.currentEvent else { return }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }
}

final class ChatInputDocumentHost {
    let screen: LoomEmbeddedScreen
    private let environment: LoomUIEnvironment
    let fieldHost: ChatInputDocumentFieldHost
    private let fieldControl: ChatInputDocumentTextControl
    private let images: ChatInputDocumentImages
    private weak var root: NSView?
    private var registered: [ChatInputDocumentPart] = []
    private var orderedParts: [ChatInputDocumentPart]?
    private var imageSources: [LoomImageSource]?
    private var mediaSources: [LoomNativeControlFactory]?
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

    private static func collapsed(_ row: Value, duration: Double?) -> Value? {
        guard case var .record(record) = row, record["kind"]?.asString == "accessory",
              let y = record["cy"]?.asDouble, let h = record["ch"]?.asDouble else { return nil }
        record["cy"] = .double(y + h)
        record["ch"] = .double(0)
        record["exit"] = .null
        if let duration {
            record["d"] = .double(duration)
            record["c"] = .string("easeOut")
            record["o"] = .double(0)
            record["od"] = .double(duration)
            record["oc"] = .string("easeOut")
        }
        return .record(record)
    }
    private var pendingExits: [String: Double] = [:]
    private var keyCounter = 0
    private var baseLibraries: LoomLibraries?
    private weak var librariesRuntime: LoomRuntime?
    private weak var mergedLibraries: LoomLibraries?
    private var installedLibraries: [ObjectIdentifier] = []
    private var librariesDirty = false
    private var lastField: NSRect?
    private var lastFieldFade: Double?
    private var lastDocumentSize: NSSize?
    private struct GlassInputs: Equatable {
        let ownGlass: Bool
        let size: NSSize
        let overhang: CGFloat
        let tint: Value
        let appearance: Value
        let slots: [ChatInputDocumentGlassSlot]
    }
    private var lastGlass: GlassInputs?
    private struct RootGlassInputs: Equatable {
        let key: String?
        let revision: Int?
        let placement: ChatInputDocumentPlacement?
    }
    private var lastRootGlass: RootGlassInputs?
    private var rootGlassSlots: [ChatInputDocumentGlassSlot] = []
    private var layoutMotion: ChatInputDocumentMotion?
    private(set) var syncScheduled = false
    private var syncEnqueued = false
    private var syncing = false
    private var batchDepth = 0
    private var syncAfterBatch = false
    private var pendingMotion: ChatInputDocumentMotion?
    var extraSlots: (() -> [ChatInputDocumentGlassSlot])?
    var onPartsChange: (() -> Void)?
    var onDocumentChange: (() -> Void)?
    private weak var renderedRuntime: LoomRuntime?
    private var requestedOverhang: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var reservedRootHeight: CGFloat?
    private(set) var overhang: CGFloat = 0

    @discardableResult
    private func reserveDocumentHeight() -> Bool {
        guard let root else { return false }
        let viewportHeight = root.window?.contentView?.bounds.height ?? root.superview?.bounds.height ?? 0
        let composerKeptHeight = reservedRootHeight == root.bounds.height
        reservedRootHeight = root.bounds.height
        documentHeight = max(root.bounds.height + requestedOverhang, viewportHeight)
        let next = documentHeight - root.bounds.height
        guard next != overhang else { return false }
        let shift = next - overhang
        overhang = next
        needsRowComposition = true
        if composerKeptHeight {
            moveCanvas(by: shift)
        }
        return true
    }

    private static func shifted(_ row: Value, by delta: CGFloat, immediate: Bool) -> Value {
        guard case var .record(record) = row else { return row }
        for key in ["y", "cy"] {
            if let value = record[key]?.asDouble {
                record[key] = .double(value + Double(delta))
            }
        }
        if immediate {
            record["d"] = .double(0)
        }
        return .record(record)
    }

    private func moveCanvas(by delta: CGFloat) {
        guard let root, delta != 0 else { return }
        if let field = placements["field"] {
            fieldHost.frame = field.frame.offsetBy(dx: 0, dy: overhang)
        }
        guard !rows.isEmpty || lastGlass != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = NSSize(width: root.bounds.width, height: documentHeight)
        if size != lastDocumentSize {
            lastDocumentSize = size
            screen.view.runtime.handle("document", [.record(LoomRecord(["on": .bool(true), "w": .double(Double(size.width)), "h": .double(Double(size.height))]))])
        }
        if !rows.isEmpty {
            screen.view.runtime.handle("parts", [.list(order.compactMap { rows[$0].map { Self.shifted($0, by: delta, immediate: true) } })])
            rows = rows.mapValues { Self.shifted($0, by: delta, immediate: false) }
            lingering = lingering.mapValues { Self.shifted($0, by: delta, immediate: false) }
        }
        let glass = lastGlass
        if let glass {
            let still = glass.slots.map { slot in
                ChatInputDocumentGlassSlot(id: slot.id, frame: slot.frame, radius: slot.radius, motion: .immediate, visible: slot.visible, tint: slot.tint, usesDefaultTint: slot.usesDefaultTint, exitFade: slot.exitFade)
            }
            pushGlass(still, inputs: glass)
            lastGlass = GlassInputs(ownGlass: glass.ownGlass, size: glass.size, overhang: overhang, tint: glass.tint, appearance: glass.appearance, slots: glass.slots)
        }
        screen.view.frame = NSRect(origin: .zero, size: size)
        screen.view.updateNow()
        if !rows.isEmpty {
            screen.view.runtime.handle("parts", [.list(order.compactMap { rows[$0] })])
        }
        if let glass {
            pushGlass(glass.slots, inputs: glass)
        }
        screen.view.updateNow()
        CATransaction.commit()
    }
    var onDisallow: (() -> Void)?
    private var textLock: ChatInputTextLock?
    private struct Disallow: Equatable {
        let lock: ChatInputTextLock
        let frame: NSRect
    }
    private var lastDisallow: Disallow?
    private let anchors = ChatInputDocumentAnchors()
    private weak var attachActionAnchor: ChatInputActionAnchor?
    private var attachActionKey: String?
    private var attachActionRowFrame: NSRect?
    private var placements: [String: ChatInputDocumentPlacement] = [:]
    private var placementOrder: [String] = []
    var onInputGlass: (([ChatInputDocumentGlassSlot]) -> Void)?
    var glassPress: ((String, CATransform3D?, LoomGlassPressMotion) -> Void)?
    var roleGlassPress: ((String, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    weak var glassHost: LoomView?
    var rendersOwnGlass = true {
        didSet {
            guard rendersOwnGlass != oldValue else { return }
            scheduleSync()
        }
    }

    var view: LoomView {
        screen.view
    }

    static func isAvailable(context: any AccountContextProtocol) -> Bool {
        guard (context as? LoomUIContextProviding)?.loomUI != nil else { return false }
        return ChatInputDocumentKinds.hasRequiredDocuments()
    }

    convenience init?(context: any AccountContextProtocol, root: NSView, textView: UITextView, fieldHost: ChatInputDocumentFieldHost) {
        guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: base, root: root, textView: textView, fieldHost: fieldHost)
    }

    init?(environment base: LoomUIEnvironment, root: NSView, textView: UITextView, fieldHost: ChatInputDocumentFieldHost) {
        guard ChatInputDocumentKinds.hasRequiredDocuments() else { return nil }
        fieldHost.textView = textView
        fieldHost.wantsLayer = true
        fieldHost.layer?.masksToBounds = true
        let fieldControl = ChatInputDocumentTextControl(host: fieldHost)
        let environment = LoomUIEnvironment(overrides: base.resolver.directory, signer: base.resolver.signer, requireSignatures: base.resolver.requireSignatures, overrideTrust: base.resolver.overrideTrust) { [weak fieldControl] in
            var context = base.tracksTheme ? base.refreshTheme() : base.context
            ChatInputDocumentHost.wrap(&context, control: fieldControl)
            return context
        }
        let frame = NSRect(origin: .zero, size: root.bounds.size)
        let images = ChatInputDocumentImages()
        let media = ChatInputDocumentMedia()
        weak var owner: ChatInputDocumentHost?
        let libraries = ChatInputDisallowLoomLibrary.make { owner }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.input", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: libraries, images: images, media: { element, changed in
            media.control(element, changed)
        }, rendersInitially: false) else { return nil }
        self.screen = screen
        self.fieldHost = fieldHost
        self.images = images
        self.environment = environment
        self.fieldControl = fieldControl
        self.root = root
        self.baseLibraries = screen.view.runtime.libraries
        self.librariesRuntime = screen.view.runtime
        self.renderedRuntime = screen.view.runtime
        owner = self
        images.sources = { [weak self] in self?.partImages() ?? [] }
        media.sources = { [weak self] in self?.partMedia() ?? [] }
        screen.view.keepsLayoutOnResize = true
        screen.view.acceptsFocus = false
        screen.view.onUpdate = { [weak self] _ in self?.notifyRenderedParts() }
        screen.view.externalGlassPress = { [weak self] element, transform, motion in
            self?.pressGlass(from: element, transform: transform, motion: motion) ?? false
        }
        if textView.superview !== fieldHost {
            textView.removeFromSuperview()
            fieldHost.addSubview(textView)
        }
        screen.view.addSubview(fieldHost)
    }

    static func wrap(_ context: inout LoomUIContext, control: ChatInputDocumentTextControl?) {
        let make = context.makeNativeControl
        let measure = context.measureNativeControl
        let preview = context.previewNativeControl
        context.nativeControls.insert(.textField)
        context.makeNativeControl = { [weak control] element, changed in
            if element.kind == .textField, element.style.id == "chat.input.text" {
                return control
            }
            return make?(element, changed)
        }
        context.measureNativeControl = { [weak control] element, width in
            if element.kind == .textField, element.style.id == "chat.input.text" {
                return control?.host.frame.size
            }
            return measure?(element, width)
        }
        context.previewNativeControl = { element, size, scale in
            if element.kind == .textField, element.style.id == "chat.input.text" {
                return nil
            }
            return preview?(element, size, scale)
        }
    }

    private static let enteringRoles: Set<String> = ["accessory", "keyboard"]

    func place(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]? = nil, transition: ContainedViewLayoutTransition) {
        var next = next
        if transition.isAnimated {
            for role in Self.enteringRoles {
                if let start = placements[role]?.start, next[role] != nil, next[role]?.start == nil {
                    next[role]?.start = start
                }
            }
        }
        reserveDocumentHeight()
        if replacePlacements(next, order: nextOrder) {
            needsRowComposition = true
        }
        if let field = next["field"] {
            if let layer = fieldHost.layer {
                if layer.cornerRadius != field.radius { layer.cornerRadius = field.radius }
                if !layer.masksToBounds { layer.masksToBounds = true }
            }
            let target = field.frame.offsetBy(dx: 0, dy: overhang)
            if fieldHost.frame != target {
                if fieldHost.frame == .zero || !transition.isAnimated {
                    fieldHost.frame = target
                } else {
                    transition.updateFrame(view: fieldHost, frame: target)
                }
                if let layer = fieldHost.layer {
                    ChatInputDocumentGeometry.dropStaleMoves(layer)
                }
            }
        }
        sync(transition: transition)
    }

    func viewportChanged() {
        guard reserveDocumentHeight() else { return }
        if let field = placements["field"] {
            fieldHost.frame = field.frame.offsetBy(dx: 0, dy: overhang)
        }
        rowStructureChanged()
    }

    func setOverhang(_ value: CGFloat) {
        guard requestedOverhang != value else { return }
        requestedOverhang = value
        guard reserveDocumentHeight() else { return }
        if let field = placements["field"] {
            fieldHost.frame = field.frame.offsetBy(dx: 0, dy: overhang)
        }
        rowStructureChanged()
    }

    func hasPart(kind: String) -> Bool {
        registered.contains { $0.kind == kind && $0.attached }
    }

    func setPlacements(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]? = nil) {
        if replacePlacements(next, order: nextOrder) {
            rowStructureChanged()
        }
    }

    private func replacePlacements(_ next: [String: ChatInputDocumentPlacement], order nextOrder: [String]?) -> Bool {
        guard placements != next || (nextOrder.map { $0 != placementOrder } ?? false) else { return false }
        placements = next
        if let nextOrder, nextOrder != placementOrder {
            placementOrder = nextOrder
            orderedParts = nil
        }
        return true
    }

    func update(placement: ChatInputDocumentPlacement?, for role: String) {
        guard placements[role] != placement else { return }
        placements[role] = placement
        rowStructureChanged()
    }

    func placement(_ role: String) -> ChatInputDocumentPlacement? {
        placements[role]
    }

    func attach(_ part: ChatInputDocumentPart, animated: Bool) {
        guard !part.attached || part.document !== self else { return }
        if part.document !== self {
            part.document?.unregister(part)
        }
        keyCounter += 1
        part.key = "k\(keyCounter)"
        part.appears = animated
        part.attached = true
        register(part)
        onPartsChange?()
    }

    func detach(_ part: ChatInputDocumentPart, fade: Double) {
        if fade > 0, rows[part.key] != nil {
            pendingExits[part.key] = fade
        }
        part.attached = false
        unregister(part)
        onPartsChange?()
    }

    private func register(_ part: ChatInputDocumentPart) {
        guard !registered.contains(where: { $0 === part }) else { return }
        part.document = self
        registered.append(part)
        registrationChanged()
    }

    private func unregister(_ part: ChatInputDocumentPart) {
        if part.key == attachActionKey {
            releaseAttachActionAnchor()
        }
        rowInputs[part.key] = nil
        registered.removeAll { $0 === part }
        if part.document === self { part.document = nil }
        registrationChanged()
    }

    private func registrationChanged() {
        imageSources = nil
        mediaSources = nil
        librariesDirty = true
        partOrderChanged()
    }

    private func partImages() -> [LoomImageSource] {
        if let imageSources { return imageSources }
        let sources = ChatInputDocumentImages.unique(registered.map(\.images))
        imageSources = sources
        return sources
    }

    private func partMedia() -> [LoomNativeControlFactory] {
        if let mediaSources { return mediaSources }
        let sources = registered.compactMap(\.media)
        mediaSources = sources
        return sources
    }

    fileprivate func rowStructureChanged() {
        needsRowComposition = true
        scheduleSync()
    }

    fileprivate func partOrderChanged() {
        orderedParts = nil
        rowStructureChanged()
    }

    func scheduleSync() {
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

    func batch(_ changes: () -> Void) {
        batchDepth += 1
        changes()
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        if syncAfterBatch {
            let motion = pendingMotion
            syncAfterBatch = false
            pendingMotion = nil
            sync(motion: motion)
        } else {
            enqueueSync()
        }
    }

    private func flush() {
        let view = screen.view
        if let root {
            let frame = NSRect(x: 0, y: 0, width: root.bounds.width, height: documentHeight)
            if view.frame != frame {
                let previous = view.frame
                view.frame = frame
                if syncing, let motion = layoutMotion, let layer = view.layer {
                    ChatInputDocumentGeometry.followGrowth(layer, from: previous, to: frame, flippedParent: view.superview?.isFlipped ?? false, motion: motion)
                }
            }
        }
        if view.hasPendingUpdate {
            view.updateNow()
        }
    }

    private func notifyRenderedParts() {
        if renderedRuntime !== view.runtime {
            renderedRuntime = view.runtime
            onDocumentChange?()
        }
        if let anchor = attachActionAnchor, let key = attachActionKey {
            let frame = rowFrame(key)
            if frame != attachActionRowFrame {
                attachActionRowFrame = frame
                if let element = view.element(id: key + ".button") {
                    let rect = view.rect(of: element)
                    if anchor.frame != rect { anchor.frame = rect }
                } else {
                    releaseAttachActionAnchor()
                }
            }
        }
        for part in registered where part.awaitsRender {
            guard case let .record(row)? = rows[part.key], row["st"] == part.value else { continue }
            part.awaitsRender = false
            part.onRender?()
        }
    }

    private func syncField() {
        let placed = placements["field"]
        let visible = placed.map { !$0.hidden } ?? false
        if fieldHost.isHidden == visible { fieldHost.isHidden = !visible }
        if let hostLayer = fieldHost.layer, let placed {
            let opacity = placed.opacity
            if let motion = placed.fade, motion.duration > 0 {
                if lastFieldFade != opacity {
                    let animation = CABasicAnimation(keyPath: "opacity")
                    animation.fromValue = placed.from ?? Double(hostLayer.presentation()?.opacity ?? hostLayer.opacity)
                    animation.toValue = opacity
                    animation.duration = motion.duration
                    animation.timingFunction = ChatInputDocumentMotion.timing(motion.curve)
                    hostLayer.add(animation, forKey: "chatInputDocumentFade")
                }
                lastFieldFade = opacity
            } else {
                if lastFieldFade != nil {
                    hostLayer.removeAnimation(forKey: "chatInputDocumentFade")
                }
                lastFieldFade = nil
            }
            if hostLayer.opacity != Float(opacity) {
                hostLayer.opacity = Float(opacity)
            }
        }
        let rect = placed.map { $0.frame.offsetBy(dx: 0, dy: overhang) } ?? fieldHost.frame
        guard rect != lastField else { return }
        lastField = rect
        let value: Value = .record(LoomRecord([
            "on": .bool(true),
            "x": .double(Double(rect.minX)),
            "y": .double(Double(rect.minY)),
            "w": .double(Double(rect.width)),
            "h": .double(Double(rect.height)),
        ]))
        screen.view.runtime.handle("field", [value])
    }

    func sync(transition: ContainedViewLayoutTransition) {
        sync(motion: transition.isAnimated ? ChatInputDocumentMotion(transition) : nil)
    }

    func sync(motion: ChatInputDocumentMotion?) {
        if batchDepth > 0 {
            syncAfterBatch = true
            pendingMotion = motion ?? pendingMotion
            return
        }
        guard !syncing, let root else { return }
        if reserveDocumentHeight(), let field = placements["field"] {
            fieldHost.frame = field.frame.offsetBy(dx: 0, dy: overhang)
        }
        syncScheduled = false
        syncing = true
        defer {
            syncing = false
            enqueueSync()
        }
        let size = NSSize(width: root.bounds.width, height: documentHeight)
        if size != lastDocumentSize {
            lastDocumentSize = size
            let document: Value = .record(LoomRecord(["on": .bool(true), "w": .double(Double(size.width)), "h": .double(Double(size.height))]))
            screen.view.runtime.handle("document", [document])
        }
        layoutMotion = motion
        let sendEntrance = needsRowComposition ? placements["send"] : nil
        if needsRowComposition {
            needsRowComposition = false
            composeRows(motion: motion)
            syncAnchors()
        } else {
            installLibraries()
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
        if let sendEntrance, let start = sendEntrance.start, let motion = sendEntrance.motion,
           let send = registered.first(where: { $0.role == "send" && $0.attached }),
           let layer = screen.view.element(id: send.prefix + "box")?.renderObject as? CALayer {
            ChatInputDocumentGeometry.animatePosition(layer, from: start, to: sendEntrance.frame, motion: motion)
        }
    }

    private func composeRows(motion: ChatInputDocumentMotion?) {
        let parts = orderedParts ?? ChatInputDocumentRows.ordered(roles: placementOrder, parts: registered)
        orderedParts = parts
        let composed = ChatInputDocumentRows.compose(parts: parts, current: rows, placements: placements, overhang: overhang, enteringRoles: Self.enteringRoles, animated: motion != nil) { part in
            self.row(part, motion: motion)
        }
        for (role, placement) in placements where placement.start != nil {
            placements[role]?.start = nil
        }
        var seeds = composed.seeds
        var nextOrder = composed.order
        var nextRows = composed.rows
        var changed = composed.changed
        for (key, duration) in pendingExits {
            guard let current = rows[key] else { continue }
            if let collapsed = Self.collapsed(current, duration: duration) {
                lingering[key] = collapsed
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                    guard let self, self.lingering.removeValue(forKey: key) != nil else { return }
                    self.needsRowComposition = true
                    self.scheduleSync()
                }
                continue
            }
            guard case var .record(record) = current else { continue }
            record["exit"] = .double(duration)
            seeds[key] = .record(record)
        }
        pendingExits.removeAll(keepingCapacity: true)
        for (key, record) in lingering where nextRows[key] == nil {
            let index = order.firstIndex(of: key).map { min($0, nextOrder.count) } ?? nextOrder.count
            nextOrder.insert(key, at: index)
            nextRows[key] = record
            changed.insert(key)
        }
        installLibraries()
        push(order: nextOrder, rows: nextRows, entering: composed.entering,
             seeds: seeds, changed: changed)
        if rowInputs.count > rows.count {
            rowInputs = rowInputs.filter { rows[$0.key] != nil }
        }
    }

    func setDisallow(_ lock: ChatInputTextLock?) {
        guard textLock != lock else { return }
        textLock = lock
        scheduleSync()
    }

    func pasteIntoDisallow() {
        guard lastDisallow != nil else { return }
        screen.view.runtime.handle("disallowTap", [.bool(true)])
    }

    private func syncDisallow() {
        var next: Disallow?
        if let lock = textLock, let textView = fieldHost.textView, !fieldHost.isHidden {
            let frame = textView.frame.offsetBy(dx: fieldHost.frame.minX, dy: fieldHost.frame.minY)
            next = Disallow(lock: lock, frame: frame)
        }
        guard next != lastDisallow else { return }
        lastDisallow = next
        let frame = next?.frame ?? .zero
        let value: Value = .record(LoomRecord([
            "on": .bool(next != nil),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "boost": .bool(next?.lock.boosts != nil),
            "allowed": .list((next?.lock.allowed ?? []).map { .string($0) }),
            "color": .string(next?.lock.color ?? ""),
        ]))
        screen.view.runtime.handle("disallow", [value])
    }

    fileprivate func menuAnchor(for part: ChatInputDocumentPart) -> NSView {
        anchors.anchor(part.key, in: screen.view, frame: rowFrame(part.key) ?? .zero)
    }

    fileprivate func placeAttachActionAnchor(_ current: inout ChatInputActionAnchor?, for part: ChatInputDocumentPart) -> ChatInputActionAnchor? {
        let id = part.prefix + "button"
        guard let element = view.element(id: id) else { return nil }
        let rect = view.rect(of: element)
        guard !rect.isEmpty else { return nil }
        let anchor = ChatInputActionAnchor.place(&current, in: view, rect: rect)
        anchor.autoresizingMask = []
        attachActionAnchor = anchor
        attachActionKey = part.key
        attachActionRowFrame = rowFrame(part.key)
        return anchor
    }

    private func releaseAttachActionAnchor() {
        attachActionAnchor?.removeFromSuperview()
        attachActionAnchor = nil
        attachActionKey = nil
        attachActionRowFrame = nil
    }

    func anchor(role: String) -> NSView? {
        guard let placed = placements[role] else { return nil }
        return anchors.anchor("role." + role, in: screen.view, frame: placed.frame.offsetBy(dx: 0, dy: overhang))
    }

    private func rowFrame(_ key: String) -> NSRect? {
        guard case let .record(row)? = rows[key] else { return nil }
        return NSRect(x: row["x"]?.asDouble ?? 0, y: row["y"]?.asDouble ?? 0, width: row["w"]?.asDouble ?? 0, height: row["h"]?.asDouble ?? 0)
    }

    private func syncAnchors() {
        anchors.sync(role: { placements[$0].map { $0.frame.offsetBy(dx: 0, dy: overhang) } }, row: rowFrame)
    }

    fileprivate func partChanged(_ part: ChatInputDocumentPart, timing: ChatInputPartUpdateTiming) {
        if syncing || (timing != .immediate && (batchDepth > 0 || syncScheduled)) {
            scheduleSync()
            return
        }
        if part.kind == "glass" {
            pushGlass()
            flush()
            return
        }
        guard part.attached, rows[part.key] != nil, let result = row(part, motion: nil) else {
            scheduleSync()
            return
        }
        if result.changed, update(key: part.key, row: result.value), timing != .coalesced {
            flush()
        }
    }

    private func row(_ part: ChatInputDocumentPart, motion: ChatInputDocumentMotion?) -> (value: Value, changed: Bool)? {
        guard part.attached, let role = part.role, var placement = placements[role], !placement.hidden else { return nil }
        placement.start = nil
        let inputs = RowInputs(revision: part.revision, placement: placement, frame: part.roleFrame, overhang: overhang)
        if let previousInputs = rowInputs[part.key], let previous = rows[part.key] {
            if previousInputs == inputs {
                return (previous, false)
            }
            if previousInputs.placement == placement, previousInputs.frame == inputs.frame,
               previousInputs.overhang == overhang, case var .record(record) = previous {
                rowInputs[part.key] = inputs
                record["st"] = part.value
                return (.record(record), true)
            }
        }
        rowInputs[part.key] = inputs
        let rect = part.roleFrame.map { $0.offsetBy(dx: placement.frame.minX, dy: placement.frame.minY) } ?? placement.frame
        let move = placement.motion ?? motion ?? layoutMotion ?? .immediate
        let clip = placement.clip.map { (rect: $0, radius: placement.radius) }
        let opacity = placement.opacity
        var fade: ChatInputDocumentFade?
        if let motion = placement.fade, motion.duration > 0 {
            fade = ChatInputDocumentFade(target: opacity, from: placement.from, motion: motion)
        } else if part.appears {
            fade = ChatInputDocumentFade(target: opacity, from: 0, motion: ChatInputDocumentMotion(duration: 0.2, curve: "easeOut"))
        }
        part.appears = false
        let frame = rect.offsetBy(dx: 0, dy: overhang)
        let shiftedClip = clip.map { (rect: $0.rect.offsetBy(dx: 0, dy: overhang), radius: $0.radius) }
        let fadeMotion = fade?.motion ?? move
        var fields: [String: Value] = [
            "key": .string(part.key),
            "kind": .string(part.kind),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "d": move.value.d,
            "c": move.value.c,
            "o": .double(opacity),
            "od": fadeMotion.value.d,
            "oc": fadeMotion.value.c,
            "cl": .bool(shiftedClip != nil),
            "cx": .double(Double(shiftedClip?.rect.minX ?? frame.minX)),
            "cy": .double(Double(shiftedClip?.rect.minY ?? frame.minY)),
            "cw": .double(Double(shiftedClip?.rect.width ?? frame.width)),
            "ch": .double(Double(shiftedClip?.rect.height ?? frame.height)),
            "cr": .double(Double(shiftedClip?.radius ?? 0)),
            "st": part.value,
        ]
        if part.kind == "accessory", shiftedClip == nil {
            fields["cl"] = .bool(true)
        }
        if part.kind == "keyboard" {
            let viewport = shiftedClip?.rect ?? frame
            fields["x"] = .double(Double(viewport.minX))
            fields["y"] = .double(Double(viewport.minY))
            fields["w"] = .double(Double(viewport.width))
            fields["h"] = .double(Double(viewport.height))
            fields["vh"] = .double(Double(placement.contentHeight ?? viewport.height))
            fields["cl"] = .bool(false)
        }
        if case let .record(previous)? = rows[part.key] {
            if ["x", "y", "w", "h", "cl", "cx", "cy", "cw", "ch", "cr"].allSatisfy({ previous[$0] == fields[$0] }) {
                fields["d"] = previous["d"] ?? fields["d"]
                fields["c"] = previous["c"] ?? fields["c"]
            }
            if previous["o"] == fields["o"] {
                fields["od"] = previous["od"] ?? fields["od"]
                fields["oc"] = previous["oc"] ?? fields["oc"]
            }
        } else if let from = fade?.from, from != opacity {
            fields["o0"] = .double(from)
        }
        return (.record(LoomRecord(fields)), true)
    }

    private func push(order nextOrder: [String], rows nextRows: [String: Value], entering: [String: Value], seeds: [String: Value], changed: Set<String>) {
        let orderChanged = nextOrder != order
        let appearing = orderChanged && nextOrder.contains { key in
            guard rows[key] == nil else { return false }
            if entering[key] != nil { return true }
            guard case let .record(row)? = nextRows[key] else { return false }
            return row["o0"] != nil
        }
        if appearing || !seeds.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            var seedOrder = nextOrder
            var seedRows = rows
            for key in nextOrder where seedRows[key] == nil {
                guard let row = nextRows[key] else { continue }
                let seed = entering[key] ?? ChatInputDocumentRows.appearing(row) ?? row
                seedRows[key] = Self.collapsed(row, duration: nil) ?? seed
            }
            for (index, key) in order.enumerated() where nextRows[key] == nil && seeds[key] != nil {
                seedOrder.insert(key, at: min(index, seedOrder.count))
            }
            seedRows.merge(seeds) { _, seed in seed }
            screen.view.runtime.handle("parts", [.list(seedOrder.compactMap { seedRows[$0] })])
            flush()
            CATransaction.commit()
        }
        if orderChanged || !seeds.isEmpty {
            order = nextOrder
            rows = nextRows.mapValues(ChatInputDocumentRows.settled)
            screen.view.runtime.handle("parts", [.list(order.compactMap { rows[$0] })])
            return
        }
        apply(ChatInputDocumentRows.updates(nextOrder.filter(changed.contains), next: nextRows, current: &rows))
    }

    private func update(key: String, row: Value) -> Bool {
        let settled = ChatInputDocumentRows.settled(row)
        guard rows[key] != settled else { return false }
        rows[key] = settled
        apply([.update(key: .string(key), record: settled)])
        return true
    }

    private func apply(_ ops: [LoomListOp]) {
        guard !ops.isEmpty else { return }
        if !screen.view.runtime.applyListOps("parts", ops) {
            screen.view.runtime.handle("parts", [.list(order.compactMap { rows[$0] })])
        }
    }

    private func installLibraries() {
        let runtime = screen.view.runtime
        if librariesRuntime !== runtime || runtime.libraries !== (mergedLibraries ?? baseLibraries) {
            librariesRuntime = runtime
            baseLibraries = runtime.libraries
            mergedLibraries = nil
            installedLibraries = []
            librariesDirty = true
        }
        guard librariesDirty else { return }
        librariesDirty = false
        let list = ChatInputDocumentUnique.objects(registered.map(\.libraries))
        let ids = list.map(ObjectIdentifier.init)
        guard ids != installedLibraries, let base = baseLibraries ?? runtime.libraries else { return }
        installedLibraries = ids
        let merged = list.reduce(base) { $0.merged(with: $1) }
        runtime.libraries = merged
        mergedLibraries = merged
    }

    private var glassPart: ChatInputDocumentPart? {
        registered.first { $0.kind == "glass" }
    }

    func inputGlassSlots() -> [ChatInputDocumentGlassSlot] {
        let part = glassPart
        let inputs = RootGlassInputs(key: part?.key, revision: part?.revision, placement: placements["glass"])
        if inputs != lastRootGlass {
            lastRootGlass = inputs
            rootGlassSlots = ChatInputDocumentGlassSlot.slots(glass: part, placed: inputs.placement, extraSlots: [])
        }
        guard let extra = extraSlots?(), !extra.isEmpty else { return rootGlassSlots }
        return rootGlassSlots + extra
    }

    var glassTint: Value {
        if case let .record(g)? = glassPart?.state["g"], let tint = g["tint"] {
            return tint
        }
        return Self.defaultGlassTint
    }

    private static let defaultGlassTint: Value = .list([.double(1), .double(1), .double(1), .double(0.4)])

    private func pushGlass() {
        guard let root else { return }
        let slots = inputGlassSlots()
        let tint = glassTint
        var appearance: Value = .string("")
        if case let .record(g)? = glassPart?.state["g"] {
            appearance = g["appearance"] ?? appearance
        }
        let inputs = GlassInputs(ownGlass: rendersOwnGlass, size: root.bounds.size, overhang: overhang, tint: tint, appearance: appearance, slots: slots)
        guard inputs != lastGlass else { return }
        lastGlass = inputs
        onInputGlass?(slots)
        pushGlass(slots, inputs: inputs)
    }

    private func pushGlass(_ slots: [ChatInputDocumentGlassSlot], inputs: GlassInputs) {
        guard let root else { return }
        let members: [Value] = slots.map { slot in
            .record(LoomRecord([
                "id": .string(slot.id),
                "on": .bool(slot.visible),
                "x": .double(Double(slot.frame.minX)),
                "y": .double(Double(slot.frame.minY + overhang)),
                "w": .double(Double(slot.frame.width)),
                "h": .double(Double(slot.frame.height)),
                "r": .double(Double(slot.radius)),
                "tint": slot.tint.map(ChatInputRootGlassLoomHost.tintValue) ?? .null,
                "defaultTint": .bool(slot.usesDefaultTint),
                "tr": .string(slot.transition),
                "fadesOut": .bool(slot.exitFade != nil),
                "d": .double(slot.motion.duration),
                "c": .string(slot.motion.curve),
            ]))
        }
        let value: Value = .record(LoomRecord([
            "on": .bool(inputs.ownGlass),
            "w": .double(Double(root.bounds.width)),
            "h": .double(Double(documentHeight)),
            "tint": inputs.tint,
            "appearance": inputs.appearance,
            "members": .list(members),
        ]))
        screen.view.runtime.handle("glass", [value])
    }

    private func pressGlass(from element: Element, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard let roleGlassPress else { return false }
        var current: Element? = element
        while let e = current {
            let id = e.style.id
            if id.hasSuffix(".box"), let part = registered.first(where: { $0.prefix + "box" == id }), let role = part.role {
                return roleGlassPress(role, transform, motion)
            }
            current = e.parent
        }
        return false
    }

    func pressContent(roles: Set<String>, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        for part in registered where part.role.map(roles.contains) == true {
            screen.view.pressGlass(id: part.prefix + "icon", transform: transform, motion: motion)
        }
    }

    func forwardGlassPress(id: String, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard !rendersOwnGlass, let glassPress else { return false }
        glassPress(id, transform, motion)
        return true
    }

    var liveFrame: NSRect {
        let frame = screen.view.frame
        return NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(0, frame.height - (overhang - requestedOverhang)))
    }

    func hitTest(_ local: NSPoint) -> NSView? {
        guard liveFrame.contains(local) else { return nil }
        let docView = screen.view
        if let hit = docView.hitTest(local), hit !== docView {
            return hit
        }
        return docView
    }

    func fieldContains(_ local: NSPoint) -> Bool {
        guard !fieldHost.isHidden else { return false }
        let docView = screen.view
        let docPoint = docView.convert(local, from: docView.superview)
        return fieldHost.frame.contains(docPoint)
    }

    var keysForTesting: [String] {
        order
    }

    func rowForTesting(_ key: String) -> Value? {
        rows[key]
    }
}
