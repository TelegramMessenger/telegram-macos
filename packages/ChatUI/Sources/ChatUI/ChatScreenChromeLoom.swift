import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

final class ChatScreenChromeHost {
    enum Button: String, CaseIterable {
        case scroller
        case mentions
        case reactions
        case pollVotes
    }

    struct NavButton: Equatable {
        var id: Button
        var frame: NSRect
        var icon: CGImage
        var active: CGImage
        var count: Int32
        var label: String
        var value: String
        var appearsWithFade: Bool

        static func == (lhs: NavButton, rhs: NavButton) -> Bool {
            lhs.id == rhs.id && lhs.frame == rhs.frame && lhs.icon === rhs.icon && lhs.active === rhs.active && lhs.count == rhs.count && lhs.label == rhs.label && lhs.value == rhs.value && lhs.appearsWithFade == rhs.appearsWithFade
        }
    }

    struct Progress: Equatable {
        var frame: NSRect
        var blur: Bool
        var fill: NSColor
        var tint: NSColor
        var color: NSColor
    }

    struct InputMember: Equatable {
        var id: String
        var frame: NSRect
        var radius: CGFloat
        var tint: Value = .null
        var usesDefaultTint = false
        var motion: Motion = .immediate
        var transition: String = "|"
        var fadesOut = false
    }

    typealias Motion = ChatInputRootGlassLoomHost.Motion

    let view = ChatScreenChromeView()
    let screen: LoomEmbeddedScreen
    var onTap: ((Button) -> Void)?
    var onLongPress: ((Button) -> Void)?
    var onOverlay: ((String) -> Void)?
    private let images: ChatHeaderClusterImages
    private let natives: ChatScreenNatives
    private var pushedEdges: [ChatScreenEdge] = []
    private var pushedEdgeValues: [String: Value] = [:]
    private var overlayRects: [NSRect] = []
    private var glassValue: Value
    private var tint: Value
    private var appearance: String
    private var size: NSSize
    private var navValue: Value = .list([])
    private var inputValue: Value = .list([])
    private var inputMembers: [InputMember] = []
    private var progressValue: Value
    private var pushedNav: [NavButton] = []
    private var pushedProgress: Progress?

