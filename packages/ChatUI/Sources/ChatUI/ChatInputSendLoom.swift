import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

final class ChatInputSendLoomImages: LoomImageSource {
    var send: CGImage?
    var done: CGImage?
    var stop: CGImage?
    var cancel: CGImage?
    var star: CGImage?
    var dictation: CGImage?

    func handles(_ name: String) -> Bool {
        name.hasPrefix("chatSend:") || name.hasPrefix("chatCluster:")
    }

    static func name(_ kind: String, _ image: CGImage?) -> String {
        image.map { "chatCluster:\(kind):\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("chatCluster:stop:") {
            update(stop, false)
        } else if name.hasPrefix("chatCluster:cancel:") {
            update(cancel, false)
        } else if name.hasPrefix("chatCluster:star:") {
            update(star, false)
        } else if name.hasPrefix("chatCluster:dict:") {
            update(dictation, false)
        } else {
            update(name.hasPrefix("chatSend:done") ? done : send, false)
        }
        return nil
    }
}

final class ChatInputSendLoomDriver {
    private let screen: ChatInputPartScreen
    private let images: ChatInputSendLoomImages
    private var last: Value
    private var lastKey: String
    private var lastMorph: Bool
    private var lastCapsule: Value
    private var lastPressed: Bool
    private var lastShown: Bool
    private struct IconInputs: Equatable {
        let editing: Bool
        let hidden: Bool
        let morph: Bool
        let sparkles: Bool
        let twinkle: Bool
        let size: NSSize
        let theme: ObjectIdentifier
        let backingScale: CGFloat
    }
    private var lastIconInputs: IconInputs?

    init(screen: ChatInputPartScreen, images: ChatInputSendLoomImages, record: Value, editing: Bool, capsule: Value, pressed: Bool, shown: Bool) {
        self.screen = screen
        self.images = images
        self.last = record
        self.lastKey = editing ? "done" : "send"
        self.lastMorph = false
        self.lastCapsule = capsule
        self.lastPressed = pressed
        self.lastShown = shown
    }

