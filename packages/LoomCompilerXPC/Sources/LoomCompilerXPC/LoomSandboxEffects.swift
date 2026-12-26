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

    static var particleMaximums: [String: Double] {
        ["birthRate": Double(budget.emitterParticles) / 0.05, "duration": budget.emitterSeconds, "size": 48, "scale": 4, "scaleRange": 4]
    }

    static let continuousPhysics: Set<String> = ["camera", "world", "timeScale", "tickHz"]

    static let continuousHandlers: Set<String> = ["tick", "fixedTick"]

    public static var guide: String {
        "Physics and Particles in pages, panels and tabs are one-shot effects: start them from a click, key or command. A Physics { … } run lasts at most \(Int(budget.runSeconds)) s of visible time (\(budget.bodies) bodies, \(Int(budget.framesPerSecond)) fps, \(budget.particles) p2d.burst pieces), then the world freezes where it is; the next run needs another user action, and one during a run starts a fresh run. Physics(continuous: true) is a game world: in a page, tab or emptyChat pane that is on screen and focused it runs without the run cap (at most \(game.movingBodies) dynamic or kinematic bodies and \(game.staticBodies) static ones, \(Int(game.framesPerSecond)) fps, \(Int(game.stepHz)) steps a second, \(Int(game.cpuMillisecondsPerSecond)) ms of main-thread time a second); it pauses while the page is hidden, another window or app is in front, after \(Int(game.idleSeconds)) s without a click, key or command, or when it runs over its time budget, and the next click, key or command resumes it; elsewhere it runs one-shot. Walk characters with p2d.steer(id, x, y, speed) and show them with Sprite over pixels art; on tick, on fixedTick, camera:, world:, timeScale: and tickHz: need a continuous container. Use at most \(budget.containers) Physics containers per document, outside for loops; they share one cap of \(LoomEffectBudget.pluginGame.bodies) bodies and \(budget.particles) pieces, and p2d.burst(x, y, count, power, colors, physics) names the container by its .id. Remove a container with if when the effect ends. Particles(…) fire once for duration: at most \(budget.emitterSeconds) s with literal options (lifetime + lifetimeRange <= \(Int(budget.emitterLifetime)) s, birthRate × duration <= \(Int(budget.emitterParticles)) summed over cells, up to \(budget.emitters) emitters outside for loops, image: one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", ")) or none for a soft dot); show the emitter with if to fire it again after a user action."
    }

    public static func violation(_ document: Document) -> String? {
        physicsViolation(document) ?? gameViolation(document) ?? particlesViolation(document)
    }

    static func gameValues(_ document: Document, _ prop: PropValue) -> [Value] {
        switch prop {
        case let .constant(value):
            return [value]
        case let .expr(index):
            guard document.exprs.indices.contains(Int(index)) else { return [] }
            return document.exprs[Int(index)].code.compactMap { op in
                if case let .push(value) = op { return value }
                return nil
            }
        default:
            return []
        }
    }

    static func gameViolation(_ document: Document) -> String? {
        let games = document.nodes.compactMap { $0.prop(.game) }
        guard !games.isEmpty else { return nil }
        guard usesContinuousPhysics(document) else {
            return "Sprite runs on a continuous game clock; put it in a Physics(continuous: true) container (pages, tabs and emptyChat panes)"
        }
        for prop in games {
            var sheet: LoomRecord?
            for value in gameValues(document, prop) {
                guard case let .record(record) = value else { continue }
                if record["layers"] != nil || record["tilesets"] != nil || record["kind"]?.asString == "tilemap" {
                    return "Tilemap is one of the unsupported views in add-ons; draw the ground with views and static bodies"
                }
                if record["clips"] != nil, record["fw"] != nil { sheet = record }
                if case let .record(inner)? = record["sheet"] { sheet = inner }
            }
            guard let sheet else { return "Add-on sprites name a spritesheet declaration: Sprite(\"hero\")" }
            guard case let .record(art)? = sheet["pixels"], let w = art["w"]?.asInt, let h = art["h"]?.asInt, w * h <= game.spritePixels else {
                return "Add-on sprites draw pixels art declared in the document, at most \(game.spritePixels) pixels per sheet; image atlases aren't available"
            }
            let frames = (sheet["clips"]?.asList ?? []).reduce(0) { $0 + ($1.asList.flatMap { $0.count > 1 ? $0[1].asList?.count : nil } ?? 0) }
            guard frames <= game.spriteFrames else {
                return "Add-on sprite sheets play at most \(game.spriteFrames) frames over all their clips"
            }
        }
        return nil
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

    static func physicsViolation(_ document: Document) -> String? {
        let containers = physicsContainers(document)
        guard !containers.isEmpty else { return nil }
        guard containers.count <= budget.containers else {
            return "Use at most \(budget.containers) Physics containers per add-on document; they share one cap of \(LoomEffectBudget.pluginGame.bodies) bodies"
        }
        guard repeated(document).isDisjoint(with: containers) else {
            return "Physics can't repeat inside for loops or lists; each container is its own simulation"
        }
        var anyContinuous = false
        for node in containers {
            let continuous = isContinuous(document, node)
            if case let .constant(.record(fields))? = document.nodes[node].prop(.physics) {
                if let flag = fields["continuous"], flag != .bool(true), flag != .bool(false) {
                    return "Physics(continuous:) takes true or false"
                }
                let bodies = continuous ? LoomEffectBudget.pluginGame.bodies : budget.bodies
                if let n = fields["maxBodies"]?.asDouble, !(n.isFinite && n <= Double(bodies)) {
                    return "Add-on Physics holds at most \(bodies) bodies; lower maxBodies:"
                }
                let hz = continuous ? game.stepHz : budget.stepHz
                if let n = fields["hz"]?.asDouble, !(n.isFinite && n <= hz) {
                    return continuous ? "Continuous add-on Physics steps at most \(Int(hz)) times a second; lower hz:" : "Add-on Physics steps at most \(Int(hz)) times a second; lower hz:"
                }
                if let n = fields["substeps"]?.asDouble, !(n.isFinite && n <= 4) {
                    return "Add-on Physics uses at most 4 substeps"
                }
            }
            if continuous {
                anyContinuous = true
            } else if let key = physicsKeys(document, node).sorted().first(where: { continuousPhysics.contains($0) }) {
                return "Physics(\(key):) belongs to games that run continuously; add continuous: true to the container (it runs continuously in pages, tabs and emptyChat panes) or remove \(key):"
            }
        }
        if !anyContinuous, let handler = document.handlers.first(where: { continuousHandlers.contains($0.name) }) {
            return "on \(handler.name) is a continuous game loop; add-on Physics runs one-shot effects of at most \(Int(budget.runSeconds)) s started by a click, key or command unless a container is Physics(continuous: true), which runs in pages, tabs and emptyChat panes"
        }
        return nil
    }

    static func particlesViolation(_ document: Document) -> String? {
        var emitters: [Int] = []
        var burst = 0.0
        for (index, node) in document.nodes.enumerated() {
            let spec = node.prop(.particles)
            guard node.kind == .particles || spec != nil else { continue }
            emitters.append(index)
            var fields = LoomRecord()
            if let spec {
                guard case let .constant(.record(record)) = spec else {
                    return "Add-on particles take literal options such as Particles(birthRate: 300, lifetime: 0.8, duration: 0.3, color: \"secondary\"); fire one again by showing it with if"
                }
                fields = record
            }
            if node.kind == .particles, let image = node.prop(.image) {
                guard case let .constant(.string(name)) = image, name.isEmpty || particleSymbols.contains(name) else {
                    return "Add-on particles draw a soft dot or one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))"
                }
            }
            switch load(fields, inherited: nil) {
            case let .failure(message): return message
            case let .success(count): burst += count
            }
        }
        guard !emitters.isEmpty else { return nil }
        guard emitters.count <= budget.emitters else {
            return "Add-ons use at most \(budget.emitters) particle emitters per document"
        }
        guard burst <= Double(budget.emitterParticles) + 0.5 else {
            return "Add-on particles would emit about \(Int(burst.rounded())) in one burst; the limit is \(Int(budget.emitterParticles)) (birthRate × duration summed over cells). Lower birthRate or duration"
        }
        guard repeated(document).isDisjoint(with: emitters) else {
            return "Add-on particle emitters can't repeat inside for loops or lists; use cells for several kinds of particles"
        }
        return nil
    }

    enum Loaded {
        case success(Double)
        case failure(String)
    }

    static func load(_ fields: LoomRecord, inherited: LoomRecord?) -> Loaded {
        for (key, value) in fields {
            if key == "cells" {
                guard inherited == nil, case let .list(cells) = value, (1...budget.emitters).contains(cells.count) else {
                    return .failure("Add-on particles take 1–\(budget.emitters) cells, each a record of particle options without cells")
                }
            } else if key == "image" {
                guard let name = value.asString, particleSymbols.contains(name) else {
                    return .failure("Add-on particle image must be one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))")
                }
            } else if particleStrings.contains(key) {
                switch value {
                case .string, .record: break
                default: return .failure("Add-on particle option \(key) takes a string")
                }
            } else if particleNumbers.contains(key) {
                let maximum = particleMaximums[key] ?? 1000
                guard let number = value.asDouble, number.isFinite, abs(number) <= maximum else {
                    return .failure("Add-on particle option \(key) must be a number of at most \(maximum.formatted)")
                }
            } else {
                return .failure("Add-on particles don't support \(key)")
            }
        }
        func number(_ key: String, _ fallback: Double) -> Double {
            fields[key]?.asDouble ?? inherited?[key]?.asDouble ?? fallback
        }
        if max(0, number("lifetime", 2)) + max(0, number("lifetimeRange", 0)) > budget.emitterLifetime + 0.0001 {
            return .failure("Add-on particles live at most \(budget.emitterLifetime.formatted) s: lifetime + lifetimeRange <= \(budget.emitterLifetime.formatted)")
        }
        let seconds = min(max(number("duration", budget.emitterSeconds), 0), budget.emitterSeconds)
        if case let .list(cells)? = fields["cells"] {
            var total = 0.0
            for cell in cells {
                guard case let .record(record) = cell else { return .failure("Each add-on particle cell is a record of particle options") }
                switch load(record, inherited: fields) {
                case let .failure(message): return .failure(message)
                case let .success(count): total += count
                }
            }
            return .success(total)
        }
        return .success(max(0, number("birthRate", 10)) * seconds)
    }
}

private extension Double {
    var formatted: String { self == rounded() ? String(Int(self)) : String(self) }
}
