import LoomCompilerXPC
import LoomCore

public enum LoomPluginOverlayTarget: Hashable, CustomStringConvertible {
    case window, chat, chatList, leftColumn, rightColumn, profile, screen(String)

    private static let named: [(String, Self)] = [
        ("window", .window), ("chat", .chat), ("chatList", .chatList),
        ("leftColumn", .leftColumn), ("rightColumn", .rightColumn), ("profile", .profile)
    ]

    public init?(_ raw: String) {
        if let match = Self.named.first(where: { $0.0 == raw })?.1 { self = match; return }
        guard raw.hasPrefix("screen:") else { return nil }
        let id = String(raw.dropFirst(7))
        guard Self.isScreenID(id) else { return nil }
        self = .screen(id)
    }

    public var description: String {
        if case let .screen(id) = self { return "screen:" + id }
        return Self.named.first { $0.1 == self }?.0 ?? ""
    }

    public static let documented: [(target: String, covers: String)] = [
        ("window", "the whole main window: both columns and the title area"),
        ("leftColumn", "the left column: the chat list with the folders sidebar, or whatever shows there instead (archive, contacts, calls, the settings list); it stays while that content changes"),
        ("rightColumn", "the right column: whatever is open there (a chat, a profile, a settings page or the empty placeholder); it stays while the user navigates and follows the column through resizes"),
        ("chatList", "the chat list itself"),
        ("chat", "the open chat; context.peerId is that chat"),
        ("profile", "the open profile; context.peerId is that peer"),
        ("screen:<screen id>", "one Telegram screen or modal by id, for example screen:audio.profileplayer (the music player)")
    ]

    static func isScreenID(_ id: String) -> Bool {
        let bytes = id.utf8
        guard (1...100).contains(bytes.count), let first = bytes.first, (97...122).contains(first), bytes.last != 46 else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 46 || $0 == 45 || $0 == 95 }
    }
}

public enum LoomPluginOverlayProfile {
    static let particleSymbols = LoomSandboxEffects.particleSymbols

    static let particleStrings: Set<String> = ["color", "image", "shape", "mode", "renderMode"]

    static let particleNumbers: Set<String> = [
        "birthRate", "lifetime", "lifetimeRange", "velocity", "velocityRange", "direction", "emissionRange", "spin", "spinRange",
        "scale", "scaleRange", "scaleSpeed", "alphaSpeed", "alphaRange", "xAcceleration", "yAcceleration", "colorRange",
        "size", "x", "y", "width", "height"
    ]

    static let maximums: [String: Double] = [
        "birthRate": LoomPluginLimits.overlayParticleBirthRate,
        "lifetime": LoomPluginLimits.overlayParticleLifetime,
        "lifetimeRange": LoomPluginLimits.overlayParticleLifetimeRange,
        "size": LoomPluginLimits.overlayParticleSize,
        "scale": LoomPluginLimits.overlayParticleScale,
        "scaleRange": LoomPluginLimits.overlayParticleScale
    ]

    static let clearedProps: Set<PropKey> = [.background, .gradient, .backdrop, .shadow, .borderColor, .borderWidth]

    package static func clearingRoot(_ document: Document) -> Document {
        var cleared = document
        var pending = [cleared.root]
        var visited = Set<Int32>()
        while let index = pending.popLast(), cleared.nodes.indices.contains(Int(index)), visited.insert(index).inserted {
            let kind = cleared.nodes[Int(index)].kind
            cleared.nodes[Int(index)].props.removeAll { clearedProps.contains($0.key) }
            if kind == .conditional || kind == .bind { pending.append(contentsOf: cleared.nodes[Int(index)].children) }
        }
        return cleared
    }

    public static var interactionGuide: String {
        "Interactive parts: an element with .onTap, .onDrag, .onHover, .onLongPress, .onDoubleTap, .onPress or a Button takes the mouse inside its own frame; everything else passes through to Telegram. It takes clicks only while it is visibly painted (a background, image or text at opacity \(LoomPluginLimits.overlayInteractiveOpacity) or more, parents included), at most \(Int(LoomPluginLimits.overlayInteractiveSide)) × \(Int(LoomPluginLimits.overlayInteractiveSide)) pt, while all interactive parts together cover at most \(Int(LoomPluginLimits.overlayInteractiveCoverage * 100))% of the target, and while it isn't moving (keep the clickable view still and animate a child inside it). An overlay never takes keyboard focus. A click can open a message with await plugin.openChat(peerId, messageId) (needs messages.read; an overlay may call it only while handling a click or key). Keep a dragged position with .onDrag, plugin.remember(key, value) and state pos = … from plugin.recall(key, fallback) (up to \(LoomPluginLimits.rememberedKeys) keys of \(LoomPluginLimits.rememberedValueBytes) bytes, kept across launches, no prompt); .geometry($size) on the root gives the overlay size to keep it inside."
    }

