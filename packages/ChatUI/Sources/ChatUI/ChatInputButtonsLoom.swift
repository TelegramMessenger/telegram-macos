import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import Localization
import LoomCore
import LoomUI

final class ChatInputButtonsLoomContainer: View {
    var hitRects: [NSRect] = []

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        guard hitRects.contains(where: { $0.contains(local) }) else { return nil }
        return super.hitTest(point)
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        []
    }
}

enum ChatInputButtonsLoomMotion {
    static func spring(duration: Double) -> Value {
        .record(LoomRecord([
            "mass": .double(3),
            "stiffness": .double(1000),
            "damping": .double(500),
            "springDuration": .double(0.5),
            "duration": .double(duration),
        ]))
    }

    static func record(_ transition: ContainedViewLayoutTransition) -> Value {
        switch transition {
        case .immediate:
            return .record(LoomRecord(["duration": .double(0)]))
        case let .animated(duration, curve):
            return animated(duration: duration, curve: curve)
        }
    }

    static func value(_ transition: ContainedViewLayoutTransition) -> Value {
        switch transition {
        case .immediate:
            return .double(0)
        case let .animated(duration, curve):
            return animated(duration: duration, curve: curve)
        }
    }

    private static func animated(duration: Double, curve: ContainedViewLayoutTransitionCurve) -> Value {
        switch curve {
        case .spring:
            return spring(duration: duration)
        case .linear:
            return .record(LoomRecord(["duration": .double(duration), "curve": .string("linear")]))
        case .easeOut:
            return .record(LoomRecord(["duration": .double(duration), "curve": .string("easeOut")]))
        case .easeInOut, .legacy:
            return .record(LoomRecord(["duration": .double(duration), "curve": .string("easeInOut")]))
        }
    }
}

enum ChatInputButtonsLoomForward {
    static func drag(_ arguments: [Value]) -> (dx: CGFloat, dy: CGFloat, ended: Bool) {
        func number(_ i: Int) -> CGFloat { i < arguments.count ? CGFloat(arguments[i].asDouble ?? 0) : 0 }
        return (number(0), number(1), arguments.count > 2 && arguments[2] == .bool(true))
    }
}

extension ChatInputPartScreen {
    var hostWindow: NSWindow? {
        menuView?.window ?? view.window
    }
}

final class ChatInputActionAnchor: Control, MorphHoldObserving {
    var onHold: ((Bool) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func mouseInside() -> Bool {
        guard let window else { return false }
        return NSPointInRect(convert(window.mouseLocationOutsideOfEventStream, from: nil), bounds)
    }

    func morphHoldDidChange(_ isHeld: Bool) {
        onHold?(isHeld)
    }

    static func place(_ current: inout ChatInputActionAnchor?, screen: ChatInputPartScreen?, rect: NSRect) -> ChatInputActionAnchor? {
        guard let parent = screen?.menuAnchor else { return current }
        return place(&current, in: parent, rect: rect)
    }

    static func place(_ current: inout ChatInputActionAnchor?, in parent: NSView, rect: NSRect) -> ChatInputActionAnchor {
        let anchor = current ?? ChatInputActionAnchor(frame: rect)
        current = anchor
        if anchor.superview !== parent {
            anchor.removeFromSuperview()
            parent.addSubview(anchor)
        }
        if anchor.frame != rect {
            anchor.frame = rect
        }
        return anchor
    }
}

final class ChatInputHoverDelay {
    private let timer = MetaDisposable()
    private(set) var hovering = false
    var interval: Double = 0.3

    func update(_ hovering: Bool, fire: @escaping () -> Void) {
        self.hovering = hovering
        guard hovering else {
            timer.set(nil)
            return
        }
        timer.set((Signal<Void, NoError>.single(()) |> delay(interval, queue: .mainQueue())).start(next: { [weak self] in
            guard let self, self.hovering, NSEvent.pressedMouseButtons & 1 == 0 else { return }
            fire()
        }))
    }

    func cancel() {
        hovering = false
        timer.set(nil)
    }

    deinit {
        timer.dispose()
    }
}

final class ChatInputButtonLoomSlot {
    let screen: ChatInputPartScreen
    let container = ChatInputButtonsLoomContainer()
    var onTap: (() -> Void)?
    var onDrag: ((CGFloat, CGFloat, Bool) -> Void)?
    var onLong: (() -> Void)?
    var onMenu: (() -> Void)?
    private let images: ChatLoomImageMap
    private let role: String
    private let tappable: Bool
    private let press: CGFloat
    private var image: CGImage?
    private var label: String
    private var held = false
    private var off = false
    private var anim = false
    private var last: Value

