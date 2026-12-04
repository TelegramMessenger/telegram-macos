import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

final class ChatInputGlassPressRelay {
    var onPress: ((CATransform3D?, LoomGlassPressMotion) -> Void)?
    var referenceSize: ((Control) -> NSSize?)?
    private var start: NSPoint?
    private var stretch: CGPoint = .zero

    private func reference(_ control: Control) -> NSSize? {
        if let referenceSize {
            return referenceSize(control)
        }
        return control.interactiveGlassView?.bounds.size
    }

    func mouseDown(_ control: Control, _ event: NSEvent) {
        guard let onPress, control.userInteractionEnabled, control.isEnabled, let size = reference(control) else { return }
        start = control.convert(event.locationInWindow, from: nil)
        stretch = .zero
        onPress(LoomView.glassPressTransform(size: size, stretch: .zero), .liftOn)
    }

    func mouseDragged(_ control: Control, _ event: NSEvent) {
        guard let onPress, control.userInteractionEnabled, control.isEnabled, let start, let size = reference(control) else { return }
        let current = control.convert(event.locationInWindow, from: nil)
        let next = CGPoint(x: current.x - start.x, y: current.y - start.y)
        guard next != stretch else { return }
        stretch = next
        onPress(LoomView.glassPressTransform(size: size, stretch: next), .immediate)
    }

    func mouseUp() {
        guard start != nil else { return }
        start = nil
        stretch = .zero
        onPress?(nil, .liftOff)
    }

    func reset() {
        guard start != nil else { return }
        start = nil
        stretch = .zero
        onPress?(nil, .immediate)
    }
}

final class ChatInputGlassPressImageButton: ImageButton {
    let glassPress = ChatInputGlassPressRelay()

    override func mouseDown(with event: NSEvent) {
        glassPress.mouseDown(self, event)
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        glassPress.mouseDragged(self, event)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        glassPress.mouseUp()
        super.mouseUp(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            glassPress.reset()
        }
    }
}

final class ChatInputRootGlassLoomHost {
    enum Slot: Int, CaseIterable {
        case attach
        case text
        case voice
        case botMenu
        case keyboard

        var id: String {
            switch self {
            case .attach: return "glass.attach"
            case .text: return "glass.text"
            case .voice: return "glass.voice"
            case .botMenu: return "glass.botMenu"
            case .keyboard: return "glass.keyboard"
            }
        }
    }

    struct Motion: Equatable {
        var duration: Double
        var curve: String

        var isAnimated: Bool {
            duration > 0
        }

        static let immediate = Motion(duration: 0, curve: "easeOut")
        static let fieldSpring = Motion(duration: 0.5, curve: "cubic-bezier(0.35, 1.35, 0.5, 1)")

        init(duration: Double, curve: String) {
            self.duration = duration
            self.curve = curve
        }

        init(_ transition: ContainedViewLayoutTransition) {
            switch transition {
            case .immediate:
                self.init(duration: 0, curve: "easeOut")
            case let .animated(duration, curve):
                switch curve {
                case .spring:
                    self.init(duration: duration, curve: "cubic-bezier(0.5, 1.133333, 1, 1)")
                case .linear:
                    self.init(duration: duration, curve: "linear")
                case .easeOut:
                    self.init(duration: duration, curve: "easeOut")
                case .easeInOut, .legacy:
                    self.init(duration: duration, curve: "easeInOut")
                }
            }
        }
    }

    final class Container: View {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func isAccessibilityElement() -> Bool {
            false
        }

        override func accessibilityChildren() -> [Any]? {
            []
        }
    }

    private struct Entry {
        var frame: NSRect?
        var hidden = true
        var motion = Motion.immediate

        var visible: Bool {
            !hidden && frame != nil
        }
    }

    private struct Member: Equatable {
        let frame: NSRect
        let visible: Bool
        let motion: Motion

        init(frame: NSRect?, on: Bool, motion: Motion, height: CGFloat) {
            let f = frame ?? .zero
            self.frame = NSRect(x: f.minX, y: height - f.maxY, width: max(0, f.width), height: max(0, f.height))
            self.visible = on && frame != nil
            self.motion = motion
        }

        var value: Value {
            .record(LoomRecord([
                "on": .bool(visible),
                "x": .double(Double(frame.minX)),
                "y": .double(Double(frame.minY)),
                "w": .double(Double(frame.width)),
                "h": .double(Double(frame.height)),
                "d": .double(motion.isAnimated ? motion.duration : 0),
                "c": .string(motion.curve),
            ]))
        }
    }

    static let minimumCanvasHeight: CGFloat = 512
    static let canvasStep: CGFloat = 256

    let screen: ChatInputPartScreen
    let container = Container()
    private var entries = Array(repeating: Entry(), count: Slot.allCases.count)
    private var held = Set<Slot>()
    private var seeds: [Slot: NSRect] = [:]
    private var pushed: [Member]
    private var glassValue: Value
    private var pushedGlass: Value
    private var tint: Value
    private var appearance: String
    private var width: CGFloat
    private var height: CGFloat
    private weak var cachedContainer: GlassContainerView?