    public static var guide: String {
        "Overlay particles: at most \(LoomPluginLimits.overlayEmitters) emitters, outside for loops and lists, with literal options; birthRate <= \(Int(LoomPluginLimits.overlayParticleBirthRate)), lifetime <= \(Int(LoomPluginLimits.overlayParticleLifetime)) s, lifetimeRange <= \(Int(LoomPluginLimits.overlayParticleLifetimeRange)) s, size <= \(Int(LoomPluginLimits.overlayParticleSize)), up to \(LoomPluginLimits.overlayEmitterCells) cells, and at most \(LoomPluginLimits.overlayParticles) particles alive at once (birthRate × (lifetime + lifetimeRange) summed over cells). image: is one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", ")); no image draws a soft dot. At most \(LoomPluginLimits.overlayShaders) views with .shader (the built-in shaders) and \(LoomPluginLimits.overlayScenes) Scene3D."
    }

    static func validate(_ document: Document) throws {
        var emitters: [Int] = []
        var live = 0.0
        var shaders = 0
        var scenes = 0
        for (index, node) in document.nodes.enumerated() {
            if node.kind == .scene3D { scenes += 1 }
            if node.prop(.shader) != nil { shaders += 1 }
            let spec = node.prop(.particles)
            guard node.kind == .particles || spec != nil else { continue }
            emitters.append(index)
            var fields = LoomRecord()
            if let spec {
                guard case let .constant(.record(record)) = spec else {
                    throw LoomPluginError.denied("Overlay particles take literal options such as Particles(birthRate: 12, lifetime: 10, color: \"#ffffff\"); switch emitters on and off with if")
                }
                fields = record
            }
            if node.kind == .particles, let image = node.prop(.image) {
                guard case let .constant(.string(name)) = image, name.isEmpty || particleSymbols.contains(name) else {
                    throw LoomPluginError.denied("Overlay particles draw a soft dot or one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))")
                }
            }
            live += try load(fields, inherited: nil)
        }
        guard emitters.count <= LoomPluginLimits.overlayEmitters else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayEmitters) particle emitters")
        }
        guard live <= Double(LoomPluginLimits.overlayParticles) else {
            throw LoomPluginError.budget("Overlay particles would keep about \(Int(live.rounded())) alive at once; the limit is \(LoomPluginLimits.overlayParticles). Lower birthRate or lifetime")
        }
        guard shaders <= LoomPluginLimits.overlayShaders else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayShaders) views with .shader")
        }
        guard scenes <= LoomPluginLimits.overlayScenes else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayScenes) Scene3D")
        }
        guard !emitters.isEmpty else { return }
        var repeated = Set<Int>()
        var pending = document.nodes.filter { $0.kind == .forEach || $0.kind == .list || $0.kind == .hlist }.flatMap(\.children)
        while let index = pending.popLast() {
            guard document.nodes.indices.contains(Int(index)), repeated.insert(Int(index)).inserted else { continue }
            pending.append(contentsOf: document.nodes[Int(index)].children)
        }
        guard repeated.isDisjoint(with: emitters) else {
            throw LoomPluginError.budget("Overlay particle emitters can't repeat inside for loops or lists; use cells for several kinds of particles")
        }
    }

    private static func load(_ fields: LoomRecord, inherited: LoomRecord?) throws -> Double {
        for (key, value) in fields {
            if key == "cells" {
                guard inherited == nil, case let .list(cells) = value, (1...LoomPluginLimits.overlayEmitterCells).contains(cells.count) else {
                    throw LoomPluginError.denied("Overlay particles take 1–\(LoomPluginLimits.overlayEmitterCells) cells, each a record of particle options without cells")
                }
            } else if key == "image" {
                guard let name = value.asString, particleSymbols.contains(name) else {
                    throw LoomPluginError.denied("Overlay particle image must be one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))")
                }
            } else if particleStrings.contains(key) {
                switch value {
                case .string, .record: break
                default: throw LoomPluginError.denied("Overlay particle option \(key) takes a string")
                }
            } else if particleNumbers.contains(key) {
                guard let number = value.asDouble, number.isFinite, abs(number) <= (maximums[key] ?? 1000) else {
                    throw LoomPluginError.budget("Overlay particle option \(key) must be a number of at most \(Int(maximums[key] ?? 1000))")
                }
            } else {
                throw LoomPluginError.denied("Overlay particles don't support \(key)")
            }
        }
        if case let .list(cells)? = fields["cells"] {
            return try cells.reduce(0) { total, cell in
                guard case let .record(record) = cell else {
                    throw LoomPluginError.denied("Each overlay particle cell is a record of particle options")
                }
                return total + (try load(record, inherited: fields))
            }
        }
        func number(_ key: String, _ fallback: Double) -> Double {
            fields[key]?.asDouble ?? inherited?[key]?.asDouble ?? fallback
        }
        return max(0, number("birthRate", 10)) * max(0.01, number("lifetime", 2) + max(0, number("lifetimeRange", 0)))
    }
}
