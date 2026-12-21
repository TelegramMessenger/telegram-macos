import Cocoa
import ChatCore
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import LoomAppKit; import ColorEquality; import FoundationUtils

public final class ChatHeaderDocumentView: NSObject, LoomRuntimeDelegate {
    static let barKeys: Set<String> = ["back", "cluster", "title"]
    static let retireDelay: Double = 0.3

    public let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var frame: NSRect { pendingFrame?.frame ?? view.frame }
    private let documentImages: ChatHeaderDocumentImages
    private let parts = ChatHeaderDocumentParts()
    private var retiringParts: Set<String> = []
    private var partImages: [String: LoomImageSource] = [:]
    private var records: [String: Value] = [:]
    private var regions = ChatHeaderDocumentRegions()
    private var lastPill: LoomRecord?
    private var lastBarInput: (bar: LoomRecord, height: CGFloat, background: Value, chatTheme: Bool)?
    private var result: LoomRecord?
    private weak var clusterPolicyHost: LoomRuntime?
    private var usesBundledClusterPolicy = false
    private var lastClusterActions: (Value, LoomRecord)?
    private lazy var bundledClusterPolicy: LoomRuntime? = {
        let id = "chat.header.stack"
        guard let url = ChatCoreBundle.bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"),
              let data = try? Data(contentsOf: url),
              let document = try? Document(data: data, limits: .bundled) else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.delegate = self
        return runtime
    }()
    private static var recentPlans: [(document: Document, facts: LoomRecord, plan: ChatHeaderInlineLayout)] = []
    private static let recentPlanLimit = 8
    private var latestPlan: (runtime: LoomRuntime, facts: LoomRecord, plan: ChatHeaderInlineLayout)?
    private var stripMetrics: Value = LoomSkinHost.chatMetrics(for: "chat.header.stack")
    private var showsStatusDots = false
    private let customTitle: Bool
    private weak var backgroundPresentation: TelegramPresentationTheme?
    private var barBackground: Value = .null
    private var lastStack: ChatHeaderDocumentStack?
    private var lastInline: ChatHeaderDocumentInline?
    private let anchors = ChatHeaderDocumentAnchors()
    private var pressMonitor: PlatformObservation?
    private var endTrackedPress: (() -> Void)?
    private var selection: Value = .null
    private let selectionDisposable = MetaDisposable()

    public internal(set) var popupPlacement: ChatHeaderPopupPlacement?
    var onBarAction: ((LoomChatHeaderAction) -> Void)?
    var onWindowChange: ((LoomWindowChange) -> Void)?