    convenience init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, frame: NSRect, chatTheme: TelegramPresentationTheme) {
        self.init(account: context as AnyObject, environment: environment, frame: frame, chatTheme: chatTheme)
    }

    init?(account: AnyObject?, environment: LoomUIEnvironment, frame: NSRect, chatTheme: TelegramPresentationTheme) {
        let size = frame.size
        let tint = ChatScreenChromeHost.tint(chatTheme)
        let appearance = ChatInputRootGlassLoomHost.appearance(chatTheme)
        let glassValue = ChatScreenChromeHost.glassRecord(size: size, tint: tint, appearance: appearance)
        let progressValue = ChatScreenChromeHost.progressRecord(nil, motion: .immediate, exits: true)
        let images = ChatHeaderClusterImages()
        let natives = ChatScreenNatives()
        weak var owner: ChatScreenChromeHost?
        let libraries = ChatScreenChromeLoomLibrary.make { owner }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.chrome", bundle: .module), environment: environment, account: account, frame: NSRect(origin: .zero, size: size), state: ["g": glassValue, "input": .list([]), "nav": .list([]), "p": progressValue], libraries: libraries, images: images, media: { element, _ in
            natives.controls[element.style.image]
        }) else { return nil }
        self.screen = screen
        self.images = images
        self.natives = natives
        self.glassValue = glassValue
        self.tint = tint
        self.appearance = appearance
        self.size = size
        self.progressValue = progressValue
        owner = self
        screen.presentationOverride = chatTheme
        screen.view.nativeAppearanceSpringPivot = { [weak loomView = screen.view] element, nativeView in
            loomView.flatMap { Self.videoAppearanceSpringPivot(in: $0, for: element, nativeView: nativeView) }
        }
        view.frame = NSRect(origin: .zero, size: size)
        screen.view.frame = view.bounds
        view.addSubview(screen.view)
        view.loomView = screen.view
    }

    static func videoAppearanceSpringPivot(in loomView: LoomView, for element: Element, nativeView: NSView) -> CGPoint? {
        switch element.style.image {
        case "screen:videoThumb", "lottie:improving_video:tint":
            break
        default:
            return nil
        }
        var ancestor = element.parent
        while let panel = ancestor {
            if panel.style.id == "video" {
                let frame = loomView.rect(of: panel)
                let scale = loomView.window?.backingScaleFactor ?? 2
                let center = NSPoint(x: frame.minX + floorToScreenPixels(scale, frame.width / 2),
                                     y: frame.minY + floorToScreenPixels(scale, frame.height / 2))
                return nativeView.convert(center, from: loomView)
            }
            ancestor = panel.parent
        }
        return nil
    }

    static func tint(_ chatTheme: TelegramPresentationTheme) -> Value {
        ChatInputRootGlassLoomHost.tintValue(chatTheme.colors.background.withAlphaComponent(0.3))
    }

    static func glassRecord(size: NSSize, tint: Value, appearance: String) -> Value {
        .record(LoomRecord([
            "w": .double(Double(max(0, size.width))),
            "h": .double(Double(max(0, size.height))),
            "tint": tint,
            "appearance": .string(appearance),
        ]))
    }

    static func progressRecord(_ progress: Progress?, motion: Motion, exits: Bool) -> Value {
        let frame = progress?.frame ?? .zero
        return .record(LoomRecord([
            "on": .bool(progress != nil),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "blur": .bool(progress?.blur ?? false),
            "fill": .string((progress?.fill ?? .clear).loomSRGBHex),
            "tint": .string((progress?.tint ?? .clear).loomSRGBHex),
            "color": .string((progress?.color ?? .white).loomSRGBHex),
            "d": .double(motion.isAnimated ? motion.duration : 0),
            "tr": .string(exits ? "|fade" : ""),
        ]))
    }

    func navRecord(_ button: NavButton, motion: Motion, exits: Bool = true) -> Value {
        let names = images.names([
            ChatHeaderClusterButton(id: button.id.rawValue + ".icon", image: button.icon, label: "", value: ""),
            ChatHeaderClusterButton(id: button.id.rawValue + ".active", image: button.active, label: "", value: ""),
        ])
        let badge = button.count > 0 ? Int(button.count).prettyNumber : ""
        let metrics = badge.isEmpty ? (badge: NSSize.zero, x: CGFloat(0)) : ChatNavigateLoom.badgeSize(badge)
        return .record(LoomRecord([
            "id": .string(button.id.rawValue),
            "x": .double(Double(button.frame.minX)),
            "y": .double(Double(button.frame.minY)),
            "icon": .string(names[0]),
            "active": .string(names[1]),
            "iw": .double(Double(button.icon.backingSize.width)),
            "ih": .double(Double(button.icon.backingSize.height)),
            "badge": .string(badge),
            "bw": .double(Double(metrics.badge.width)),
            "bh": .double(Double(metrics.badge.height)),
            "bx": .double(Double(metrics.x)),
            "label": .string(button.label),
            "value": .string(button.value),
            "d": .double(motion.isAnimated ? motion.duration : 0),
            "c": .string(motion.curve),
            "fade": .bool(button.appearsWithFade),
            "exits": .bool(exits),
        ]))
    }

    static func inputRecord(_ member: InputMember, motion: Motion) -> Value {
        let applied = member.motion.isAnimated ? member.motion : motion
        return .record(LoomRecord([
            "id": .string(member.id),
            "x": .double(Double(member.frame.minX)),
            "y": .double(Double(member.frame.minY)),
            "w": .double(Double(max(0, member.frame.width))),
            "h": .double(Double(max(0, member.frame.height))),
            "r": .double(Double(member.radius)),
            "tint": member.tint,
            "defaultTint": .bool(member.usesDefaultTint),
            "tr": .string(member.transition),
            "fadesOut": .bool(member.fadesOut),
            "d": .double(applied.isAnimated ? applied.duration : 0),
            "c": .string(applied.curve),
        ]))
    }

    func layout(size next: NSSize) {
        guard next != size else { return }
        size = next
        view.setFrameSize(next)
        screen.view.frame = view.bounds
        glassValue = ChatScreenChromeHost.glassRecord(size: next, tint: tint, appearance: appearance)
        push(animated: false)
    }

    func update(chatTheme: TelegramPresentationTheme) {
        screen.presentationOverride = chatTheme
        let nextTint = ChatScreenChromeHost.tint(chatTheme)
        let nextAppearance = ChatInputRootGlassLoomHost.appearance(chatTheme)
        guard nextTint != tint || nextAppearance != appearance else { return }
        tint = nextTint
        appearance = nextAppearance
        glassValue = ChatScreenChromeHost.glassRecord(size: size, tint: tint, appearance: appearance)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("glass", [glassValue])
        screen.view.updateNow()
        CATransaction.commit()
    }

    func update(nav buttons: [NavButton], progress: Progress?, motion: Motion) {
        let order = Button.allCases
        let sorted = buttons.sorted { (order.firstIndex(of: $0.id) ?? 0) < (order.firstIndex(of: $1.id) ?? 0) }
        guard sorted != pushedNav || progress != pushedProgress else { return }
        let leaving = pushedNav.contains { old in !sorted.contains { $0.id == old.id } }
        let progressLeaves = pushedProgress != nil && progress == nil
        if leaving || progressLeaves {
            navValue = .list(pushedNav.map { navRecord($0, motion: .immediate, exits: motion.isAnimated || $0.id != .scroller) })
            progressValue = ChatScreenChromeHost.progressRecord(pushedProgress, motion: .immediate, exits: motion.isAnimated)
            push(animated: false)
        }
        pushedNav = sorted
        pushedProgress = progress
        navValue = .list(sorted.map { navRecord($0, motion: motion) })
        progressValue = ChatScreenChromeHost.progressRecord(progress, motion: progressLeaves ? motion : .immediate, exits: true)
        push(animated: motion.isAnimated)
        updateTracking()
    }

    func update(edges: [ChatScreenEdge], motion: Motion) {
        guard edges != pushedEdges else { return }
        let previous = pushedEdges
        pushedEdges = edges
        var values: [String: Value] = [:]
        let list: [Value] = edges.map { edge in
            let value: Value
            let old = previous.first(where: { $0.id == edge.id })
            if let cached = pushedEdgeValues[edge.id], old == edge {
                value = cached
            } else if old == nil || edge.id == "top" || old?.blur != edge.blur && (old?.blur == nil || edge.blur == nil) {
                value = edge.value(motion: .immediate)
            } else {
                value = edge.value(motion: motion)
            }
            values[edge.id] = value
            return value
        }
        pushedEdgeValues = values
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated)
        _ = screen.handle("paintEdges", [.list(list)])
        screen.view.updateNow()
        CATransaction.commit()
    }

    func update(overlays: ChatScreenOverlays, motion: Motion) {
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated)
        _ = screen.handle("overlays", overlays.values(motion: motion))
        screen.view.updateNow()
        CATransaction.commit()
        overlayRects = overlays.interactiveRects
        view.pressPanels = overlays.pressRects
        updateTracking()
    }

    func register(_ name: String, control: LoomNativeControl?) {
        natives.controls[name] = control
    }

    private func updateTracking() {
        view.trackedRects = pushedNav.map(\.frame) + overlayRects
    }

    func update(inputGlass members: [InputMember], motion: Motion) {
        guard members != inputMembers else { return }
        inputMembers = members
        let next = Value.list(members.map { ChatScreenChromeHost.inputRecord($0, motion: motion) })
        guard next != inputValue else { return }
        inputValue = next
        CATransaction.begin()
        CATransaction.setDisableActions(!motion.isAnimated && !members.contains { $0.motion.isAnimated })
        _ = screen.handle("inputGlass", [inputValue])
        screen.view.updateNow()
        CATransaction.commit()
    }

    func press(inputGlass id: String, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        _ = screen.view.pressGlass(id: id, transform: transform, motion: motion)
    }

    var glassView: LoomView {
        screen.view
    }

    private func push(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [glassValue, inputValue, navValue, progressValue])
        screen.view.updateNow()
        CATransaction.commit()
    }
}

final class ChatScreenNatives {
    var controls: [String: LoomNativeControl] = [:]
}
