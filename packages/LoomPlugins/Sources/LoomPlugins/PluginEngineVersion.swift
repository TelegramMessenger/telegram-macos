import Foundation
import Loom3D
import LoomCompilerXPC
import LoomCore

public struct LoomPluginEngineNeed: Equatable {
    public let version: LoomPluginVersion
    public let feature: String
}

public enum LoomPluginEngine {
    public static let pageExtras = try! LoomPluginVersion("1.1.0")
    public static let effects = try! LoomPluginVersion("1.2.0")
    public static let composerLine = try! LoomPluginVersion("1.3.0")
    public static let bot = try! LoomPluginVersion("1.4.0")
    public static let games = try! LoomPluginVersion("1.5.0")
    public static let haptics = try! LoomPluginVersion("1.6.0")
    public static let asciiScenes = try! LoomPluginVersion("1.7.0")
    public static let characters = try! LoomPluginVersion("1.8.0")
    public static let payments = try! LoomPluginVersion("1.9.0")
    public static let realtime = payments
    public static let renderLimits = payments

    public static let history: [(version: LoomPluginVersion, added: String)] = [
        (.initial, "Plugins as shipped up to beta 283692; every app up to that build refuses a higher minimumEngineVersion"),
        (pageExtras, "emptyChat entries, keepInNavigation on pages and chatListMenu items, developer-signed packages"),
        (effects, "One-shot Physics, p2d and Particles in pages, panels and tabs"),
        (composerLine, "While no chat is attached, every composer line goes to on composerInput and on composerCommand; the composer follows the chat's send rights"),
        (bot, "bot.call and the manifest's bot"),
        (games, "Physics(continuous: true) game worlds in pages, tabs and emptyChat panes, several Physics containers per document, p2d.steer, Sprite over pixels art, on tick and on fixedTick next to a continuous container"),
        (haptics, "haptic.tap and haptic.pattern: Force Touch trackpad feedback within 2 s of a user action, 4 calls per action, 8 taps a second, patterns of 8 taps within 1 s, nothing while hidden or in the background"),
        (asciiScenes, "Scene3D .ascii(…): the scene redrawn every frame as SF Mono glyphs on the GPU, and .ascii(.water | .grass | .glow | .plain) on 3D nodes, under the Scene3D budgets"),
        (characters, "Model .footIK, .lookAt, .springBones, .locomotion, additive .mix layers with footstep events, Model .part and g3d.time; Scene3D .ascii(quiet:, outline:, focus:, groundDim:, aerial:, aerialRange:, crisp:, levels:), .ascii(.hero) and .ascii(style, exposure:, fill:, edges:, detail:, tint:) on 3D nodes; on hover3d and .hoverable; world-space glyph looks: .material(.glyphs(…)), .material(.water(…)), GlyphGrass, Scene3D(vignette:) and Scene3D(tiltShift:); Scene3D(shadowStrength:, shadowAmbient:, contactShadows:, hoverPaused:); .footIK(dust:); .sway(…) and GlyphGrass(push:); .glyphs(alphabets:, inkFloor:, live:); NavGrid with g3d.path, g3d.reachable and g3d.nearestFree; Particles3D and the loom:weather presets; Scene3D(wetness:, mist:, frost:, gust:, cloudShadows:); Model .meshes(hide:, show:); up to \(LoomScenePlugin.maxScenes) Scene3D views drawn in one page, each with its own camera; the share permission with plugin.snapshot and plugin.share; twice the package limits: 128 KiB per source file, 16 MiB per package, 2048 nodes, 8192 expressions, 1024 actions, 64 sources, 512 state slots and 2 MiB compiled per document, 32 models with up to 64 clips each, 64 sounds in 12 MiB (96 MiB decoded), 128 assetHashes entries"),
        (payments, "The payments permission with plugin.pay: after a click or key press, Telegram's own Stars payment sheet for an invoice link of the plugin's own bot; the plugin learns only paid, cancelled or failed; socket:<host> permissions with socket.connect, socket.send and socket.close: WebSockets (wss) to declared hosts from foreground views; the manifest bot's longPoll endpoints, which bot.call waits up to \(Int(LoomPluginBot.longPollTimeout)) seconds for; Model .materialColors (a colour per glTF material, texture: false, tint: true), Unicode symbols in 3D glyph strings (.glyphs and .water alphabets, GlyphGrass, Particles3D glyphs and splash; 64 a scene, no emoji) and up to 48 Particles3D systems drawn a frame, nearest and visible first (older apps draw the first 16, so more systems need no newer engine)")
    ]

