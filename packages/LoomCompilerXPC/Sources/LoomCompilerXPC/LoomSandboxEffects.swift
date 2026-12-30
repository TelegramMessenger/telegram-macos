import Foundation
import LoomCore
import LoomUI

public enum LoomSandboxEffects {
    public static let budget = LoomEffectBudget.plugin
    public static let game = LoomContinuousBudget.plugin

    public static let particleSymbols: Set<String> = [
        "snowflake", "sparkle", "sparkles", "star", "star.fill", "heart", "heart.fill", "circle", "circle.fill",
        "leaf", "leaf.fill", "drop", "drop.fill", "cloud.fill", "bolt.fill", "flame.fill", "moon.fill", "sun.max.fill",
        "music.note", "music.quarternote.3", "gift.fill", "balloon.fill", "seal.fill", "suit.heart.fill", "diamond.fill"
    ]

    public static let particleStrings: Set<String> = ["color", "image", "shape", "mode", "renderMode"]

    public static let particleNumbers: Set<String> = [
        "birthRate", "lifetime", "lifetimeRange", "velocity", "velocityRange", "direction", "emissionRange", "spin", "spinRange",
        "scale", "scaleRange", "scaleSpeed", "alphaSpeed", "alphaRange", "xAcceleration", "yAcceleration", "colorRange",
        "size", "x", "y", "width", "height", "duration"
    ]

    public static var guide: String {
        "Physics and Particles in pages, panels and tabs are one-shot effects: start them from a click, key or command. A Physics { … } run lasts at most \(Int(budget.runSeconds)) s of visible time (\(budget.bodies) bodies, \(Int(budget.framesPerSecond)) fps, \(budget.particles) p2d.burst pieces), then the world freezes where it is; the next run needs another user action, and one during a run starts a fresh run. Physics(continuous: true) is a game world: in a page, tab or emptyChat pane that is on screen and focused it runs without the run cap (at most \(game.movingBodies) dynamic or kinematic bodies and \(game.staticBodies) static ones, \(Int(game.framesPerSecond)) fps, \(Int(game.stepHz)) steps a second, \(Int(game.cpuMillisecondsPerSecond)) ms of main-thread time a second); it pauses while the page is hidden, another window or app is in front, after \(Int(game.idleSeconds)) s without a click, key or command, or when it runs over its time budget, and the next click, key or command resumes it; elsewhere it runs one-shot. Walk characters with p2d.steer(id, x, y, speed) and show them with Sprite over pixels art; on tick, on fixedTick, camera:, world:, timeScale: and tickHz: need a continuous container. Use at most \(budget.containers) Physics containers per document, outside for loops; they share one cap of \(LoomEffectBudget.pluginGame.bodies) bodies and \(budget.particles) pieces, and p2d.burst(x, y, count, power, colors, physics) names the container by its .id. Remove a container with if when the effect ends. Particles(…) fire once for duration: at most \(budget.emitterSeconds) s with literal options (lifetime + lifetimeRange <= \(Int(budget.emitterLifetime)) s, birthRate × duration <= \(Int(budget.emitterParticles)) summed over cells, up to \(budget.emitters) emitters outside for loops, image: one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", ")) or none for a soft dot); show the emitter with if to fire it again after a user action."
    }

    public static func repeated(_ document: Document) -> Set<Int> {
        var repeated = Set<Int>()
        var pending = document.nodes.filter { $0.kind == .forEach || $0.kind == .list || $0.kind == .hlist }.flatMap(\.children)
        while let index = pending.popLast() {
            guard document.nodes.indices.contains(Int(index)), repeated.insert(Int(index)).inserted else { continue }
            pending.append(contentsOf: document.nodes[Int(index)].children)
        }
        return repeated
    }

    public static func physicsContainers(_ document: Document) -> [Int] {
        document.nodes.indices.filter { document.nodes[$0].prop(.physics) != nil }
    }

    public static func physicsKeys(_ document: Document, _ node: Int) -> [String] {
        switch document.nodes[node].prop(.physics) {
        case let .constant(.record(fields))?:
            return Array(fields.keys)
        case let .expr(index)?:
            guard document.exprs.indices.contains(Int(index)), case let .makeRecord(shape)? = document.exprs[Int(index)].code.last else { return [] }
            return shape.keys
        default:
            return []
        }
    }

    public static func isContinuous(_ document: Document, _ node: Int) -> Bool {
        if case let .constant(.record(fields))? = document.nodes[node].prop(.physics) {
            return fields["continuous"]?.isTruthy ?? false
        }
        return physicsKeys(document, node).contains("continuous")
    }

    public static func usesContinuousPhysics(_ document: Document) -> Bool {
        physicsContainers(document).contains { isContinuous(document, $0) }
    }
}