    init?(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment?, size: NSSize) {
        guard let environment = environment ?? ChatHeaderLoomPanels.environment(chatInteraction) else { return nil }
        let images = ChatHeaderDocumentImages(fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages)
        weak var owner: ChatHeaderDocumentView?
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.header.stack", bundle: ChatCoreBundle.bundle),
            environment: environment,
            account: chatInteraction.interactionContext,
            frame: frame,
            images: images,
            media: { element, _ in owner?.parts.media(element) },
            layers: { element in owner?.parts.hostedLayer(element) },
            rendersInitially: false
        ) else { return nil }
        screen.account = chatInteraction.interactionContext
        self.customTitle = chatInteraction.mode.customChatContents != nil
        self.screen = screen
        self.documentImages = images
        super.init()
        owner = self
        images.document = self
        view.identifier = screen.source.id.map(NSUserInterfaceItemIdentifier.init(rawValue:))
        view.layer?.masksToBounds = false
        view.hitTestRegions = []
        screen.onEvent = { [weak self, weak chatInteraction] name, arguments in
            if name == "headerResult", case let .record(record)? = arguments.first {
                self?.result = record
            } else if let action = LoomChatHeaderAction(rawValue: name), let namespace = arguments.first?.asString {
                self?.perform(action, namespace: namespace, arguments: Array(arguments.dropFirst()))
            } else if name == "restartTopic" {
                chatInteraction?.restartTopic()
            } else if name == "dismiss" {
                chatInteraction?.dismissPeerStatusOptions()
            } else if name == "selection", let chatInteraction, let kind = arguments.first?.asString {
                switch kind {
                case "sendNow":
                    if arguments.count == 4, let text = arguments[1].asString, let ok = arguments[2].asString, let failure = arguments[3].asString {
                        chatInteraction.confirmSendSelectionNow(text, ok: ok, failure: failure)
                    }
                case "delete": chatInteraction.deleteSelectedMessages()
                case "forward": chatInteraction.forwardSelectedMessages()
                case "cancel": chatInteraction.update { $0.withoutSelectionState().withUpdatedRepotMode(nil) }
                case "restriction":
                    if let text = arguments.dropFirst().first?.asString, !text.isEmpty { chatInteraction.showRestrictionToast(text) }
                default: break
                }
            } else if name == "panelGlass" {
                self?.pressGlass(arguments)
            } else if name == "trackHeaderPress" {
                self?.trackPress(arguments)
            }
        }
        screen.view.keepsLayoutOnResize = true
        screen.view.hostedLayerFilter = {
            $0.style.image.hasPrefix("title:") || $0.style.image.hasPrefix("pinned:") || $0.style.image.hasPrefix("searchtag:")
        }
        view.onWindowChange = { [weak self] change in
            guard let self else { return }
            if case let .attachment(window) = change {
                self.windowChanged(window)
            }
            self.onWindowChange?(change)
        }
        if customTitle {
            screen.view.runtime.set("symbols", .list(ChatHeaderPanelsHooks.shared.scrambleSymbols.map(Value.string)))
        }
        if stripMetrics != .record(LoomRecord()) { screen.view.runtime.set("stripMetrics", stripMetrics) }
        NotificationCenter.default.addObserver(self, selector: #selector(skinChanged), name: LoomSkinHost.changed, object: nil)
        selectionDisposable.set((chatInteraction.presentationUpdates |> map { Self.selectionValue($0.value) } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, value != self.selection else { return }
            self.selection = value
            self.refreshSelectionRegion()
            self.flush()
        }))
    }

    static func selectionValue(_ state: ChatPresentationInterfaceState) -> Value {
        guard let selection = state.selectionState else { return .null }
        return .record(LoomRecord([
            "count": .int(selection.selectedIds.count), "canDelete": .bool(state.canInvokeBasicActions.delete),
            "canForward": .bool(state.canInvokeBasicActions.forward), "canSendNow": .bool(state.canSendSelectionNow), "report": .bool(state.reportMode != nil),
            "peerKind": .string(state.selectionPeerKind), "reason": .string(state.reportMode.map { String(describing: $0.reason) } ?? ""),
        ]))
    }

    private func refreshSelectionRegion() {
        let region = request("headerSelection", ["selection": selection])?["region"]
        regions.selection = ChatHeaderInlineLayout.bubble(region)
        updateHitTestRegions()
    }

    @objc private func skinChanged() {
        let next = LoomSkinHost.chatMetrics(for: "chat.header.stack")
        guard next != stripMetrics else { return }
        stripMetrics = next
        screen.view.runtime.set("stripMetrics", next)
        view.superview?.needsLayout = true
    }

    func request(_ name: String, _ facts: LoomRecord) -> LoomRecord? {
        request(name, facts, in: view.runtime)
    }

    private func request(_ name: String, _ facts: LoomRecord, in runtime: LoomRuntime) -> LoomRecord? {
        defer { result = nil }
        return runtime.handle(name, [.record(facts)]) ? result : nil
    }

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if name == "headerResult", case let .record(record)? = args.first {
            result = record
        }
    }

    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    public func loomRuntimeWillScheduleActions(_: LoomRuntime) {}

    func clusterActions(_ facts: Value) -> LoomRecord? {
        if clusterPolicyHost === view.runtime, let (previous, actions) = lastClusterActions, previous == facts {
            return actions
        }
        guard let actions = clusterRequest("actions", ["customActions": facts]) else { return nil }
        lastClusterActions = (facts, actions)
        return actions
    }

    func clusterRequest(_ command: String, _ facts: LoomRecord) -> LoomRecord? {
        let runtime = view.runtime
        if clusterPolicyHost !== runtime {
            clusterPolicyHost = runtime
            usesBundledClusterPolicy = false
            lastClusterActions = nil
        }
        let facts = facts.merging(["clusterCommand": .string(command)])
        if !usesBundledClusterPolicy {
            if case let .record(decision)? = request("headerPlan", facts, in: runtime)?["clusterPolicy"] {
                return decision
            }
            usesBundledClusterPolicy = true
        }
        guard let bundledClusterPolicy else { return nil }
        let bar = runtime.value(of: "doc") ?? .null
        bundledClusterPolicy.set("doc", bar)
        guard case let .record(decision)? = request("headerPlan", facts, in: bundledClusterPolicy)?["clusterPolicy"] else { return nil }
        if let updated = bundledClusterPolicy.value(of: "doc"), updated != bar {
            runtime.set("doc", updated)
        }
        return decision
    }

    func plan(_ facts: LoomRecord) -> ChatHeaderInlineLayout? {
        let runtime = screen.view.runtime
        let done: Value = if case let .record(bar)? = runtime.value(of: "doc") {
            bar["done"] ?? .bool(false)
        } else {
            .bool(false)
        }
        let facts = facts.merging(["stripMetrics": stripMetrics, "done": done])
        if let latestPlan, latestPlan.runtime === runtime, latestPlan.facts == facts { return latestPlan.plan }
        guard let plan = sharedPlan(facts, runtime: runtime) else { return nil }
        latestPlan = (runtime, facts, plan)
        return plan
    }

    private func sharedPlan(_ facts: LoomRecord, runtime: LoomRuntime) -> ChatHeaderInlineLayout? {
        if let index = Self.recentPlans.firstIndex(where: { $0.facts == facts && $0.document == runtime.document }) {
            let recent = Self.recentPlans.remove(at: index)
            Self.recentPlans.insert(recent, at: 0)
            return recent.plan
        }
        guard let plan = request("headerPlan", facts).flatMap(ChatHeaderInlineLayout.init) else { return nil }
        Self.recentPlans.insert((runtime.document, facts, plan), at: 0)
        if Self.recentPlans.count > Self.recentPlanLimit { Self.recentPlans.removeLast() }
        return plan
    }

    func setStatusDots(_ active: Bool) {
        guard showsStatusDots != active else { return }
        showsStatusDots = active
        _ = screen.view.runtime.handle("statusDots", [.bool(active)])
    }

    private func windowChanged(_ window: NSWindow?) {
        if window == nil { stopTrackingPress() }
        if window != nil, showsStatusDots {
            _ = screen.view.runtime.handle("statusDots", [.bool(true)])
        }
    }

    private var batchDepth = 0
    private var batchFlush = false
    private var batchId = 0
    private var pendingFrame: (frame: NSRect, transition: ContainedViewLayoutTransition)?

    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        prunePartImages()
        let flush = batchFlush
        batchFlush = false
        batchId &+= 1
        let resized = applyFrame()
        if resized ? screen.view.hasPendingUpdate : flush {
            screen.view.updateNow()
        }
        if resized || flush {
            refreshAnchors()
        }
    }

    private func flush() {
        if batchDepth > 0 {
            batchFlush = true
            return
        }
        prunePartImages()
        screen.view.updateNow()
        refreshAnchors()
    }

    func flushNow() {
        prunePartImages()
        if !applyFrame() || screen.view.hasPendingUpdate {
            screen.view.updateNow()
        }
    }

    private func applyFrame() -> Bool {
        guard let pendingFrame else { return false }
        self.pendingFrame = nil
        let size = view.bounds.size
        pendingFrame.transition.updateFrame(view: view, frame: pendingFrame.frame)
        return view.bounds.size != size
    }

    func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        pendingFrame = (frame, transition)
        if batchDepth == 0, applyFrame() {
            refreshAnchors()
        }
    }

    func attach(_ part: ChatHeaderLoomPanelView, key: String?) -> String {
        let resolved = parts.attach(part, key: key)
        retiringParts.remove(resolved)
        partImages[resolved] = part.images
        return resolved
    }

    func detach(_ key: String) {
        guard !key.isEmpty, parts[key] == nil else { return }
        if Self.barKeys.contains(key) {
            removePart(key)
        } else {
            retire(key)
        }
    }

    static func menuSlot(_ key: String) -> String {
        "menu." + key
    }

    private func prunePartImages() {
        for key in partImages.keys where parts[key] == nil {
            detach(key)
        }
    }

    private func removePart(_ key: String) {
        parts.remove(key)
        anchors.remove(slot: Self.menuSlot(key))
        partImages[key] = nil
    }

    private func retire(_ key: String) {
        guard retiringParts.insert(key).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retireDelay) { [weak self] in
            guard let self, self.retiringParts.remove(key) != nil, self.parts[key] == nil else { return }
            self.removePart(key)
            guard self.records.removeValue(forKey: key) != nil else { return }
            self.screen.view.runtime.set("parts", .record(self.records))
        }
    }

    func routesImages(_ key: String) -> Bool {
        parts[key] != nil || partImages[key] != nil
    }

    func imageSource(for key: String) -> LoomImageSource? {
        parts[key]?.images ?? partImages[key]
    }

    var imageSources: [LoomImageSource] {
        parts.imageSources
    }

    func set(_ part: ChatHeaderLoomPanelView, _ value: Value) {
        let key = part.documentKey
        guard !key.isEmpty else { return }
        if customTitle && key == "title" {
            _ = screen.view.runtime.handle("setHeaderTitle", [value, .bool(view.window != nil)])
        } else if Self.barKeys.contains(key) {
            screen.view.runtime.set(key, value)
        } else {
            guard records[key] != value else { return }
            records[key] = value
            screen.view.runtime.set("parts", .record(records))
        }
    }

    func updatePillStatus(_ status: String) {
        guard let lastPill else { return }
        updatePill(lastPill.merging(["value": .string(status)]))
        if screen.view.hasPendingUpdate {
            if batchDepth > 0 {
                batchFlush = true
            } else {
                screen.view.updateNow()
            }
        }
    }

    private func updatePill(_ pill: LoomRecord) {
        guard lastPill != pill else { return }
        lastPill = pill
        screen.view.runtime.set("pillAX", .record(pill))
    }

    private func updateHitTestRegions() {
        let rects = regions.rects
        if let viewport = popupPlacement?.viewport() {
            let local = viewport.offsetBy(dx: -frame.minX, dy: -frame.minY)
            view.hitTestRegions = rects.map { $0.intersection(local) }
        } else {
            view.hitTestRegions = rects
        }
    }

    func update(bar: LoomRecord, height: CGFloat, pill: LoomRecord, presentation: TelegramPresentationTheme, transition: ContainedViewLayoutTransition) {
        updatePill(pill)
        if backgroundPresentation !== presentation {
            backgroundPresentation = presentation
            let color = presentation.colors.background
            barBackground = LoomColorComponents.rgbaList(color.usingColorSpace(.sRGB) ?? color)
        }
        let chatTheme = presentation !== theme
        if let lastBarInput, lastBarInput == (bar, height, barBackground, chatTheme) {
            updateHitTestRegions()
            return
        }
        lastBarInput = (bar, height, barBackground, chatTheme)
        regions.bar = bar.compactMap { ChatHeaderInlineLayout.bubble($0.value) }
        updateHitTestRegions()
        let motion = ChatHeaderLoomMotion.named(transition)
        screen.view.runtime.set("doc", .record(bar.merging([
            "on": .bool(true), "height": .double(Double(height)), "background": barBackground, "chatTheme": .bool(chatTheme), "dark": .bool(presentation.colors.isDark),
            "duration": .double(motion.duration), "curve": .string(motion.curve),
        ])))
        if selection != .null { refreshSelectionRegion() }
        flush()
    }

    func update(stack: ChatHeaderDocumentStack, inline: ChatHeaderDocumentInline, preserveMotion: Bool = false) {
        guard stack != lastStack || inline != lastInline else { return }
        let facts: LoomRecord = [
            "width": .double(Double(stack.frame?.width ?? 0)),
            "stack": stack.record, "inline": inline.record, "preserve": .bool(preserveMotion),
            "batch": batchDepth > 0 ? .int(batchId) : .null,
        ]
        if lastInline?.slot?.key != inline.slot?.key {
            preparePanels(facts)
        }
        regions.stack = stack.frame
        regions.inline = inline.frame
        updateHitTestRegions()
        lastStack = stack
        lastInline = inline
        _ = screen.view.runtime.handle("headerPanels", [.record(facts)])
        if screen.view.hasPendingUpdate { flush() }
    }

    func prepareRemoval(animated: Bool) {
        preparePanels(["removal": .bool(true), "animated": .bool(animated)])
    }

    private func preparePanels(_ facts: LoomRecord) {
        if request("headerPrepare", facts)?["flush"]?.isTruthy == true {
            flushNow()
        }
    }

    func stackKeys() -> [String] {
        lastStack?.slots.map(\.key) ?? []
    }

    func applyPresentation(_ presentation: TelegramPresentationTheme?) {
        screen.presentationOverride = presentation === theme ? nil : presentation
    }

    public func anchor(for id: String, slot: String = "action") -> NSView? {
        anchors.anchor(for: id, slot: slot, in: view)
    }

    private func refreshAnchors() {
        anchors.refresh(in: view)
    }

    private func perform(_ action: LoomChatHeaderAction, namespace: String, arguments: [Value]) {
        guard namespace.last == "|" else { return }
        let key = String(namespace.dropLast())
        if key == "bar" {
            onBarAction?(action)
        } else if let part = parts[key] {
            part.tappedElementId = pointerElementId(key: key)
            part.perform(action, arguments: arguments)
        }
    }

    private func pointerElementId(key: String) -> String? {
        guard let window = view.window else { return nil }
        let point = screen.view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard screen.view.bounds.contains(point) else { return nil }
        let prefix = key + "|"
        return screen.view.deepestElement(at: point, where: { $0.style.id.hasPrefix(prefix) })?.style.id
    }

    private func pressGlass(_ arguments: [Value]) {
        guard arguments.count == 4, let id = arguments[0].asString, let phase = arguments[1].asString,
              let dx = arguments[2].asFiniteDouble, let dy = arguments[3].asFiniteDouble,
              let element = screen.view.element(id: id) else { return }
        let transform = phase == "release" ? nil : LoomView.glassPressTransform(size: element.frame.size, stretch: NSPoint(x: dx, y: dy))
        screen.view.pressGlass(id: id, transform: transform, motion: phase == "release" ? .liftOff : phase == "lift" ? .liftOn : .immediate)
    }

    private func trackPress(_ arguments: [Value]) {
        guard arguments.count == 3, let kind = arguments[0].asString, let id = arguments[1].asString else { return }
        stopTrackingPress(notify: false)
        guard arguments[2].isTruthy, let window = view.window, let down = Platform.current.input.nativeEvent,
              down.window === window, down.type == .leftMouseDown else { return }
        let start = screen.view.convert(down.locationInWindow, from: nil)
        endTrackedPress = { [weak self] in
            if kind == "call" {
                self?.screen.handle("groupCallPressed", [.string(id), false])
            } else {
                self?.screen.handle("headerPress", [.string(id), .string(kind), false])
            }
        }
        pressMonitor = Platform.current.input.monitorLocal(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self, weak window] event in
            guard let self else { return event }
            if event.type == .leftMouseUp || self.view.window !== window {
                self.stopTrackingPress()
            } else if event.window === window {
                let point = self.screen.view.convert(event.locationInWindow, from: nil)
                if kind == "call" {
                    let target = self.screen.view.deepestElement(at: point) {
                        $0.style.id == id + "open" || $0.style.id == id + "join" || $0.style.id == id + "timer"
                    }?.style.id ?? ""
                    self.screen.handle("groupCallDrag", [.string(id), .string(target)])
                } else {
                    self.screen.handle("headerDrag", [.string(id), .double(point.x - start.x), .double(point.y - start.y), false])
                }
            }
            return event
        }
    }

    private func stopTrackingPress(notify: Bool = true) {
        if let pressMonitor { pressMonitor.cancel() }
        pressMonitor = nil
        let end = endTrackedPress
        endTrackedPress = nil
        if notify { end?() }
    }

    deinit {
        stopTrackingPress(notify: false)
        selectionDisposable.dispose()
    }
}

extension ChatHeaderLoomMotion {
    static func named(_ transition: ContainedViewLayoutTransition) -> ChatHeaderLoomMotion {
        if case let .animated(duration, .spring) = transition {
            return ChatHeaderLoomMotion(duration: duration, curve: "spring")
        }
        return ChatHeaderLoomMotion(transition)
    }
}