    convenience init?(context: any AccountContextProtocol, size: NSSize, chatTheme: TelegramPresentationTheme) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: environment, size: size, chatTheme: chatTheme)
    }

    init?(environment: LoomUIEnvironment, size: NSSize, chatTheme: TelegramPresentationTheme) {
        let width = max(0, size.width)
        let height = Self.canvasHeight(for: size.height, current: 0)
        let tint = Self.tint(chatTheme)
        let appearance = Self.appearance(chatTheme)
        let glassValue = Self.glassRecord(width: width, height: height, tint: tint, appearance: appearance)
        let off = Member(frame: nil, on: false, motion: .immediate, height: height)
        let pushed = Array(repeating: off, count: Slot.allCases.count)
        let offValue = off.value
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.glass", bundle: .module), environment: environment, account: nil, frame: frame, state: ["g": glassValue, "a": offValue, "t": offValue, "v": offValue, "b": offValue, "k": offValue], images: nil) else { return nil }
        self.screen = screen
        self.pushed = pushed
        self.glassValue = glassValue
        self.pushedGlass = glassValue
        self.tint = tint
        self.appearance = appearance
        self.width = width
        self.height = height
        container.frame = frame
        screen.embedded?.view.keepsLayoutOnResize = true
        screen.view.frame = container.bounds
        container.addSubview(screen.view)
    }

    var view: NSView {
        container
    }

    static func canvasHeight(for height: CGFloat, current: CGFloat) -> CGFloat {
        let needed = max(minimumCanvasHeight, ceil(max(0, height) / canvasStep) * canvasStep)
        return max(current, needed)
    }

    static func tint(_ chatTheme: TelegramPresentationTheme) -> Value {
        tintValue(chatTheme.colors.background.withAlphaComponent(0.4))
    }

    static func tintValue(_ color: NSColor) -> Value {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent)), .double(Double(rgb.alphaComponent))])
    }

    static func appearance(_ chatTheme: TelegramPresentationTheme) -> String {
        if chatTheme.colors.isDark == theme.colors.isDark {
            return ""
        }
        return chatTheme.colors.isDark ? "dark" : "light"
    }

    static func glassRecord(width: CGFloat, height: CGFloat, tint: Value, appearance: String) -> Value {
        .record(LoomRecord([
            "w": .double(Double(width)),
            "h": .double(Double(height)),
            "tint": tint,
            "appearance": .string(appearance),
        ]))
    }

    static func record(frame: NSRect?, on: Bool, motion: Motion, height: CGFloat) -> Value {
        Member(frame: frame, on: on, motion: motion, height: height).value
    }

    private func member(_ slot: Slot, motion: Motion) -> Member {
        Member(frame: entries[slot.rawValue].frame, on: isVisible(slot), motion: motion, height: height)
    }

    func layout(size: NSSize) {
        let nextWidth = max(0, size.width)
        let nextHeight = Self.canvasHeight(for: size.height, current: height)
        guard nextWidth != width || nextHeight != height else { return }
        let heightChanged = nextHeight != height
        width = nextWidth
        height = nextHeight
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        container.frame = frame
        glassValue = Self.glassRecord(width: width, height: height, tint: tint, appearance: appearance)
        if heightChanged {
            let values = Slot.allCases.map { member($0, motion: .immediate) }
            push(values, animated: false)
        }
    }

    func update(chatTheme: TelegramPresentationTheme) {
        let nextTint = Self.tint(chatTheme)
        let nextAppearance = Self.appearance(chatTheme)
        guard nextTint != tint || nextAppearance != appearance else { return }
        tint = nextTint
        appearance = nextAppearance
        glassValue = Self.glassRecord(width: width, height: height, tint: tint, appearance: appearance)
        pushGlass()
    }

    func isVisible(_ slot: Slot) -> Bool {
        entries[slot.rawValue].visible && !held.contains(slot)
    }

    func frame(_ slot: Slot) -> NSRect? {
        entries[slot.rawValue].frame
    }

    func set(_ slot: Slot, frame: NSRect?, hidden: Bool, motion: Motion, from seed: NSRect? = nil) {
        let wasVisible = isVisible(slot)
        var entry = entries[slot.rawValue]
        let stale = entry.frame
        if let frame {
            entry.frame = frame
        }
        entry.hidden = hidden
        entry.motion = motion
        entries[slot.rawValue] = entry
        seeds[slot] = nil
        guard motion.isAnimated, isVisible(slot), let target = entry.frame else { return }
        if let seed {
            if seed != target {
                seeds[slot] = seed
            }
        } else if !wasVisible, let stale, stale != target {
            seeds[slot] = stale
        }
    }

    func hold(_ slot: Slot, _ isHeld: Bool) {
        guard held.contains(slot) != isHeld else { return }
        if isHeld {
            held.insert(slot)
        } else {
            held.remove(slot)
        }
        var values = pushed
        values[slot.rawValue] = member(slot, motion: .immediate)
        push(values, animated: false)
    }

    func commit() {
        if !seeds.isEmpty {
            var values = pushed
            for (slot, frame) in seeds {
                values[slot.rawValue] = Member(frame: frame, on: true, motion: .immediate, height: height)
            }
            seeds.removeAll()
            push(values, animated: false, flushImmediately: true)
        }
        var animated = false
        var values = pushed
        for slot in Slot.allCases {
            let index = slot.rawValue
            let next = member(slot, motion: entries[index].motion)
            let previous = pushed[index]
            if next.motion.isAnimated {
                guard next.frame != previous.frame || next.visible != previous.visible else { continue }
                animated = true
            }
            if next != previous {
                values[index] = next
            }
        }
        push(values, animated: animated)
    }

    func start(_ frames: [Slot: NSRect]) {
        guard !frames.isEmpty else { return }
        var values = pushed
        for (slot, frame) in frames {
            entries[slot.rawValue].frame = frame
            seeds[slot] = nil
            stopAnimations(slot)
            values[slot.rawValue] = member(slot, motion: .immediate)
        }
        push(values, animated: false, flushImmediately: true)
    }

    func stopAnimations() {
        for slot in Slot.allCases {
            stopAnimations(slot)
        }
    }

    private var presenter: (view: LoomView, prefix: String)? {
        screen.glassPresenter
    }

    private func stopAnimations(_ slot: Slot) {
        guard let presenter = self.presenter else { return }
        presenter.view.removeLayerAnimations(id: presenter.prefix + slot.id)
        guard let ghost = presenter.view.hostedGlassView(id: presenter.prefix + slot.id) as? LiquidGlassView else { return }
        ghost.layer?.removeAllAnimations()
        ghost.appearanceContainer.layer?.removeAllAnimations()
        ghost.effectView.layer?.removeAllAnimations()
    }

    func ghost(_ slot: Slot) -> LiquidGlassView? {
        guard isVisible(slot) else { return nil }
        guard let presenter = self.presenter else { return nil }
        return presenter.view.hostedGlassView(id: presenter.prefix + slot.id) as? LiquidGlassView
    }

    static func slot(role: String) -> Slot? {
        switch role {
        case "attach", "ai": return .attach
        case "send": return .voice
        case "botmenu": return .botMenu
        default: return nil
        }
    }

    func press(role: String, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard let slot = Self.slot(role: role) else { return false }
        press(slot, transform: transform, motion: motion)
        return true
    }

    func press(_ slot: Slot, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard isVisible(slot) else { return }
        if slot == .attach {
            screen.pressContent(roles: ["attach", "ai"], transform: transform, motion: motion)
        }
        if screen.forwardGlassPress(id: slot.id, transform: transform, motion: motion) { return }
        guard let presenter = self.presenter else { return }
        presenter.view.pressGlass(id: presenter.prefix + slot.id, transform: transform, motion: motion)
    }

    func visibleFrame(_ slot: Slot, in view: NSView) -> NSRect? {
        guard let presenter = self.presenter else { return nil }
        guard isVisible(slot), mergesGlass, presenter.view.isGlassGrouped(id: presenter.prefix + slot.id), let rect = presenter.view.hostedGlassFrame(id: presenter.prefix + slot.id) else { return nil }
        return view.convert(rect, from: presenter.view)
    }

    var glassContainerView: GlassContainerView? {
        guard let root = presenter?.view else { return nil }
        if let cachedContainer, cachedContainer.isDescendant(of: root) {
            return cachedContainer
        }
        let found = Self.find(in: root)
        cachedContainer = found
        return found
    }

    var mergesGlass: Bool {
        if let container = glassContainerView {
            return !(container.glassContainer is LegacyGlassEffectContainerView)
        }
        if #available(macOS 26.0, *) {
            return System.liquidGlass
        }
        return false
    }

    private static func find(in view: NSView) -> GlassContainerView? {
        if let container = view as? GlassContainerView {
            return container
        }
        for subview in view.subviews {
            if let found = find(in: subview) {
                return found
            }
        }
        return nil
    }

    private func pushGlass() {
        push(pushed, animated: false)
    }

    private func push(_ values: [Member], animated: Bool, flushImmediately: Bool = false) {
        let membersChanged = values != pushed
        guard membersChanged || glassValue != pushedGlass else { return }
        let name = membersChanged ? "update" : "glass"
        var arguments = [glassValue]
        if membersChanged {
            arguments.append(contentsOf: values.map(\.value))
        }
        pushed = values
        pushedGlass = glassValue
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let frame = container.bounds
        if let embedded = screen.embedded, embedded.view.frame != frame {
            embedded.view.runtime.handle(name, arguments)
            embedded.view.frame = frame
        } else {
            if screen.view.frame != frame {
                screen.view.frame = frame
            }
            screen.handle(name, arguments, timing: flushImmediately ? .immediate : .layout)
        }
        CATransaction.commit()
    }
}