    static func record(editing: Bool, hidden: Bool, morph: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize) -> Value {
        let image = editing ? theme.icons.chat_header_done : theme.icons.send_message_large
        let icon = image.backingSize
        let key = editing ? "done" : "send"
        return .record(LoomRecord([
            "icon": .string("chatSend:\(key):\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"),
            "key": .string(key),
            "iconX": .double(Double((size.width - icon.width) / 2)),
            "iconY": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "hidden": .bool(hidden),
            "morph": .bool(morph),
            "sparkles": .bool(sparkles),
            "twinkle": .bool(twinkle),
            "spark": .string(ChatInputAccessoryLoomContent.color(theme.colors.underSelectedColor)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
    }

    static func capsuleRecord(visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat) -> Value {
        .record(LoomRecord([
            "visible": .bool(visible),
            "fill": .string(ChatInputAccessoryLoomContent.color(fill)),
            "pressedFill": .string(ChatInputAccessoryLoomContent.color(pressedFill)),
            "radius": .double(Double(radius)),
        ]))
    }

    func update(editing: Bool, hidden: Bool, morph: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize) {
        let key = editing ? "done" : "send"
        let morph = key == lastKey ? lastMorph : morph
        let inputs = IconInputs(editing: editing, hidden: hidden, morph: morph, sparkles: sparkles, twinkle: twinkle, size: size, theme: ObjectIdentifier(theme), backingScale: System.backingScale)
        guard inputs != lastIconInputs else { return }
        lastIconInputs = inputs
        images.send = theme.icons.send_message_large
        images.done = theme.icons.chat_header_done
        let enteringMorph = morph && !lastMorph && key != lastKey
        lastKey = key
        lastMorph = morph
        if enteringMorph, case let .record(previous) = last {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            _ = screen.handle("update", [.record(previous.merging(["morph": .bool(true)]))], timing: .immediate)
            CATransaction.commit()
        }
        let value = Self.record(editing: editing, hidden: hidden, morph: morph, sparkles: sparkles, twinkle: twinkle, theme: theme, size: size)
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!morph)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }

    func capsule(visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat) {
        let value = Self.capsuleRecord(visible: visible, fill: fill, pressedFill: pressedFill, radius: radius)
        guard value != lastCapsule else { return }
        lastCapsule = value
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        _ = screen.handle("capsule", [value])
        CATransaction.commit()
    }

    func press(_ pressed: Bool) {
        guard pressed != lastPressed else { return }
        lastPressed = pressed
        _ = screen.handle("press", [.bool(pressed)])
    }

    func field(shown: Bool, animated: Bool) {
        guard shown != lastShown || animated else { return }
        lastShown = shown
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("field", [.bool(shown)])
        CATransaction.commit()
    }

    func show(_ shown: Bool, flight: Value?) {
        guard let flight else {
            field(shown: shown, animated: true)
            return
        }
        lastShown = shown
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        let handled = screen.handle("show", [.bool(shown), flight])
        CATransaction.commit()
        if !handled {
            field(shown: shown, animated: true)
            fly(flight)
        }
    }

    func fly(from offset: NSPoint, stiffness: CGFloat, damping: CGFloat, revealDelay: Double?) {
        fly(ChatInputSendLoomHost.flightRecord(from: offset, stiffness: stiffness, damping: damping, revealDelay: revealDelay))
    }

    private func fly(_ flight: Value) {
        _ = screen.handle("fly", [flight])
    }
}

final class ChatInputSendLoomHost {
    final class Container: View {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func isAccessibilityElement() -> Bool {
            false
        }
    }

    let screen: ChatInputPartScreen
    let container = Container()
    private let images: ChatInputSendLoomImages
    private let driver: ChatInputSendLoomDriver

    var hostView: NSView {
        screen.view
    }

    init?(context: any AccountContextProtocol, editing: Bool, hidden: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize, capsule: (visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat), shown: Bool, pressed: Bool) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatInputSendLoomImages()
        images.send = theme.icons.send_message_large
        images.done = theme.icons.chat_header_done
        let s = ChatInputSendLoomDriver.record(editing: editing, hidden: hidden, morph: false, sparkles: sparkles, twinkle: twinkle, theme: theme, size: size)
        let c = ChatInputSendLoomDriver.capsuleRecord(visible: capsule.visible, fill: capsule.fill, pressedFill: capsule.pressedFill, radius: capsule.radius)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.send", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": s, "capsule": c, "shown": .bool(shown), "pressed": .bool(pressed)], libraries: nil, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.driver = ChatInputSendLoomDriver(screen: screen, images: images, record: s, editing: editing, capsule: c, pressed: pressed, shown: shown)
        container.addSubview(screen.view)
        container.frame = frame
    }

    func layout(size: NSSize) {
        container.frame = NSRect(origin: .zero, size: size)
        screen.view.frame = container.bounds
    }

    func update(editing: Bool, hidden: Bool, morph: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize) {
        driver.update(editing: editing, hidden: hidden, morph: morph, sparkles: sparkles, twinkle: twinkle, theme: theme, size: size)
    }

    func capsule(visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat) {
        driver.capsule(visible: visible, fill: fill, pressedFill: pressedFill, radius: radius)
    }

    func press(_ pressed: Bool) {
        driver.press(pressed)
    }

    func field(shown: Bool, animated: Bool) {
        driver.field(shown: shown, animated: animated)
    }

    func show(_ shown: Bool, flight: Value?) {
        driver.show(shown, flight: flight)
    }

    func fly(from offset: NSPoint, stiffness: CGFloat, damping: CGFloat, revealDelay: Double?) {
        driver.fly(from: offset, stiffness: stiffness, damping: damping, revealDelay: revealDelay)
    }

    static func flightRecord(from offset: NSPoint, stiffness: CGFloat, damping: CGFloat, revealDelay: Double?) -> Value {
        let spring = ChatInputSendModel.springTimeline(stiffness: stiffness, damping: damping)
        let duration = spring.duration
        let steps = spring.steps
        let displacements = spring.displacement
        let x: [Value] = displacements.map { .double(Double(offset.x) * $0) }
        let y: [Value] = displacements.map { .double(Double(offset.y) * $0) }
        let o: [Value] = steps.map { step in
            guard let revealDelay else { return .double(1) }
            let p = max(0, min(1, (duration * step - revealDelay) / 0.2))
            return .double(1 - (1 - p) * (1 - p))
        }
        let times: [Value] = steps.map { .double($0) }
        return .record(LoomRecord(["since": .double(CACurrentMediaTime()), "x": .list(x), "y": .list(y), "o": .list(o), "t": .list(times), "d": .double(duration)]))
    }
}

final class ChatInputSlowModeLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private var last: Value
    private static var measured: (text: String, font: NSFont, size: NSSize)?