    convenience init?(context: any AccountContextProtocol, role: String, frame: NSRect, image: CGImage?, tappable: Bool, press: CGFloat, label: String) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: environment, role: role, frame: frame, image: image, tappable: tappable, press: press, label: label)
    }

    init?(environment: LoomUIEnvironment, role: String, frame: NSRect, image: CGImage?, tappable: Bool, press: CGFloat, label: String) {
        let images = ChatLoomImageMap(prefix: "chatInputButton", unique: true)
        let record = Self.record(images: images, role: role, image: image, tappable: tappable, press: press, label: label, held: false, off: false, anim: false)
        weak var owner: ChatInputButtonLoomSlot?
        let libraries = ChatInputButtonsLoomLibrary.button(role: role) { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.iconbutton", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": record], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.role = role
        self.tappable = tappable
        self.press = press
        self.image = image
        self.label = label
        self.last = record
        owner = self
    }

    private static func record(images: ChatLoomImageMap, role: String, image: CGImage?, tappable: Bool, press: CGFloat, label: String, held: Bool, off: Bool, anim: Bool) -> Value {
        let size = image?.backingSize ?? .zero
        let name = images.name("icon", image)
        images.keep([name])
        return .record(LoomRecord([
            "icon": .string(name),
            "iw": .double(Double(size.width)),
            "ih": .double(Double(size.height)),
            "tap": .bool(tappable),
            "press": .double(Double(press)),
            "label": .string(label),
            "held": .bool(held),
            "off": .bool(off),
            "anim": .bool(anim),
            "role": .string(role),
        ]))
    }

    var isVisible: Bool {
        !off
    }

    func update(image: CGImage?) {
        self.image = image
        push()
    }

    func set(label: String) {
        self.label = label
        push()
    }

    func set(held: Bool) {
        self.held = held
        push()
    }

    func set(visible: Bool, animated: Bool) {
        guard off == visible else { return }
        if !visible, anim != animated {
            anim = animated
            push()
            screen.updateNow()
        }
        off = !visible
        anim = animated
        push()
    }

    private func push() {
        let value = Self.record(images: images, role: role, image: image, tappable: tappable, press: press, label: label, held: held, off: off, anim: anim)
        guard value != last else { return }
        last = value
        _ = screen.handle("update", [value])
    }
}

struct ChatInputBotMenuLoomLayout: Equatable {
    var size: NSSize
    var fill: NSRect
    var title: String?
    var titleOrigin: NSPoint
    var lottie: NSRect?
}

final class ChatInputBotMenuLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputButtonsLoomContainer()
    var onTap: (() -> Void)?
    var onDrag: ((CGFloat, CGFloat, Bool) -> Void)?
    private var last: Value = .null
    private var off = false
    private var anim = false
    private var pending: (layout: ChatInputBotMenuLoomLayout, fillColor: NSColor, titleColor: NSColor, label: String)?

    init?(context: any AccountContextProtocol, size: NSSize, lottie: NSView? = nil, media: LoomNativeControlFactory? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let frame = NSRect(origin: .zero, size: size)
        let hosted: LoomNativeControlFactory? = lottie.map { view in { element, _ in element.style.image == "botmenu:lottie" ? ChatInputLoomHostedNativeView(view) : nil } }
        weak var owner: ChatInputBotMenuLoomHost?
        let libraries = ChatInputButtonsLoomLibrary.botMenu { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.botmenu", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: libraries, images: nil, media: media ?? hosted) else { return nil }
        self.screen = screen
        container.frame = frame
        owner = self
    }

    func mount() {
        screen.view.frame = container.bounds
        if screen.view.superview !== container {
            container.addSubview(screen.view)
        }
    }

    func update(size: NSSize, fill: NSRect, fillColor: NSColor, title: String?, titleOrigin: NSPoint, titleColor: NSColor, lottie: NSRect? = nil, transition: ContainedViewLayoutTransition) {
        let bounds = NSRect(origin: .zero, size: size)
        transition.updateFrame(view: container, frame: bounds)
        transition.updateFrame(view: screen.view, frame: bounds)
        update(ChatInputBotMenuLoomLayout(size: size, fill: fill, title: title, titleOrigin: titleOrigin, lottie: lottie), fillColor: fillColor, titleColor: titleColor, label: L.voiceOver.commonBotMenu, transition: transition)
    }

    func update(_ layout: ChatInputBotMenuLoomLayout, fillColor: NSColor, titleColor: NSColor, label: String, transition: ContainedViewLayoutTransition) {
        pending = (layout, fillColor, titleColor, label)
        let value: Value = .record(LoomRecord([
            "w": .double(Double(layout.size.width)),
            "h": .double(Double(layout.size.height)),
            "fx": .double(Double(layout.fill.minX)),
            "fy": .double(Double(layout.fill.minY)),
            "fw": .double(Double(layout.fill.width)),
            "fh": .double(Double(layout.fill.height)),
            "fill": .string(ChatInputAccessoryLoomContent.color(fillColor)),
            "title": .string(layout.title ?? ""),
            "fg": .string(ChatInputAccessoryLoomContent.color(titleColor)),
            "tx": .double(Double(layout.titleOrigin.x)),
            "ty": .double(Double(layout.titleOrigin.y)),
            "motion": ChatInputButtonsLoomMotion.record(transition),
            "lottie": .bool(layout.lottie != nil),
            "ax": .double(Double(layout.lottie?.minX ?? 0)),
            "ay": .double(Double(layout.lottie?.minY ?? 0)),
            "aw": .double(Double(layout.lottie?.width ?? 0)),
            "ah": .double(Double(layout.lottie?.height ?? 0)),
            "label": .string(label),
            "off": .bool(off),
            "anim": .bool(anim),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }

    var isVisible: Bool {
        !off
    }

    func set(visible: Bool, animated: Bool) {
        guard off == visible else { return }
        if !visible, anim != animated, let pending {
            anim = animated
            update(pending.layout, fillColor: pending.fillColor, titleColor: pending.titleColor, label: pending.label, transition: .immediate)
            screen.updateNow()
        }
        off = !visible
        anim = animated
        let fallback: (layout: ChatInputBotMenuLoomLayout, fillColor: NSColor, titleColor: NSColor, label: String) = (layout: ChatInputBotMenuLoomLayout(size: NSMakeSize(40, 40), fill: NSMakeRect(3, 3, 34, 34), title: nil, titleOrigin: NSMakePoint(38, 0), lottie: nil), fillColor: NSColor.clear, titleColor: NSColor.clear, label: L.voiceOver.commonBotMenu)
        let current = pending ?? fallback
        update(current.layout, fillColor: current.fillColor, titleColor: current.titleColor, label: current.label, transition: .immediate)
    }
}
