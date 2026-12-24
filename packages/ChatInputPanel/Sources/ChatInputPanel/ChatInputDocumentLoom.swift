import PlatformServices
import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import InputDataUI
import Foundation; import InputTextView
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

typealias ChatInputGlassPress = (GlassTransform?, LoomGlassPressMotion) -> Void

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
    public let view: LoomView
    public var fieldView: LoomView { fieldControl.surface }
    private let fieldControl: ChatInputDocumentTextControl
    private let scene: ChatComposerScene
    private var registered: [ChatInputPartScreen] = []

    private static let stackRoles: Set<String> = ["accessory", "chips", "staged", "expand"]
    private var exits: [String: Double] = [:]
    private var keyCounter = 0
    private var lastPlacements: [Value?] = []
    private var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.screen")
    private var skinObserver: NSObjectProtocol?
    weak var rootGlass: ChatInputRootGlassLoomHost?
    public private(set) var syncScheduled = false
    private var syncEnqueued = false, syncing = false, rendered = false
    private var batchDepth = 0, syncAfterBatch = false
    private var pendingMotion: ChatInputDocumentMotion?
    var extraSlots: (() -> Value)?
    var onStage: ((Bool) -> Void)?
    public var onPartsChange: (() -> Void)?
    var onBoost: ((Int32) -> Void)?
    var onEffectMenu: ((String, Bool) -> Void)?
    var onEffectEnd: (() -> Void)?
    var planningRuntime: LoomRuntime { view.runtime }
    var textLock: LoomRecord? { didSet { if textLock != oldValue { scheduleSync() } } }
    public var composerFrame: NSRect

    public var composerBounds: NSRect { composerFrame.size.bounds }

    public func canvasRect(forComposer rect: NSRect) -> NSRect {
        NSRect(x: rect.minX, y: composerFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    func composerRect(forCanvas rect: NSRect) -> NSRect { canvasRect(forComposer: rect) }

    private var canvas: LoomRecord {
        ["w": loomD(composerFrame.width), "h": loomD(composerFrame.maxY), "top": loomD(composerFrame.minY), "tint": rootGlass?.tint ?? .null,
         "appearance": .string(rootGlass?.appearance ?? ""), "extra": extraSlots?() ?? .null, "lock": textLock.map(Value.record) ?? .null]
    }

    func placement(_ role: String) -> LoomRecord? {
        for name in ["placements", "overlays"] {
            if case let .record(roles)? = planningRuntime.value(of: name), case let .record(placement)? = roles[role] { return placement }
        }
        return nil
    }

    var composerFieldFrame: NSRect? { placement("field").map { $0.inputFrame("frame") } }

    private func skinChanged() {
        let next = LoomSkinHost.chatMetrics(for: "chat.screen")
        guard next != stripMetrics else { return }
        stripMetrics = next
        ChatInputRootPlanner.shared.invalidate()
        planningRuntime.set("stripMetrics", next)
    }

    public init?(scene: ChatComposerScene, frame: NSRect, textView: InputEditingSession) {
        guard ChatInputDocumentKinds.hasRequiredDocuments(),
              let fieldControl = ChatInputDocumentTextControl(editor: textView) else { return nil }
        self.scene = scene
        self.fieldControl = fieldControl
        view = scene.view
        composerFrame = frame
        scene.sources.field = fieldControl
        let updated = view.onUpdate, pressed = view.externalGlassPress, forward = view.onEmit
        view.onUpdate = { [weak self] metrics in
            updated?(metrics)
            self?.notifyRenderedParts()
        }
        view.externalGlassPress = { [weak self] element, transform, motion in
            self?.pressGlass(from: element, transform: transform, motion: motion) == true || pressed?(element, transform, motion) == true
        }
        if stripMetrics != .record(LoomRecord()) { planningRuntime.set("stripMetrics", stripMetrics) }
        view.onEmit = { [weak self] name, args in
            if name == "composerResult" {
                ChatInputRootPlanner.shared.receive(name, args)
            } else if name == "boost" {
                if let count = args.first?.asInt.flatMap(Int32.init(exactly:)) { self?.onBoost?(count) }
            } else if name.hasPrefix("part"), let key = args.first?.asString {
                self?.registered.first { $0.key == key }?.onEvent?(name, args)
            } else if name == "effectMenu", let key = args.first?.asString {
                self?.onEffectMenu?(key, args.dropFirst().first?.isTruthy == true)
            } else if name == "effectEnded" {
                self?.onEffectEnd?()
            } else if name == "composerStaged" {
                self?.onStage?(args.first == .bool(true))
            } else {
                forward?(name, args)
            }
        }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { [weak self] _ in
            self?.skinChanged()
        }
    }

    deinit { if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) } }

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
        if let field = placement("field") {
            if let layer = fieldView.layer {
                if layer.cornerRadius != field.length("radius") { layer.cornerRadius = field.length("radius") }
                if !layer.masksToBounds { layer.masksToBounds = true }
            }
            let target = physical(field.inputFrame("frame").offsetBy(dx: 0, dy: composerFrame.minY))
            if fieldView.frame != target {
                if fieldView.frame == .zero || !transition.isAnimated { fieldView.frame = target } else { transition.updateFrame(view: fieldView, frame: target) }
                fieldView.dropStaleMoves()
            }
        }
        sync(transition: transition)
    }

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
        scene.sources.images = registered.compactMap(\.images)
        scene.sources.layers = registered.compactMap(\.layers)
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
        if view.hasPendingUpdate { view.updateNow() }
    }

    func row(_ part: ChatInputPartScreen) -> LoomRecord? {
        planningRuntime.value(of: "composerParts")?.asList?.lazy.compactMap { value -> LoomRecord? in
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
    public func drive(_ name: String, _ args: [Value]) -> LoomRecord {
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
              planningRuntime.applyListOps("composerParts", [.patch(key: .string(part.key), fields: ["st": part.value])]) else { return scheduleSync() }
        if timing != .coalesced { flush() }
    }

    func glassChanged(immediate: Bool) {
        guard !syncing, immediate || (batchDepth == 0 && !syncScheduled) else { return scheduleSync() }
        planningRuntime.handle("composerGlassGroup", [.record(canvas)])
        flush()
    }

    private func pressGlass(from element: Element, transform: GlassTransform?, motion: LoomGlassPressMotion) -> Bool {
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

    public func pressContent(roles: Set<String>, transform: GlassTransform?, motion: LoomGlassPressMotion) {
        for part in registered where part.role.map(roles.contains) == true {
            view.pressGlass(id: part.prefix + "icon", transform: transform, motion: motion)
        }
    }

    public var isHidden: Bool { planningRuntime.value(of: "composerOff")?.isTruthy == true }

    public func claims(_ point: NSPoint) -> Bool {
        guard !isHidden, scene.viewport().contains(point) else { return false }
        if composerFrame.contains(point) { return true }
        guard point.y < composerFrame.minY, view.interactiveElement(at: point) != nil else { return false }
        let overhang = ChatInputRootPlanner.shared.resolve("overhang", [], document: self, cache: false).length("height")
        let reach = NSRect(x: composerFrame.minX, y: composerFrame.minY - overhang, width: composerFrame.width, height: overhang)
        return reach.contains(point)
    }

    private func physical(_ rect: NSRect) -> NSRect {
        guard view.userInterfaceLayoutDirection == .rightToLeft else { return rect }
        return NSRect(x: view.bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    public func fieldContains(_ local: NSPoint) -> Bool {
        guard !isHidden, !fieldView.isHidden else { return false }
        return fieldView.frame.contains(local)
    }
}
