import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

final class ChatInputLoomHostedNativeView: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatInputRecordingRoundLoomHost {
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

    static let glassId = "round.glass"

    let screen: ChatInputPartScreen
    let container = Container()
    private let images = ChatLoomSingleImage(prefix: "chatRecRound", unique: true)
    private var last: Value = .null
    private let glassSize: NSSize?
    private var glassHidden = false

    init?(context: any AccountContextProtocol, image: CGImage?, size: NSSize, glassSize: NSSize? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        images.image = image
        self.glassSize = glassSize
        let record = Self.record(prefix: images.prefix, image: image, size: size, glassSize: glassSize, glass: true)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.round", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": record], images: images) else { return nil }
        self.screen = screen
        last = record
        container.frame = frame
        screen.view.frame = container.bounds
        container.addSubview(screen.view)
    }

    static func record(prefix: String, image: CGImage?, size: NSSize, glassSize: NSSize?, glass: Bool) -> Value {
        let icon = image?.backingSize ?? .zero
        let gs = glassSize ?? size
        return .record(LoomRecord([
            "icon": .string(image.map { prefix + "\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""),
            "x": .double(Double((size.width - icon.width) / 2)),
            "y": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "gx": .double(Double((size.width - gs.width) / 2)),
            "gy": .double(Double((size.height - gs.height) / 2)),
            "gw": .double(Double(gs.width)),
            "gh": .double(Double(gs.height)),
            "glass": .bool(glass),
        ]))
    }

    func update(image: CGImage?, size: NSSize) {
        let bounds = NSRect(origin: .zero, size: size)
        if container.frame != bounds {
            container.frame = bounds
            screen.view.frame = container.bounds
        }
        images.image = image
        push(Self.record(prefix: images.prefix, image: image, size: size, glassSize: glassSize, glass: !glassHidden))
    }

    func setGlassHidden(_ hidden: Bool) {
        guard hidden != glassHidden else { return }
        glassHidden = hidden
        guard case var .record(fields) = last else { return }
        fields["glass"] = .bool(!hidden)
        push(.record(fields))
    }

    func press(transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard !glassHidden, let presenter = screen.presenter else { return }
        presenter.view.pressGlass(id: presenter.prefix + Self.glassId, transform: transform, motion: motion)
    }

    private func push(_ value: Value) {
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}

final class ChatInputRecordingLockLoomHost {
    struct Layout: Equatable {
        var size: NSSize
        var glassX: CGFloat
        var glassWidth: CGFloat
        var animation: NSRect
        var idle: Bool
    }

    let screen: ChatInputPartScreen
    let container = ChatInputRecordingRoundLoomHost.Container()
    private var last: Value = .null

    init?(context: any AccountContextProtocol, size: NSSize, idle: NSView, locking: NSView) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let frame = NSRect(origin: .zero, size: size)
        let views: [String: NSView] = ["recording:lock:idle": idle, "recording:lock:locking": locking]
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.recording.lock", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], images: nil, media: { element, _ in
            views[element.style.image].map { ChatInputLoomHostedNativeView($0) }
        }) else { return nil }
        self.screen = screen
        container.frame = frame
        screen.view.frame = container.bounds
        container.addSubview(screen.view)
    }

    func update(_ layout: Layout, transition: ContainedViewLayoutTransition) {
        let bounds = NSRect(origin: .zero, size: layout.size)
        transition.updateFrame(view: container, frame: bounds)
        transition.updateFrame(view: screen.view, frame: bounds)
        let motion = ChatInputRecordingControlsLoom.motion(transition)
        let value: Value = .record(LoomRecord([
            "w": .double(Double(layout.size.width)),
            "h": .double(Double(layout.size.height)),
            "gx": .double(Double(layout.glassX)),
            "gw": .double(Double(layout.glassWidth)),
            "ax": .double(Double(layout.animation.minX)),
            "ay": .double(Double(layout.animation.minY)),
            "aw": .double(Double(layout.animation.width)),
            "ah": .double(Double(layout.animation.height)),
            "idle": .bool(layout.idle),
            "motion": motion,
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}
