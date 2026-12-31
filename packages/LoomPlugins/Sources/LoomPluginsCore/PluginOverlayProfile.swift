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
        guard let found = LoomPageRules.violation(document.encoded(), set: "overlay") else { return }
        throw found.overBudget ? LoomPluginError.budget(found.reason) : LoomPluginError.denied(found.reason)
    }
}
