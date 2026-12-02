import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TGUIKit

final class ChatHeaderDocumentView: View {
    static let barKeys: Set<String> = ["back", "cluster", "title"]
    static let pressRegions: Set<String> = ["panels", "pinned"]
    static let retireDelay: Double = 0.3

    let screen: LoomEmbeddedScreen
    private let documentImages: ChatHeaderDocumentImages
    private let parts = ChatHeaderDocumentParts()
    private var retiringParts: Set<String> = []
    private var partImages: [String: LoomImageSource] = [:]
    private var records: [String: Value] = [:]
    private var regions = ChatHeaderDocumentRegions()
    private var lastPillAccessibility: ChatHeaderDocumentBar.PillAccessibility?
    private var lastBarInput: (bar: ChatHeaderDocumentBar, tint: Value, appearance: String)?
    private weak var tintPresentation: TelegramPresentationTheme?
    private var barTint: Value = .null
    private var lastStack: ChatHeaderDocumentStack?
    private(set) var lastInline: Value?
    private let anchors = ChatHeaderDocumentAnchors()

    var onBarAction: ((LoomChatHeaderAction) -> Void)?

    init?(_ chatInteraction: ChatInteraction, environment: LoomUIEnvironment?, size: NSSize) {
        guard let environment = environment ?? ChatHeaderLoomPanels.environment(chatInteraction) else { return nil }
        let images = ChatHeaderDocumentImages(fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages)
        weak var owner: ChatHeaderDocumentView?
        let libraries = ChatHeaderLoomPanels.libraries(chatInteraction, panel: .never(), perform: { namespace, action, arguments in
            owner?.perform(action, namespace: namespace, arguments: arguments)
        })
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.header.stack", bundle: .module),
            environment: environment,
            account: nil,
            frame: frame,
            libraries: libraries,
            images: images,
            media: { element, _ in owner?.media(element) },
            rendersInitially: false
        ) else { return nil }
        self.screen = screen
        self.documentImages = images
        super.init(frame: frame)
        owner = self
        images.document = self
        backgroundColor = .clear
        layer?.masksToBounds = false
        screen.view.keepsLayoutOnResize = true
        screen.view.frame = bounds
        addSubview(screen.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    private var batchDepth = 0
    private var batchFlush = false
    private var inlineUnflushed = false

    func batch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        prunePartImages()
        let flush = batchFlush
        batchFlush = false
        inlineUnflushed = false
        if applyScreenFrame() {
            if screen.view.hasPendingUpdate {
                screen.view.updateNow()
            }
            refreshAnchors()
        } else if flush {
            screen.view.updateNow()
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
        if !applyScreenFrame() || screen.view.hasPendingUpdate {
            screen.view.updateNow()
        }
    }

    @discardableResult
    private func applyScreenFrame() -> Bool {
        guard screen.view.frame != bounds else { return false }
        screen.view.frame = bounds
        return true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if batchDepth == 0 {
            applyScreenFrame()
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

    func hasPart(_ key: String) -> Bool {
        parts[key] != nil
    }

    func part(_ key: String) -> ChatHeaderLoomPanelView? {
        parts[key]
    }

    func routesImages(_ key: String) -> Bool {
        hasPart(key) || partImages[key] != nil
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
        if Self.barKeys.contains(key) {
            screen.view.runtime.set(key, value)
        } else {
            guard records[key] != value else { return }
            records[key] = value
            screen.view.runtime.set("parts", .record(records))
        }
    }

    func updatePillStatus(_ status: String) {
        guard var accessibility = lastPillAccessibility else { return }
        accessibility.value = status
        updatePillAccessibility(accessibility)
        if screen.view.hasPendingUpdate {
            if batchDepth > 0 {
                batchFlush = true
            } else {
                screen.view.updateNow()
            }
        }
    }

    private func updatePillAccessibility(_ accessibility: ChatHeaderDocumentBar.PillAccessibility) {
        guard lastPillAccessibility != accessibility else { return }
        lastPillAccessibility = accessibility
        screen.view.runtime.set("pillAX", accessibility.record)
    }

    func update(bar: ChatHeaderDocumentBar, presentation: TelegramPresentationTheme, transition: ContainedViewLayoutTransition) {
        var bar = bar
        updatePillAccessibility(bar.pillAccessibility)
        bar.pillAccessibility = .init()
        if tintPresentation !== presentation {
            tintPresentation = presentation
            barTint = ChatHeaderStackLoom.tint(presentation)
        }
        let appearance = ChatHeaderStackLoom.appearance(presentation, global: theme)
        if lastBarInput?.bar != bar || lastBarInput?.tint != barTint || lastBarInput?.appearance != appearance {
            regions.bar = bar.hitRegions
            lastBarInput = (bar, barTint, appearance)
            let record = bar.record(tint: barTint, appearance: appearance, motion: ChatHeaderStackLoom.motion(transition))
            screen.view.runtime.set("doc", record)
            flush()
        }
    }

    func update(stack: ChatHeaderDocumentStack, inline: Value, inlineFrame: NSRect?, preserveStackMotion: Bool = false) {
        let lastStack = self.lastStack
        let stack = preserveStackMotion ? stack.keepingMotion(from: lastStack) : stack
        regions.stack = stack.frame
        regions.inline = inlineFrame
        var changed = false
        if lastStack?.frame?.width != stack.frame?.width {
            screen.view.runtime.set("stackWidth", .double(Double(stack.frame?.width ?? 0)))
            changed = true
        }
        if lastStack.map({ !stack.hasSameRecord(as: $0) }) ?? true {
            screen.view.runtime.set("stack", stack.record)
            changed = true
        }
        self.lastStack = stack
        let inline = inlineUnflushed ? ChatHeaderDocumentLayout.keepingAppearFade(inline, pending: lastInline) : inline
        if inline != lastInline {
            lastInline = inline
            inlineUnflushed = batchDepth > 0
            screen.view.runtime.set("inline", inline)
            changed = true
        }
        if changed {
            flush()
        }
    }

    func prepareRemoval(animated: Bool) {
        var changed = setStackExit(animated: animated)
        if let lastInline {
            let updated = ChatHeaderDocumentLayout.withExit(lastInline, animated: animated)
            if updated != lastInline {
                self.lastInline = updated
                screen.view.runtime.set("inline", updated)
                changed = true
            }
        }
        if changed {
            flushNow()
        }
    }

    func stackKeys() -> [String] {
        lastStack?.slots.map(\.key) ?? []
    }

    func prepareStackExit(animated: Bool) {
        guard setStackExit(animated: animated) else { return }
        flushNow()
    }

    private func setStackExit(animated: Bool) -> Bool {
        guard var stack = lastStack, stack.animated != animated || stack.immediateSlot != nil else { return false }
        stack.animated = animated
        stack.immediateSlot = nil
        lastStack = stack
        screen.view.runtime.set("stack", stack.record)
        return true
    }

    func prepareInlineExit(animated: Bool) {
        guard let lastInline else { return }
        let updated = ChatHeaderDocumentLayout.withExit(lastInline, animated: animated)
        guard updated != lastInline else { return }
        self.lastInline = updated
        screen.view.runtime.set("inline", updated)
        flushNow()
    }

    func applyPresentation(_ presentation: TelegramPresentationTheme?) {
        screen.presentationOverride = presentation === theme ? nil : presentation
    }

    func anchor(for id: String, slot: String = "action") -> NSView? {
        anchors.anchor(for: id, slot: slot, in: self, screen: screen.view)
    }

    private func refreshAnchors() {
        anchors.refresh(in: self, screen: screen.view)
    }

    private func perform(_ action: LoomChatHeaderAction, namespace: String, arguments: [Value]) {
        guard namespace.last == "|" else { return }
        let key = String(namespace.dropLast())
        if key == "bar" {
            onBarAction?(action)
        } else if let part = parts[key] {
            let fallbackAnchor = action == .botSettingsMenu ? namespace + "setup" : nil
            part.tappedElementId = pointerElementId(key: key) ?? fallbackAnchor
            part.perform(action, arguments: arguments)
        }
    }

    private func pointerElementId(key: String) -> String? {
        guard let window else { return nil }
        let point = screen.view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard screen.view.bounds.contains(point) else { return nil }
        let prefix = key + "|"
        return screen.view.deepestElement(at: point, where: { $0.style.id.hasPrefix(prefix) })?.style.id
    }

    private func media(_ element: Element) -> LoomNativeControl? {
        parts.media(element)
    }

    private weak var pressTarget: NSView?
    private weak var activePress: NSView?
    private weak var activeRightPress: NSView?
    private var pressRegion: (id: String, start: NSPoint, size: NSSize)?
    private var pressedChild: (part: ChatHeaderLoomPanelView, id: String)?
    private var forwardingRightMouse = false
    private var forwardingScroll = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else {
            pressTarget = nil
            return nil
        }
        let local = convert(point, from: superview)
        guard let hitRegion = regions.region(at: local), let hit = super.hitTest(point) else {
            pressTarget = nil
            return nil
        }
        if hit === screen.view, Self.pressRegions.contains(hitRegion) {
            pressTarget = hit
            return self
        }
        pressTarget = nil
        return hit === self ? nil : hit
    }

    private func loomPoint(_ event: NSEvent) -> NSPoint {
        screen.view.convert(event.locationInWindow, from: nil)
    }

    private func childControl(at point: NSPoint) -> (part: ChatHeaderLoomPanelView, id: String)? {
        var found: (part: ChatHeaderLoomPanelView, id: String)?
        _ = screen.view.deepestElement(at: point, where: { element in
            guard found == nil, let routed = ChatHeaderDocumentLayout.route(element.style.id), let part = self.parts[routed.key] else { return false }
            guard type(of: part).childControlIds.contains(routed.id) else { return false }
            found = (part, routed.id)
            return true
        })
        return found
    }

    private func stretchesGlass(at point: NSPoint) -> Bool {
        guard let slot = screen.view.deepestElement(at: point, where: { $0.style.id.hasPrefix("slot.") }), let part = parts[String(slot.style.id.dropFirst(5))] else { return false }
        return !(part is ChatSearchRowLoomView || part is ChatSearchTagsLoomView || part is ChatHeaderMonoforumLoomView)
    }

    private func pressTransform(_ size: NSSize, stretch: NSPoint) -> CATransform3D {
        LoomView.glassPressTransform(size: size, stretch: CGPoint(x: stretch.x, y: stretch.y))
    }

    override func mouseDown(with event: NSEvent) {
        let point = loomPoint(event)
        let local = convert(event.locationInWindow, from: nil)
        if let child = childControl(at: point) {
            pressedChild = child
            child.part.childPressDidChange(child.id, pressed: true)
        } else if let id = regions.region(at: local), Self.pressRegions.contains(id), let frame = regions.frame(id), stretchesGlass(at: point) {
            pressRegion = (id, point, frame.size)
            screen.view.pressGlass(id: "glass." + id, transform: pressTransform(frame.size, stretch: .zero), motion: .liftOn)
        }
        activePress = pressTarget
        activePress?.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = loomPoint(event)
        if let pressRegion {
            let stretch = NSPoint(x: point.x - pressRegion.start.x, y: point.y - pressRegion.start.y)
            screen.view.pressGlass(id: "glass." + pressRegion.id, transform: pressTransform(pressRegion.size, stretch: stretch), motion: .immediate)
        }
        if let pressedChild {
            let current = childControl(at: point)
            pressedChild.part.childPressDidChange(pressedChild.id, pressed: current?.part === pressedChild.part && current?.id == pressedChild.id)
        }
        activePress?.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if let pressRegion {
            self.pressRegion = nil
            screen.view.pressGlass(id: "glass." + pressRegion.id, transform: nil, motion: .liftOff)
        }
        if let pressedChild {
            self.pressedChild = nil
            pressedChild.part.childPressDidChange(pressedChild.id, pressed: false)
        }
        let target = activePress
        activePress = nil
        target?.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !forwardingRightMouse, let target = pressTarget else {
            super.rightMouseDown(with: event)
            return
        }
        activeRightPress = target
        forwardingRightMouse = true
        target.rightMouseDown(with: event)
        forwardingRightMouse = false
    }

    override func rightMouseUp(with event: NSEvent) {
        guard !forwardingRightMouse, let target = activeRightPress else {
            super.rightMouseUp(with: event)
            return
        }
        activeRightPress = nil
        forwardingRightMouse = true
        target.rightMouseUp(with: event)
        forwardingRightMouse = false
    }

    override func scrollWheel(with event: NSEvent) {
        guard !forwardingScroll, let target = pressTarget else {
            super.scrollWheel(with: event)
            return
        }
        forwardingScroll = true
        target.scrollWheel(with: event)
        forwardingScroll = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        pressTarget?.acceptsFirstMouse(for: event) ?? super.acceptsFirstMouse(for: event)
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        [screen.view]
    }
}

final class ChatHeaderBarModel {
    enum Button: String, CaseIterable {
        case call
        case forum
        case panel
        case search
        case menu
    }

    struct State: Equatable {
        var hidden = false
        var image: CGImage?
        var label = ""
        var value = ""
    }

    private var states: [Button: State] = [:]
    var done = false
    var doneDuration: Double = 0.2

    func state(_ button: Button) -> State {
        states[button] ?? State()
    }

    func update(_ button: Button, _ change: (inout State) -> Void) {
        var current = state(button)
        change(&current)
        states[button] = current
    }

    var visible: [Button] {
        Button.allCases.filter { !state($0).hidden }
    }

    var visibleCount: Int {
        Button.allCases.count - states.values.count(where: \.hidden)
    }
}