    init?(context: any AccountContextProtocol, text: String, color: NSColor, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let textSize = Self.measure(text, font: .normalMonospaced(.text))
        let record = Self.record(text: text, color: color, textSize: textSize, size: size)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.slowmode", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": record], images: nil) else { return nil }
        self.screen = screen
        last = record
        container.addSubview(screen.view)
        container.frame = frame
    }

    static func measure(_ text: String, font: NSFont) -> NSSize {
        if let measured, measured.text == text, measured.font == font {
            return measured.size
        }
        let layout = TextViewLayout(.initialize(string: text, color: .black, font: font), maximumNumberOfLines: 1, truncationType: .end, alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        measured = (text, font, layout.layoutSize)
        return layout.layoutSize
    }

    private static func record(text: String, color: NSColor, textSize: NSSize, size: NSSize) -> Value {
        .record(LoomRecord([
            "text": .string(text),
            "color": .string(ChatInputAccessoryLoomContent.color(color)),
            "x": .double(Double(round((size.width - textSize.width) / 2))),
            "y": .double(Double(floor((size.height - textSize.height) / 2))),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
    }

    func update(text: String, color: NSColor, size: NSSize) {
        container.frame = NSRect(origin: .zero, size: size)
        screen.view.frame = container.bounds
        let textSize = Self.measure(text, font: .normalMonospaced(.text))
        let value = Self.record(text: text, color: color, textSize: textSize, size: size)
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}

final class ChatInputIconLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    private let images: ChatLoomSingleImage
    private var last: Value

    init?(context: any AccountContextProtocol, image: CGImage?, size: NSSize) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatLoomSingleImage(prefix: "chatIcon", unique: true)
        images.image = image
        let record = Self.record(prefix: images.prefix, image: image, size: size)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.icon", bundle: .module), environment: environment, account: nil, frame: frame, state: ["s": record], images: images) else { return nil }
        self.screen = screen
        self.images = images
        last = record
        container.addSubview(screen.view)
        container.frame = frame
    }

    private static func record(prefix: String, image: CGImage?, size: NSSize) -> Value {
        let icon = image?.backingSize ?? .zero
        return .record(LoomRecord([
            "icon": .string(image.map { prefix + "\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""),
            "x": .double(Double((size.width - icon.width) / 2)),
            "y": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
        ]))
    }

    func update(image: CGImage?, size: NSSize) {
        container.frame = NSRect(origin: .zero, size: size)
        screen.view.frame = container.bounds
        images.image = image
        let value = Self.record(prefix: images.prefix, image: image, size: size)
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("update", [value])
        CATransaction.commit()
    }
}

final class ChatInputSendClusterSendPart {
    private let driver: ChatInputSendLoomDriver
    let hostView: NSView

    init(driver: ChatInputSendLoomDriver, hostView: NSView) {
        self.driver = driver
        self.hostView = hostView
    }

    func layout(size: NSSize) {
    }

    func update(editing: Bool, hidden: Bool, morph: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize) {
        driver.update(editing: editing, hidden: hidden, morph: morph, sparkles: sparkles, twinkle: twinkle, theme: theme, size: size)
    }

    func capsule(visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat) {
        driver.capsule(visible: visible, fill: fill, pressedFill: pressedFill, radius: radius)
    }

    func press(_ pressed: Bool) {
        driver.press(pressed)
    }

    func field(shown: Bool, animated: Bool) {
        driver.field(shown: shown, animated: animated)
    }

    func show(_ shown: Bool, flight: Value?) {
        driver.show(shown, flight: flight)
    }

    func fly(from offset: NSPoint, stiffness: CGFloat, damping: CGFloat, revealDelay: Double?) {
        driver.fly(from: offset, stiffness: stiffness, damping: damping, revealDelay: revealDelay)
    }
}

final class ChatInputSendClusterLoomHost {
    enum Part: Int, CaseIterable {
        case voice
        case send
        case stop
        case cancel
        case slow
        case progress
        case paid
    }

    enum Transition {
        case fieldIn
        case fieldOut
        case bounceIn
        case fadeOut
    }

    static let fieldFadeDuration: Double = 0.08
    static let appearFadeDuration: Double = 0.1
    static let disappearFadeDuration: Double = 0.2
    static let bounceDuration: Double = 0.6
    static let bounceFrom: Double = 0.1
    private static let springMass: Double = 5
    private static let springStiffness: Double = 900
    private static let springDamping: Double = 88

    static let slotted: [Part] = [.voice, .send, .stop, .cancel, .slow]

    static let springSettling: Double = {
        let animation = CASpringAnimation(keyPath: "transform")
        animation.mass = CGFloat(springMass)
        animation.stiffness = CGFloat(springStiffness)
        animation.damping = CGFloat(springDamping)
        animation.initialVelocity = 0
        return animation.settlingDuration
    }()

    static let bounceTimeline: (scale: [Value], times: [Value]) = {
        let omega = sqrt(springStiffness / springMass)
        let zeta = springDamping / (2 * sqrt(springStiffness * springMass))
        func displacement(_ t: Double) -> Double {
            if zeta < 1 {
                let wd = omega * sqrt(1 - zeta * zeta)
                return exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
            } else if zeta == 1 {
                return (1 + omega * t) * exp(-omega * t)
            } else {
                let r1 = -omega * (zeta - sqrt(zeta * zeta - 1))
                let r2 = -omega * (zeta + sqrt(zeta * zeta - 1))
                return (r2 * exp(r1 * t) - r1 * exp(r2 * t)) / (r2 - r1)
            }
        }
        let samples = 60
        let steps = (0 ... samples).map { Double($0) / Double(samples) }
        let scale: [Value] = steps.map { step in
            .double(1 + (bounceFrom - 1) * displacement(step * springSettling))
        }
        return (scale, steps.map { .double($0) })
    }()

    static let restingExtras: [String: Value] = [
        "doc": .bool(false),
        "se": .bool(true),
        "lSend": .string(""),
        "lVoice": .string(""),
        "hVoice": .string(""),
        "lRecord": .string(""),
        "lStop": .string(""),
        "lCancel": .string(""),
        "lProgress": .string(""),
        "vProgress": .string(""),
        "lPaid": .string(""),
        "pgc": .string("grayIcon"),
        "wave": .record(LoomRecord([
            "on": .bool(false), "fade": .bool(false), "ad": .double(0), "bars": .list([]),
            "since": .double(0), "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01),
        ])),
        "bub": .record(LoomRecord([
            "on": .bool(false), "d": .string(""), "fill": .string("accent"),
            "gx": .double(0), "gy": .double(0), "gw": .double(0), "gh": .double(0),
        ])),
        "df": ChatInputSendModel.restingFlight,
        "di": .record(LoomRecord([
            "on": .bool(false), "icon": .string(""), "since": .double(0),
            "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.01),
        ])),
    ]

    let screen: ChatInputPartScreen
    let container = ChatInputSendLoomHost.Container()
    let images: ChatInputSendLoomImages
    private var parts: [LoomRecord]
    private var applied: [Value]
    private var appliedCluster: Value
    private var partsDirty = false
    private var clusterDirty = false
    private var extras: [String: Value]
    private var size: NSSize
    private var lastVideo: Bool?
    private(set) var send: ChatInputSendClusterSendPart?
    var placesView = true

    convenience init?(context: any AccountContextProtocol, size: NSSize, libraries: LoomLibraries? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: environment, size: size, libraries: libraries)
    }

    init?(environment: LoomUIEnvironment, size: NSSize, libraries: LoomLibraries? = nil) {
        let images = ChatInputSendLoomImages()
        let parts = Part.allCases.map(Self.defaults)
        let applied = Self.slotted.map { Value.record(parts[$0.rawValue]) }
        let cluster = Self.clusterRecord(size, extras: Self.restingExtras, parts: parts)
        let frame = NSRect(origin: .zero, size: size)
        var state: [String: Value] = ["c": cluster]
        for (index, part) in Self.slotted.enumerated() {
            state[Self.slot(part)] = applied[index]
        }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.sendcluster", bundle: .module), environment: environment, account: nil, frame: frame, state: state, libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.parts = parts
        self.applied = applied
        self.appliedCluster = cluster
        self.extras = Self.restingExtras
        self.size = size
        container.addSubview(screen.view)
        container.frame = frame
    }

    var hostView: NSView {
        screen.view
    }

    private static func slot(_ part: Part) -> String {
        switch part {
        case .voice: return "vo"
        case .send: return "sp"
        case .stop: return "st"
        case .cancel: return "ic"
        case .slow: return "sl"
        case .progress: return "pg"
        case .paid: return "pd"
        }
    }

    private static func clusterRecord(_ size: NSSize, extras: [String: Value], parts: [LoomRecord]) -> Value {
        var fields = extras
        fields["w"] = .double(Double(size.width))
        fields["h"] = .double(Double(size.height))
        fields["pressSpring"] = .double(springSettling)
        fields["pg"] = .record(parts[Part.progress.rawValue])
        fields["pd"] = .record(parts[Part.paid.rawValue])
        return .record(LoomRecord(fields))
    }

    private static func defaults(_ part: Part) -> LoomRecord {
        var fields: [String: Value] = [
            "built": .bool(false),
            "on": .bool(false),
            "vis": .bool(false),
            "x": .double(0),
            "y": .double(0),
            "w": .double(40),
            "h": .double(40),
            "pressed": .bool(false),
            "mirror": .bool(part == .send || part == .cancel || part == .slow),
        ]
        for (key, value) in restingMotion {
            fields[key] = value
        }
        switch part {
        case .voice:
            fields["video"] = .bool(false)
            fields["color"] = .string("#000000")
        case .stop, .cancel:
            fields["icon"] = .string("")
            fields["iconX"] = .double(0)
            fields["iconY"] = .double(0)
            fields["iconW"] = .double(0)
            fields["iconH"] = .double(0)
        case .slow:
            fields["text"] = .string("")
            fields["color"] = .string("text")
            fields["tx"] = .double(0)
            fields["ty"] = .double(0)
            fields["boost"] = .bool(false)
            fields["tint"] = .list([])
        case .paid:
            fields["price"] = .string("")
            fields["icon"] = .string("")
            fields["iconW"] = .double(0)
            fields["iconH"] = .double(0)
            fields["iconX"] = .double(0)
            fields["iconY"] = .double(0)
            fields["textX"] = .double(0)
            fields["textY"] = .double(0)
            fields["pw"] = .double(40)
            fields["bg"] = .string("accent")
            fields["fg"] = .string("accentText")
            fields["shown"] = .bool(false)
        case .send, .progress:
            break
        }
        return LoomRecord(fields)
    }

    private static let restingMotion: [String: Value] = [
        "fo": .list([.double(1), .double(1)]),
        "fd": .double(0.01),
        "fs": .double(0),
        "bs": .list([.double(1), .double(1)]),
        "bt": .list([.double(0), .double(1)]),
        "bd": .double(0.01),
        "bsince": .double(0),
    ]

    func isBuilt(_ part: Part) -> Bool {
        parts[part.rawValue]["built"]?.isTruthy == true
    }

    func isOn(_ part: Part) -> Bool {
        parts[part.rawValue]["on"]?.isTruthy == true
    }

    func isRevealed(_ part: Part) -> Bool {
        parts[part.rawValue]["vis"]?.isTruthy == true
    }

    private func set(_ part: Part, _ fields: [String: Value]) {
        let previous = parts[part.rawValue]
        guard fields.contains(where: { previous[$0.key] != $0.value }) else { return }
        parts[part.rawValue] = parts[part.rawValue].merging(fields)
        if part == .paid || part == .progress {
            clusterDirty = true
        } else {
            partsDirty = true
        }
    }

    func extra(_ fields: [String: Value]) {
        for (key, value) in fields where extras[key] != value {
            extras[key] = value
            clusterDirty = true
        }
    }

    func flush(animated: Bool = false, timing: ChatInputPartUpdateTiming = .layout) {
        guard partsDirty || clusterDirty else { return }
        let values = partsDirty ? Self.slotted.map { Value.record(parts[$0.rawValue]) } : applied
        let cluster = clusterDirty ? Self.clusterRecord(size, extras: extras, parts: parts) : appliedCluster
        partsDirty = false
        clusterDirty = false
        let partsChanged = values != applied
        let clusterChanged = cluster != appliedCluster
        guard partsChanged || clusterChanged else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if clusterChanged {
            appliedCluster = cluster
            _ = screen.handle("cluster", [cluster], timing: timing)
        }
        if partsChanged {
            applied = values
            _ = screen.handle("parts", values, timing: timing)
        }
        CATransaction.commit()
    }

    func layout(size: NSSize) {
        let frame = NSRect(origin: .zero, size: size)
        if container.frame != frame {
            container.frame = frame
        }
        if placesView, screen.view.frame != container.bounds {
            screen.view.frame = container.bounds
        }
        guard size != self.size else { return }
        self.size = size
        clusterDirty = true
        flush()
    }

    func build(_ part: Part, on: Bool) {
        guard !isBuilt(part) else { return }
        set(part, ["built": .bool(true), "on": .bool(on), "vis": .bool(on)])
    }

    func reveal(_ part: Part, _ vis: Bool) {
        set(part, ["vis": .bool(vis)])
    }

    func mountSendForEntrance() {
        guard screen.isAttached, !isRevealed(.send) else { return }
        reveal(.send, true)
        flush(timing: .immediate)
    }

    func place(_ part: Part, frame: NSRect) {
        let previous = parts[part.rawValue]
        guard previous["x"] != .double(Double(frame.minX)) || previous["y"] != .double(Double(frame.minY))
            || previous["w"] != .double(Double(frame.width)) || previous["h"] != .double(Double(frame.height)) else { return }
        set(part, [
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
        ])
    }

    func mirror(_ part: Part, _ mirror: Bool) {
        set(part, ["mirror": .bool(mirror)])
    }

    func visible(_ part: Part, _ on: Bool, transition: Transition?, reset: Bool) {
        var fields: [String: Value] = ["on": .bool(on)]
        let now = Value.double(CACurrentMediaTime())
        switch transition {
        case .fieldIn?:
            fields["fo"] = .list([.double(0), .double(1)])
            fields["fd"] = .double(Self.fieldFadeDuration)
            fields["fs"] = now
        case .fieldOut?:
            fields["fo"] = .list([.double(1), .double(0)])
            fields["fd"] = .double(Self.fieldFadeDuration)
            fields["fs"] = now
        case .fadeOut?:
            fields["fo"] = .list([.double(1), .double(0)])
            fields["fd"] = .double(Self.disappearFadeDuration)
            fields["fs"] = now
        case .bounceIn?:
            fields["fo"] = .list([.double(0), .double(1)])
            fields["fd"] = .double(Self.appearFadeDuration)
            fields["fs"] = now
            fields["bs"] = .list(Self.bounceTimeline.scale)
            fields["bt"] = .list(Self.bounceTimeline.times)
            fields["bd"] = .double(Self.bounceDuration)
            fields["bsince"] = now
        case nil:
            if reset {
                for (key, value) in Self.restingMotion {
                    fields[key] = value
                }
            }
        }
        set(part, fields)
    }

    func press(_ part: Part, _ pressed: Bool) {
        guard isBuilt(part), parts[part.rawValue]["pressed"] != .bool(pressed) else { return }
        flush()
        set(part, ["pressed": .bool(pressed)])
        flush(animated: true)
    }

    func pressContent(_ part: Part, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard isBuilt(part) else { return }
        guard let presenter = screen.presenter else { return }
        presenter.view.pressGlass(id: presenter.prefix + Self.name(part) + ".press", transform: transform, motion: motion)
    }

    static func name(_ part: Part) -> String {
        switch part {
        case .voice: return "voice"
        case .send: return "send"
        case .stop: return "stop"
        case .cancel: return "cancel"
        case .slow: return "slow"
        case .progress: return "progress"
        case .paid: return "paid"
        }
    }

    static func part(named name: String) -> Part? {
        Part.allCases.first { Self.name($0) == name }
    }

    func voice(video: Bool, color: NSColor, animated: Bool) {
        let animate = animated && lastVideo != nil && lastVideo != video
        lastVideo = video
        flush()
        set(.voice, ["video": .bool(video), "color": .string(ChatInputAccessoryLoomContent.color(color))])
        flush(animated: animate)
    }

    func icon(_ part: Part, image: CGImage?, size: NSSize) {
        let name: String
        switch part {
        case .stop:
            images.stop = image
            name = "stop"
        default:
            images.cancel = image
            name = "cancel"
        }
        let icon = image?.backingSize ?? .zero
        set(part, [
            "icon": .string(ChatInputSendLoomImages.name(name, image)),
            "iconX": .double(Double((size.width - icon.width) / 2)),
            "iconY": .double(Double((size.height - icon.height) / 2)),
            "iconW": .double(Double(icon.width)),
            "iconH": .double(Double(icon.height)),
        ])
    }

    func slow(text: String, color: NSColor, size: NSSize) {
        let textSize = ChatInputSlowModeLoomHost.measure(text, font: .normalMonospaced(.text))
        set(.slow, [
            "text": .string(text),
            "color": .string(ChatInputAccessoryLoomContent.color(color)),
            "tx": .double(Double(round((size.width - textSize.width) / 2))),
            "ty": .double(Double(floor((size.height - textSize.height) / 2))),
        ])
    }

    func slowBoost(_ tint: NSColor?) {
        guard let tint, let rgb = tint.usingColorSpace(.sRGB) else {
            set(.slow, ["boost": .bool(false), "tint": .list([])])
            return
        }
        set(.slow, [
            "boost": .bool(true),
            "tint": .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent)), .double(Double(rgb.alphaComponent))]),
        ])
    }

    func paid(_ fields: [String: Value]) {
        set(.paid, fields)
    }

    func paidShown(_ shown: Bool) {
        set(.paid, ["shown": .bool(shown)])
    }

    func buildSend(editing: Bool, hidden: Bool, sparkles: Bool, twinkle: Bool, theme: TelegramPresentationTheme, size: NSSize, capsule: (visible: Bool, fill: NSColor, pressedFill: NSColor, radius: CGFloat), shown: Bool, pressed: Bool, on: Bool, frame: NSRect) -> ChatInputSendClusterSendPart {
        if let send {
            return send
        }
        flush()
        images.send = theme.icons.send_message_large
        images.done = theme.icons.chat_header_done
        let s = ChatInputSendLoomDriver.record(editing: editing, hidden: hidden, morph: false, sparkles: sparkles, twinkle: twinkle, theme: theme, size: size)
        let c = ChatInputSendLoomDriver.capsuleRecord(visible: capsule.visible, fill: capsule.fill, pressedFill: capsule.pressedFill, radius: capsule.radius)
        set(.send, ["built": .bool(true), "on": .bool(on), "vis": .bool(on)])
        place(.send, frame: frame)
        let value = Value.record(parts[Part.send.rawValue])
        if let index = Self.slotted.firstIndex(of: .send) {
            applied[index] = value
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        _ = screen.handle("sendBuild", [s, c, .bool(shown), .bool(pressed), value])
        CATransaction.commit()
        let driver = ChatInputSendLoomDriver(screen: screen, images: images, record: s, editing: editing, capsule: c, pressed: pressed, shown: shown)
        let part = ChatInputSendClusterSendPart(driver: driver, hostView: screen.view)
        send = part
        return part
    }
}
