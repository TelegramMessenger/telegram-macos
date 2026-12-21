import Foundation
import Loom3D
import LoomCompilerXPC
import LoomCore

struct LoomPluginEngineNeed: Equatable {
    let version: LoomPluginVersion
    let feature: String
}

package enum LoomPluginEngine {
    static let pageExtras = try! LoomPluginVersion("1.1.0")
    static let effects = try! LoomPluginVersion("1.2.0")
    static let composerLine = try! LoomPluginVersion("1.3.0")
    static let bot = try! LoomPluginVersion("1.4.0")
    static let games = try! LoomPluginVersion("1.5.0")
    static let haptics = try! LoomPluginVersion("1.6.0")
    static let asciiScenes = try! LoomPluginVersion("1.7.0")
    static let characters = try! LoomPluginVersion("1.8.0")
    static let payments = try! LoomPluginVersion("1.9.0")
    static let realtime = payments
    static let renderLimits = payments

    static func needs(_ package: LoomPluginPackage) -> [LoomPluginEngineNeed] {
        let manifest = package.manifest
        let grants = manifest.requestedGrants
        let manifestChecks: [(Bool, LoomPluginVersion, String)] = [
            (manifest.emptyChatEntry != nil, pageExtras, "an emptyChat entry"),
            (manifest.extensions.contains { $0.keepInNavigation != nil }, pageExtras, "keepInNavigation"),
            (manifest.bot != nil || grants.contains(LoomPluginManifest.botPermission), bot, "the manifest's bot and bot.call"),
            (grants.contains(LoomPluginManifest.sharePermission), characters, "the share permission"),
            (grants.contains(LoomPluginManifest.paymentsPermission), payments, "the payments permission"),
            (!manifest.socketAllowlist.isEmpty, realtime, "socket permissions"),
            (manifest.bot?.longPoll != nil, realtime, "bot.longPoll")
        ]
        var needs = manifestChecks.compactMap { used, version, feature in
            used ? LoomPluginEngineNeed(version: version, feature: feature) : nil
        }
        needs += package.overruns(.initial).map { .init(version: characters, feature: $0) }

        let messages = LoomPluginPackage.messageDocuments(manifest)
        for id in manifest.documents.keys.sorted() where !messages.contains(id) {
            guard let document = package.document(id) else { continue }
            let functions = document.functions
            let isForeground = manifest.extensions.contains { $0.document == id && !$0.point.background && $0.point != .overlay }
            func add(_ version: LoomPluginVersion, _ feature: String?, when used: Bool = true) {
                if used, let feature { needs.append(.init(version: version, feature: "\(feature) in \(id)")) }
            }
            let physics = document.nodes.contains { $0.prop(.physics) != nil } || functions.contains { $0.hasPrefix("p2d.") }
            add(effects, "Physics or p2d", when: physics)
            add(effects, "Particles", when: isForeground && document.nodes.contains { $0.kind == .particles || $0.prop(.particles) != nil })
            add(composerLine, "on composerInput or on composerCommand",
                when: document.handlers.contains { $0.name == "composerInput" || $0.name == "composerCommand" })
            add(bot, "bot.call", when: functions.contains { $0.hasPrefix("bot.") })
            for feature in gameFeatures(document) { add(games, feature) }
            add(haptics, "haptic", when: functions.contains { $0.hasPrefix("haptic.") })
            add(asciiScenes, "Scene3D .ascii", when: usesAsciiScenes(document))
            add(characters, sharingCalls.first(where: functions.contains))
            add(characters, characterFeature(document))
            add(payments, "plugin.pay", when: functions.contains("plugin.pay"))
            add(realtime, "socket", when: functions.contains { $0.hasPrefix("socket.") })
            if let feature = LoomScenePlugin.pluginEngine190Feature(document), !feature.hasSuffix("Particles3D systems in one document") {
                add(renderLimits, feature)
            }
        }
        return needs
    }

    static func usesAsciiScenes(_ document: Document) -> Bool {
        document.nodes.contains { node in
            node.props.contains { prop in
                guard prop.key == .scene3d || prop.key == .node3d else { return false }
                switch prop.value {
                case let .constant(.record(record)):
                    return record["ascii"] != nil
                case let .expr(index) where document.exprs.indices.contains(Int(index)):
                    return document.exprs[Int(index)].code.contains {
                        if case let .makeRecord(literal) = $0 { return literal.keys.contains("ascii") }
                        return false
                    }
                default:
                    return false
                }
            }
        }
    }

    static let characterNodeKeys: [(String, String)] = [("footIK", ".footIK"), ("lookAt", ".lookAt"), ("springs", ".springBones"), ("locomotion", ".locomotion"), ("asciiExposure", ".ascii(exposure:) on a 3D node"), ("asciiFill", ".ascii(fill:) on a 3D node"), ("asciiEdges", ".ascii(edges:) on a 3D node"), ("asciiDetail", ".ascii(detail:) on a 3D node"), ("asciiTint", ".ascii(tint:) on a 3D node"), ("hoverable", ".hoverable"), ("part", "Model .part"), ("grass", "GlyphGrass"), ("navgrid", "NavGrid"), ("sway", ".sway"), ("particles", "Particles3D"), ("meshes", "Model .meshes")]
    static let navigationQueries = ["g3d.path", "g3d.reachable", "g3d.nearestFree"]
    static let sharingCalls = ["plugin.snapshot", "plugin.share"]
    static let sceneOnlyKeys: Set<String> = ["camera", "shadows", "paused", "gravity", "seed", "fields", "timeScale", "tickHz", "layers", "tickBudget", "ascii"]
    static let glyphMaterials: Set<String> = ["glyphs", "water"]
    static let sceneShadowKeys: Set<String> = ["shadowStrength", "shadowAmbient", "contactShadows", "hoverPaused", "frost", "gust", "wetness", "mist", "cloudShadows"]
    static let readableAsciiKeys: Set<String> = ["quiet", "outline", "focus", "groundDim", "aerial", "aerialRange", "crisp", "levels"]

    static func characterFeature(_ document: Document) -> String? {
        if LoomScenePlugin.hostsSeveralScenes(document) { return "several Scene3D views" }
        if document.functions.contains("g3d.time") { return "g3d.time" }
        if let query = navigationQueries.first(where: { document.functions.contains($0) }) { return query }
        if document.handlers.contains(where: { $0.name == "hover3d" }) { return "on hover3d" }
        func sceneFeature(hasKey: (String) -> Bool, vignette: Bool, readableAscii: Bool) -> String? {
            if vignette { return "Scene3D(vignette:)" }
            if hasKey("tiltShift") { return "Scene3D(tiltShift:)" }
            if sceneShadowKeys.contains(where: hasKey) { return "Scene3D(shadowStrength:, shadowAmbient:, contactShadows:)" }
            return readableAscii ? "Scene3D .ascii(quiet:, outline:, focus:, groundDim:, aerial:)" : nil
        }
        func inRecord(_ record: LoomRecord, scene: Bool) -> String? {
            if scene {
                let readableAscii: Bool
                if case let .record(ascii)? = record["ascii"] { readableAscii = readableAsciiKeys.contains { ascii[$0] != nil } }
                else { readableAscii = false }
                return sceneFeature(hasKey: { record[$0] != nil }, vignette: record["vignette"] != nil, readableAscii: readableAscii)
            }
            for (key, feature) in characterNodeKeys where record[key] != nil { return feature }
            if case let .record(material)? = record["material"], let kind = material["case"]?.asString, glyphMaterials.contains(kind) { return ".material(.\(kind))" }
            if let kind = record["material"]?.asString, glyphMaterials.contains(kind) { return ".material(.\(kind))" }
            if record["ascii"]?.asString == "hero" { return ".ascii(.hero)" }
            if let mixes = record["mix"]?.asList, mixes.contains(where: { if case let .record(m) = $0 { return m["additive"] != nil }; return false }) { return "additive .mix" }
            return nil
        }
        for node in document.nodes {
            for prop in node.props where prop.key == .scene3d || prop.key == .node3d {
                switch prop.value {
                case let .constant(.record(record)):
                    if let feature = inRecord(record, scene: prop.key == .scene3d) { return feature }
                case .constant, .binding, .action:
                    continue
                case let .expr(index):
                    guard document.exprs.indices.contains(Int(index)) else { continue }
                    var hero = false, asciiKey = false, glyphs: String?
                    for instruction in document.exprs[Int(index)].code {
                        switch instruction {
                        case let .makeRecord(literal):
                            if prop.key == .node3d {
                                for (key, feature) in characterNodeKeys where literal.keys.contains(key) { return feature }
                                if literal.keys.contains("additive") { return "additive .mix" }
                                if literal.keys.contains("ascii") { asciiKey = true }
                            } else if let feature = sceneFeature(
                                hasKey: literal.keys.contains,
                                vignette: literal.keys.contains("vignette") && literal.keys.contains(where: sceneOnlyKeys.contains),
                                readableAscii: literal.keys.contains(where: readableAsciiKeys.contains)
                            ) {
                                return feature
                            }
                        case let .push(value):
                            if value.asString == "hero" { hero = true }
                            if let kind = value.asString, glyphMaterials.contains(kind) { glyphs = kind }
                        default:
                            continue
                        }
                    }
                    if prop.key == .node3d && hero && asciiKey { return ".ascii(.hero)" }
                    if prop.key == .node3d, let kind = glyphs { return ".material(.\(kind))" }
                }
            }
        }
        return nil
    }

    static func gameFeatures(_ document: Document) -> [String] {
        var features: [String] = []
        let containers = LoomSandboxEffects.physicsContainers(document)
        if LoomSandboxEffects.usesContinuousPhysics(document) { features.append("Physics(continuous: true)") }
        if containers.count > 1 { features.append("several Physics containers") }
        if document.functions.contains("p2d.steer") { features.append("p2d.steer") }
        if document.nodes.contains(where: { $0.prop(.game) != nil }) { features.append("Sprite") }
        if !containers.isEmpty, document.handlers.contains(where: { $0.name == "tick" || $0.name == "fixedTick" }) {
            features.append("on tick next to Physics")
        }
        return features
    }

    package static func check(_ package: LoomPluginPackage) throws {
        let declared = package.manifest.minimumEngineVersion
        let missing = needs(package).filter { $0.version > declared }
        guard let highest = missing.map(\.version).max() else { return }
        let features = missing.sorted { $0.version > $1.version }.map { "\($0.feature) (\($0.version))" }.joined(separator: ", ")
        throw LoomPluginError.invalid("minimumEngineVersion is \(declared), but the plugin uses \(features). Set \"minimumEngineVersion\": \"\(highest)\" so older Telegram versions refuse it with \"Update Telegram\" instead of breaking.")
    }
}