    public static func needs(_ package: LoomPluginPackage) -> [LoomPluginEngineNeed] {
        let manifest = package.manifest
        var needs: [LoomPluginEngineNeed] = []
        if manifest.emptyChatEntry != nil {
            needs.append(.init(version: pageExtras, feature: "an emptyChat entry"))
        }
        if manifest.extensions.contains(where: { $0.keepInNavigation != nil }) {
            needs.append(.init(version: pageExtras, feature: "keepInNavigation"))
        }
        if manifest.bot != nil || manifest.requestedGrants.contains(LoomPluginManifest.botPermission) {
            needs.append(.init(version: bot, feature: "the manifest's bot and bot.call"))
        }
        if manifest.requestedGrants.contains(LoomPluginManifest.sharePermission) {
            needs.append(.init(version: characters, feature: "the share permission"))
        }
        if manifest.requestedGrants.contains(LoomPluginManifest.paymentsPermission) {
            needs.append(.init(version: payments, feature: "the payments permission"))
        }
        if !manifest.socketAllowlist.isEmpty {
            needs.append(.init(version: realtime, feature: "socket permissions"))
        }
        if manifest.bot?.longPoll != nil {
            needs.append(.init(version: realtime, feature: "bot.longPoll"))
        }
        for overrun in package.overruns(.initial) {
            needs.append(.init(version: characters, feature: overrun))
        }
        let message = LoomPluginPackage.messageDocuments(manifest)
        for id in manifest.documents.keys.sorted() where !message.contains(id) {
            guard let document = package.document(id) else { continue }
            let points = manifest.extensions.filter { $0.document == id }.map(\.point)
            if document.nodes.contains(where: { $0.prop(.physics) != nil }) || document.functions.contains(where: { $0.hasPrefix("p2d.") }) {
                needs.append(.init(version: effects, feature: "Physics or p2d in \(id)"))
            }
            if points.contains(where: { !$0.background && $0 != .overlay }),
               document.nodes.contains(where: { $0.kind == .particles || $0.prop(.particles) != nil }) {
                needs.append(.init(version: effects, feature: "Particles in \(id)"))
            }
            if document.handlers.contains(where: { $0.name == "composerInput" || $0.name == "composerCommand" }) {
                needs.append(.init(version: composerLine, feature: "on composerInput or on composerCommand in \(id)"))
            }
            if document.functions.contains(where: { $0.hasPrefix("bot.") }) {
                needs.append(.init(version: bot, feature: "bot.call in \(id)"))
            }
            for feature in gameFeatures(document) {
                needs.append(.init(version: games, feature: "\(feature) in \(id)"))
            }
            if document.functions.contains(where: { $0.hasPrefix("haptic.") }) {
                needs.append(.init(version: haptics, feature: "haptic in \(id)"))
            }
            if usesAsciiScenes(document) {
                needs.append(.init(version: asciiScenes, feature: "Scene3D .ascii in \(id)"))
            }
            if let call = sharingCalls.first(where: document.functions.contains) {
                needs.append(.init(version: characters, feature: "\(call) in \(id)"))
            }
            if let feature = characterFeature(document) {
                needs.append(.init(version: characters, feature: "\(feature) in \(id)"))
            }
            if document.functions.contains("plugin.pay") {
                needs.append(.init(version: payments, feature: "plugin.pay in \(id)"))
            }
            if document.functions.contains(where: { $0.hasPrefix("socket.") }) {
                needs.append(.init(version: realtime, feature: "socket in \(id)"))
            }
            if let feature = LoomScenePlugin.pluginEngine190Feature(document), !feature.hasSuffix("Particles3D systems in one document") {
                needs.append(.init(version: renderLimits, feature: "\(feature) in \(id)"))
            }
        }
        return needs
    }

    static func usesAsciiScenes(_ document: Document) -> Bool {
        for node in document.nodes {
            for prop in node.props where prop.key == .scene3d || prop.key == .node3d {
                switch prop.value {
                case let .constant(.record(record)):
                    if record["ascii"] != nil { return true }
                case .constant, .binding, .action:
                    continue
                case let .expr(index):
                    guard document.exprs.indices.contains(Int(index)) else { continue }
                    let builds = document.exprs[Int(index)].code.contains { instruction in
                        if case let .makeRecord(literal) = instruction { return literal.keys.contains("ascii") }
                        return false
                    }
                    if builds { return true }
                }
            }
        }
        return false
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
        func inRecord(_ record: LoomRecord, scene: Bool) -> String? {
            if scene {
                if record["vignette"] != nil { return "Scene3D(vignette:)" }
                if record["tiltShift"] != nil { return "Scene3D(tiltShift:)" }
                if record.keys.contains(where: { sceneShadowKeys.contains($0) }) { return "Scene3D(shadowStrength:, shadowAmbient:, contactShadows:)" }
                if case let .record(ascii)? = record["ascii"], ascii.keys.contains(where: { readableAsciiKeys.contains($0) }) { return "Scene3D .ascii(quiet:, outline:, focus:, groundDim:, aerial:)" }
                return nil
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
                            } else if literal.keys.contains("vignette"), literal.keys.contains(where: { sceneOnlyKeys.contains($0) }) {
                                return "Scene3D(vignette:)"
                            } else if literal.keys.contains("tiltShift") {
                                return "Scene3D(tiltShift:)"
                            } else if literal.keys.contains(where: { sceneShadowKeys.contains($0) }) {
                                return "Scene3D(shadowStrength:, shadowAmbient:, contactShadows:)"
                            } else if literal.keys.contains(where: { readableAsciiKeys.contains($0) }) {
                                return "Scene3D .ascii(quiet:, outline:, focus:, groundDim:, aerial:)"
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

    public static func required(_ package: LoomPluginPackage) -> LoomPluginVersion {
        needs(package).map(\.version).max() ?? .initial
    }

    public static func check(_ package: LoomPluginPackage) throws {
        let declared = package.manifest.minimumEngineVersion
        let missing = needs(package).filter { $0.version > declared }
        guard let highest = missing.map(\.version).max() else { return }
        let features = missing.sorted { $0.version > $1.version }.map { "\($0.feature) (\($0.version))" }.joined(separator: ", ")
        throw LoomPluginError.invalid("minimumEngineVersion is \(declared), but the plugin uses \(features). Set \"minimumEngineVersion\": \"\(highest)\" so older Telegram versions refuse it with \"Update Telegram\" instead of breaking.")
    }
}
