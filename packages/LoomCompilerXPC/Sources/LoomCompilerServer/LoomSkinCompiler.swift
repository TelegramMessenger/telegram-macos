import Foundation
import LoomCompiler
@_spi(CompilerService) import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomUI

extension LoomCompileSession {
    public static func composeSkin(_ layers: [LoomSkinLayer], prelude: String, checking: Bool) throws -> LoomSkinComposition {
        var contracts = LoomSkinContracts.all
        guard !contracts.isEmpty, contracts.count == LoomSkinContracts.links.count else { throw LoomCompilation.Failure(message: "Invalid contracts.json") }
        func key(_ parameter: String) -> String { String(parameter.prefix { !" =:".contains($0) }) }
        var layers = layers
        for (name, link) in LoomSkinContracts.links {
            if let component = link.component {
                contracts[name]?.name = component
                for index in layers.indices {
                    layers[index].components[name] = layers[index].components[name]?.replacingOccurrences(
                        of: #"^\s*component\s+"# + name + #"\b"#, with: "component " + component, options: .regularExpression)
                }
            }
            let parameters = contracts[name]?.parameters.map(key) ?? []
            for (field, values) in link.allowedValues ?? [:] {
                guard parameters.contains(field), !values.isEmpty, Set(values).count == values.count else {
                    throw LoomCompilation.Failure(message: "Invalid allowedValues for \(name).\(field)")
                }
            }
            guard let base = link.base else {
                if link.map != nil || link.variant != nil { throw LoomCompilation.Failure(message: "Missing base for \(name)") }
                continue
            }
            let mapping = link.map ?? [:]
            let targets = parameters.map { mapping[$0] ?? $0 } + (link.variant == nil ? [] : ["variant"])
            guard let parent = contracts[base], parent.protected == contracts[name]?.protected,
                  Set(mapping.keys).isSubset(of: parameters), Set(targets).count == targets.count,
                  Set(targets).isSubset(of: parent.parameters.map(key)),
                  parent.parameters.allSatisfy({ $0.contains("=") || targets.contains(key($0)) }),
                  link.variant.map({ LoomSkinContracts.links[base]?.allowedValues?["variant"]?.contains($0) == true }) ?? true,
                  !LoomSkinContracts.path(base).contains(name) else { throw LoomCompilation.Failure(message: "Invalid base or variant for \(name)") }
        }
        guard Set(contracts.values.map(\.name)).count == contracts.count else { throw LoomCompilation.Failure(message: "Duplicate contract component") }
        var result = LoomSkinComposer.compose(prelude: prelude, protectedPrelude: LoomPrelude.telegram, contracts: contracts,
            definition: LoomSkinContracts.definition, layers: layers, checksOfficialLayers: checking) { name, source in
            guard !contracts.values.contains(where: { $0.name == name }), let definition = LoomSkinContracts.definition(name) else {
                throw LoomCompilation.Failure(message: "Unknown prelude component \(name)")
            }
            return try LoomComponentLayout.replacement(source, for: definition)
        }
        if layers.allSatisfy(\.official) { result.protectedPrelude = result.prelude }
        let direct = result.implementations
        var prepared: LoomCompiler.PreparedPrelude?
        var rejected = [String: String]()
        for name in LoomSkinContracts.derived {
            let ancestor = LoomSkinContracts.path(name).first { direct[$0] != nil }
            let owner = ancestor.flatMap { direct[$0] }
            result.implementations[name] = owner
            let layer = layers.firstIndex { $0.id == owner && !$0.official }
            guard checking || layer != nil, let contract = contracts[name] else { continue }
            if prepared == nil { prepared = try LoomCompiler.PreparedPrelude(result.prelude) }
            guard let prepared else { continue }
            do { try LoomComponentContracts.check(contract, prelude: prepared) }
            catch {
                guard let layer, let ancestor else { throw error }
                layers[layer].components[ancestor] = nil
                let prefix = layer == layers.count - 1 ? "" : layers[layer].id + "."
                rejected["component." + prefix + ancestor] = String(describing: error)
            }
        }
        if !rejected.isEmpty {
            result = try composeSkin(layers, prelude: prelude, checking: checking)
            result.failures.merge(rejected) { $1 }
        }
        return result
    }

    public func editSkin(_ source: Data, edit: Data, reply: @escaping (Data?, String?) -> Void) {
        do {
            guard source.count <= LoomSkinPackage.maxInput, edit.count <= 1 << 20, LoomPlatform.allows(.user) else {
                throw LoomCompilation.Failure(message: "Limit the package to 2 MiB and each definition to 128 KiB.")
            }
            let fields = try JSONDecoder().decode([String: String].self, from: edit)
            reply(try SkinSource.edit(source, fields: fields), nil)
        } catch { reply(nil, LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error))) }
    }

    public func compileSkin(_ source: Data, build: Int, reply: @escaping (Data?, String?) -> Void) {
        let thread = Thread {
            let watchdog = DispatchWorkItem { _exit(3) }
            DispatchQueue.global().asyncAfter(deadline: .now() + LoomCompilerXPCInterface.requestWatchdog, execute: watchdog)
            defer { watchdog.cancel() }
            do { reply(try Self.compiledSkin(source, build: build), nil) }
            catch { reply(nil, LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error))) }
        }
        start(thread, priority: .userInitiated)
    }

    public static func compiledSkin(_ source: Data, build: Int, checking: Bool = false) throws -> Data {
        let package = try SkinSource.compile(source, build: build, checking: checking)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(package)
        guard bytes.count <= LoomSkinPackage.maxReply else { throw LoomCompilation.Failure(message: "Skin output too large") }
        return bytes
    }
}

private struct SkinLayerInput: Codable {
    let bytes: Data
    let official: Bool
}

private struct SkinSource: Decodable {
    let formatVersion: Int?
    let manifest: LoomSkinManifest
    let style: LoomSkinStyle?
    let theme: LoomSkinTheme?
    let assets: [String: LoomSkinAsset]?
    let slots: [String: String]?
    let components: [String: String]?
    let replacements: [String: String]?
    let screens: [String: String]?
    let icons: [String: String]?

    static let topLevel: Set<String> = ["formatVersion", "manifest", "style", "theme", "assets", "slots", "components", "replacements", "screens", "icons"]

    static func layers(_ data: Data) throws -> [SkinLayerInput] {
        guard data.starts(with: LoomSkinPackage.chainMagic) else { return [SkinLayerInput(bytes: data, official: false)] }
        guard data.count <= LoomSkinPackage.maxChainInput else { throw LoomCompilation.Failure(message: "Skin chain too large") }
        let layers = try PropertyListDecoder().decode([SkinLayerInput].self, from: data.dropFirst(LoomSkinPackage.chainMagic.count))
        guard (1...LoomSkinContracts.maximumChain).contains(layers.count), layers.allSatisfy({ $0.bytes.count <= LoomSkinPackage.maxInput }) else {
            throw LoomCompilation.Failure(message: "Use a parent chain of at most \(LoomSkinContracts.maximumChain) packages of 2 MiB each.")
        }
        return layers
    }

    static func parse(_ data: Data) throws -> (source: SkinSource, object: [String: Any]) {
        guard data.count <= LoomSkinPackage.maxInput, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).isSubset(of: topLevel) else {
            throw LoomCompilation.Failure(message: "Expected a source skin package")
        }
        let input = try JSONDecoder().decode(Self.self, from: data)
        guard LoomSkinPackage.formatVersions.contains(input.formatVersion ?? 1) else {
            throw LoomCompilation.Failure(message: "Incompatible skin format. Export a version 1 or 2 .tgskin or update Telegram.")
        }
        if let style = object["style"] as? [String: Any] {
            try checkStyle(style)
        }
        try checkKeys(object["theme"] as? [String: Any] ?? [:], allowed: ["icons"])
        return (input, object)
    }

    static func checkStyle(_ style: [String: Any]) throws {
        try checkKeys(style, allowed: ["tokens", "day", "night", "palette", "glass", "sidebar", "folders", "foldersWidth", "sidebarWidth", "bubbles", "bubbleTail", "settingsOrder", "titlebar", "fontFamily", "presentations", "motion",
                                       "chatHeader", "composer", "menu", "scrollbar", "wallpaper", "tabBar", "chatListButtons", "modal", "toast"])
        try checkKeys(style["chatHeader"] as? [String: Any] ?? [:], allowed: ["layout", "avatar", "panels"])
        try checkKeys(style["composer"] as? [String: Any] ?? [:], allowed: ["layout", "panels"])
        try checkKeys(style["menu"] as? [String: Any] ?? [:], allowed: ["radius", "padding", "itemHeight", "day", "night"])
        try checkKeys(style["scrollbar"] as? [String: Any] ?? [:], allowed: ["width", "radius", "inset", "top", "bottom", "hoverWidth", "hold", "fade", "day", "night"])
        try checkKeys(style["wallpaper"] as? [String: Any] ?? [:], allowed: ["day", "night"])
        for side in ["day", "night"] {
            try checkKeys((style["wallpaper"] as? [String: Any])?[side] as? [String: Any] ?? [:], allowed: ["colors", "rotation", "pattern", "intensity"])
        }
        try checkKeys(style["motion"] as? [String: Any] ?? [:], allowed: Set(LoomSkinPackage.motionRanges.keys).union(["curve"]))
        try checkKeys(style["toast"] as? [String: Any] ?? [:], allowed: Set(LoomSkinPackage.toastRanges.keys))
        try checkKeys(style["palette"] as? [String: Any] ?? [:], allowed: ["day", "night"])
        try checkKeys(style["titlebar"] as? [String: Any] ?? [:], allowed: ["style", "color", "text", "unread"])
        for case let presentation as [String: Any] in (style["presentations"] as? [String: Any] ?? [:]).values {
            try checkKeys(presentation, allowed: LoomSkinStyle.Presentation.keys)
        }
    }

    static func refusedInUserLayers(_ contract: String) -> Bool {
        LoomSkinContracts.named(contract)?.protected == true
    }

    static func compile(_ data: Data, build: Int, checking: Bool) throws -> LoomSkinPackage {
        guard LoomPlatform.allows(.user) else { throw LoomCompilation.Failure(message: "Expected a source skin package") }
        let inputs = try layers(data)
        var parsed: [(source: SkinSource, object: [String: Any], official: Bool)] = []
        for layer in inputs {
            let (source, object) = try parse(layer.bytes)
            if let parent = parsed.last {
                guard source.manifest.extends == parent.source.manifest.id else {
                    throw LoomCompilation.Failure(message: "\(source.manifest.id) must name \(parent.source.manifest.id) in manifest.extends")
                }
            } else if let missing = source.manifest.extends {
                guard LoomScreenResolver.isValidScreenId(missing) else { throw LoomCompilation.Failure(message: "Invalid parent skin id") }
                throw LoomCompilation.Failure(message: LoomSkinPackage.needsParent + missing)
            }
            guard !parsed.contains(where: { $0.source.manifest.id == source.manifest.id }) else {
                throw LoomCompilation.Failure(message: "The extends chain repeats \(source.manifest.id)")
            }
            parsed.append((source, object, layer.official))
        }
        guard let input = parsed.last?.source else { throw LoomCompilation.Failure(message: "Expected a source skin package") }
        var styleObject: [String: Any] = [:]
        var themeObject: [String: Any] = [:]
        var screens = [String: String]()
        var replacements = [String: String]()
        var slots = [String: String]()
        var assets = [String: LoomSkinAsset]()
        for layer in parsed {
            styleObject = LoomSkinCascade.merge(styleObject, layer.object["style"] as? [String: Any] ?? [:])
            themeObject = LoomSkinCascade.merge(themeObject, layer.object["theme"] as? [String: Any] ?? [:])
            screens.merge(layer.source.screens ?? [:]) { $1 }
            replacements.merge(layer.source.replacements ?? [:]) { $1 }
            slots.merge(layer.source.slots ?? [:]) { $1 }
            assets.merge(layer.source.assets ?? [:]) { $1 }
            for (id, text) in (layer.source.screens ?? [:]).merging(layer.source.replacements ?? [:], uniquingKeysWith: { $1 }).merging(layer.source.components ?? [:], uniquingKeysWith: { $1 }) {
                guard LoomScreenResolver.isValidScreenId(id), !id.lowercased().hasSuffix(".loomb"), text.utf8.count <= 128 << 10,
                      !text.utf8.contains(0), !text.utf8.starts(with: Document.magic) else {
                    throw LoomCompilation.Failure(message: "Use at most 32 screens and \(LoomSkinPackage.maxComponents) components, 128 KiB per source. Slots must point to added screens. Remove binary input or duplicate ids.")
                }
            }
            let componentLimit = layer.official ? LoomSkinPackage.maxOfficialComponents : LoomSkinPackage.maxComponents
            guard (layer.source.components ?? [:]).keys.filter({ layer.official || !Self.refusedInUserLayers($0) }).count <= componentLimit else {
                throw LoomCompilation.Failure(message: "Use at most \(componentLimit) components per package.")
            }
        }
        if styleObject["chatListButtons"] as? String == "sidebar" {
            var tokens = styleObject["tokens"] as? [String: Any] ?? [:]
            if tokens["chatListBarHeight"] == nil { tokens["chatListBarHeight"] = 59 }
            styleObject["tokens"] = tokens
        }
        let style = styleObject.isEmpty ? nil : try JSONDecoder().decode(LoomSkinStyle.self, from: JSONSerialization.data(withJSONObject: styleObject))
        let theme = themeObject.isEmpty ? nil : try JSONDecoder().decode(LoomSkinTheme.self, from: JSONSerialization.data(withJSONObject: themeObject))
        guard screens.count + replacements.count <= 32, Set(screens.keys).isDisjoint(with: replacements.keys),
              slots.values.allSatisfy({ screens[$0] != nil }) else {
            throw LoomCompilation.Failure(message: "Use at most 32 screens and \(LoomSkinPackage.maxComponents) components, 128 KiB per source. Slots must point to added screens. Remove binary input or duplicate ids.")
        }
        var failures = [String: String]()
        var icons: Data?
        func result(_ overrides: [String: Data], _ added: [String: Data], _ composition: LoomSkinComposition?) -> LoomSkinPackage {
            let prelude = composition.flatMap { $0.prelude == LoomPrelude.telegram ? nil : $0.prelude }
            return LoomSkinPackage(manifest: input.manifest, style: style, assets: assets, slots: slots, prelude: prelude,
                                   protectedPrelude: composition?.protectedPrelude, replacements: overrides, screens: added, failures: failures,
                                   chain: parsed.map { $0.source.manifest.id }, theme: theme, implementations: composition?.implementations, icons: icons,
                                   probes: composition?.probes)
        }
        func contractLimit(_ official: Bool) -> Int { official ? LoomSkinPackage.maxOfficialComponents : LoomSkinPackage.maxContracts }
        for layer in parsed {
            let refused = layer.official ? 0 : layer.source.manifest.contracts.keys.filter(Self.refusedInUserLayers).count
            try result([:], [:], nil).validate(build: build, manifest: layer.source.manifest, contractLimit: contractLimit(layer.official) + refused)
        }
        let packageLimit = contractLimit(parsed.contains { $0.official })
        try result([:], [:], nil).validate(build: build, contractLimit: packageLimit)
        do {
            let compiled = try LoomSkinIcons.compile(parsed.map { LoomSkinIcons.Layer(id: $0.source.manifest.id, official: $0.official, icons: $0.source.icons ?? [:]) })
            icons = compiled.table.map { Data($0) }
            for (key, reason) in compiled.failures { failures[key] = LoomCompilerXPCInterface.boundedDiagnostic(reason) }
        } catch {
            throw LoomCompilation.Failure(message: String(describing: error))
        }
        let base = LoomPrelude.styled(tokens: style?.tokens ?? [:])
        let officialChain = parsed.allSatisfy { $0.official }
        let protectedBase = officialChain ? base : LoomPrelude.telegram
        let composition = try LoomCompileSession.composeSkin(parsed.map {
            LoomSkinLayer(id: $0.source.manifest.id, official: $0.official, components: $0.source.components ?? [:], versions: $0.source.manifest.contracts)
        }, prelude: base, checking: checking)
        for (key, reason) in composition.failures { failures[key] = LoomCompilerXPCInterface.boundedDiagnostic(reason) }
        for contract in input.manifest.contracts.keys where LoomSkinContracts.named(contract) == nil {
            failures["component." + contract] = "This app has no contract \(contract.prefix(64)); the component is skipped."
        }
        let text = composition.prelude
        let overlayLimit = parsed.reduce(0) { $0 + ($1.official ? LoomSkinPackage.maxOfficialOverlayBytes : LoomSkinPackage.maxOverlayBytes) }
        let overlay = text.utf8.count - base.utf8.count
        let protectedOverlay = composition.protectedPrelude.map { $0.utf8.count - protectedBase.utf8.count } ?? 0
        guard overlay <= overlayLimit, protectedOverlay <= overlayLimit, text.utf8.count <= LoomCompilerXPCInterface.maximumPreludeBytes,
              (composition.protectedPrelude?.utf8.count ?? 0) <= LoomCompilerXPCInterface.maximumPreludeBytes else {
            throw LoomCompilation.Failure(message: "Skin prelude too large")
        }
        let prepared = try LoomCompiler.PreparedPrelude(text)
        let libraries = LoomLibraries([LoomTelegramLibraries.library("skin")])
        var size = 0
        func compile(_ files: [String: String], replacing: Bool) throws -> [String: Data] {
            var compiled = [String: Data]()
            for (id, source) in files {
                do {
                    guard !LoomSkinPolicy.isProtected(id) else { throw LoomCompilation.Failure(message: "Protected screen. Remove this target and choose an unlocked id.") }
                    let document = try LoomCompiler.compile(source, prelude: prepared, libraries: replacing ? LoomLibraries() : libraries, trust: .user)
                    guard LoomSkinPackage.permits(document, replacing: replacing) else { throw LoomCompilation.Failure(message: "Use only passive layout or import skin for an added screen. Remove inputs, host events, app libraries and unsupported media.") }
                    let bytes = document.encoded()
                    guard bytes.count <= 512 << 10 else { throw LoomCompilation.Failure(message: "Skin screen too large") }
                    size += bytes.count
                    compiled[id] = bytes
                } catch {
                    failures[id] = LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error))
                }
                guard size <= 3 << 20 else { throw LoomCompilation.Failure(message: "Skin documents too large") }
            }
            return compiled
        }
        let overrides = try compile(replacements, replacing: true)
        let added = try compile(screens, replacing: false)
        let package = result(overrides, added, composition)
        try package.validate(build: build, contractLimit: packageLimit)
        return package
    }
}

private extension SkinSource {
    static func checkKeys(_ object: [String: Any], allowed: Set<String>) throws {
        if let key = object.keys.first(where: { !allowed.contains($0) }) {
            throw LoomCompilation.Failure(message: "Remove unknown style field \(key). See loom_docs telegram-skins.")
        }
    }

    static func edit(_ data: Data, fields: [String: String]) throws -> Data {
        if fields["layout"] == "folder" {
            guard let files = try? JSONDecoder().decode([String: String].self, from: data) else {
                throw LoomCompilation.Failure(message: "Supply the skin folder files by relative path.")
            }
            return try bounded(LoomSkinFolder.data(LoomSkinFolder.package(files)))
        }
        if fields["export"] == "folder" {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw LoomCompilation.Failure(message: "Supply a source-only .tgskin object.")
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return try bounded(encoder.encode(LoomSkinFolder.files(object)))
        }
        var root: [String: Any]
        if data.isEmpty, let id = fields["skin"], fields["brief"] != nil || fields["template"] != nil {
            var manifest: [String: Any] = ["id": id, "name": fields["title"] ?? id, "author": "Local", "platform": LoomSkinContracts.platform,
                                           "version": "1.0.0", "minimumBuild": 0, "maximumBuild": 99999999,
                                           "minimumLoom": Document.formatVersion, "maximumLoom": Document.formatVersion]
            if let parent = fields["template"], parent != "empty" {
                guard LoomScreenResolver.isValidScreenId(parent), parent != id else {
                    throw LoomCompilation.Failure(message: "Use empty or an official skin id such as desktop-base as the template.")
                }
                manifest["extends"] = parent
            }
            root = ["formatVersion": LoomSkinPackage.formatVersion, "manifest": manifest]
            if let brief = fields["brief"] { root["style"] = starter(brief) }
        } else {
            guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw LoomCompilation.Failure(message: "Supply a source-only .tgskin object.")
            }
            if let title = fields["title"], let id = fields["skin"], var manifest = object["manifest"] as? [String: Any] {
                manifest["id"] = id
                manifest["name"] = title
                object["manifest"] = manifest
            }
            if let style = fields["style"] {
                guard let patch = try JSONSerialization.jsonObject(with: Data(style.utf8)) as? [String: Any] else {
                    throw LoomCompilation.Failure(message: "Supply a style object with tokens, day or night.")
                }
                var current = object["style"] as? [String: Any] ?? [:]
                for (key, value) in patch {
                    if let updates = value as? [String: Any] {
                        var section = current[key] as? [String: Any] ?? [:]
                        for (name, item) in updates {
                            if key == "palette" || key == "menu", let colors = item as? [String: Any] {
                                var theme = section[name] as? [String: Any] ?? [:]
                                for (color, entry) in colors { theme[color] = entry is NSNull ? nil : entry }
                                section[name] = theme
                            } else {
                                section[name] = item is NSNull ? nil : item
                            }
                        }
                        current[key] = section
                    } else { current[key] = value is NSNull ? nil : value }
                }
                object["style"] = current
            }
            if let theme = fields["theme"] {
                guard let patch = try JSONSerialization.jsonObject(with: Data(theme.utf8)) as? [String: Any],
                      Set(patch.keys).isSubset(of: ["icons"]) else {
                    throw LoomCompilation.Failure(message: "Supply a theme object with icons: {icon key: palette role}.")
                }
                var current = object["theme"] as? [String: Any] ?? [:]
                if let icons = patch["icons"] as? [String: Any] {
                    var roles = current["icons"] as? [String: Any] ?? [:]
                    for (icon, role) in icons { roles[icon] = role is NSNull ? nil : role }
                    current["icons"] = roles.isEmpty ? nil : roles
                } else if patch["icons"] is NSNull {
                    current["icons"] = nil
                }
                object["theme"] = current.isEmpty ? nil : current
            }
            if fields["style"] == nil, fields["theme"] == nil, let source = fields["source"], let name = fields["component"] ?? fields["screen"] {
                let group = fields["component"] == nil ? "screens" : "components"
                var entries = object[group] as? [String: String] ?? [:]
                entries[name] = source.isEmpty ? nil : source
                object[group] = entries
                if group == "components", let contract = LoomSkinContracts.named(name), var manifest = object["manifest"] as? [String: Any] {
                    var versions = manifest["contracts"] as? [String: Any] ?? [:]
                    versions[name] = source.isEmpty ? nil : contract.version
                    manifest["contracts"] = versions.isEmpty ? nil : versions
                    object["manifest"] = manifest
                }
                if group == "screens" {
                    var slots = object["slots"] as? [String: String] ?? [:]
                    if source.isEmpty { slots = slots.filter { $0.value != name } }
                    else if let slot = fields["slot"] { slots[slot] = name }
                    object["slots"] = slots
                }
            }
            root = object
        }
        if root["formatVersion"] == nil { root["formatVersion"] = LoomSkinPackage.formatVersion }
        return try bounded(JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]))
    }

    static func bounded(_ result: Data) throws -> Data {
        guard result.count <= LoomSkinPackage.maxInput else { throw LoomCompilation.Failure(message: "Reduce the package to 2 MiB.") }
        return result
    }

    static func starter(_ brief: String) -> [String: Any] {
        let words = brief.lowercased()
        func mentions(_ terms: String...) -> Bool { terms.contains { words.contains($0) } }
        let compact = mentions("compact", "desktop", "dense", "компакт", "плотн")
        let airy = mentions("airy", "rounded", "spacious", "воздуш", "скругл")
        let contrast = mentions("contrast", "контраст")
        let hue = mentions("violet", "purple", "фиолет") ? ["#7347BE", "#C3A4FF"] :
            mentions("green", "mint", "зел", "мятн") ? ["#08795D", "#63D8AF"] : ["#1976B2", "#65B8F1"]
        var style: [String: Any] = [
            "tokens": ["density": compact ? 90 : airy ? 115 : 100, "cardCornerRadius": airy ? 24 : compact ? 8 : 16,
                       "fontSize": contrast ? 15 : 13, "rowFontSize": contrast ? 16 : 14, "chatRowHeight": compact ? 56 : airy ? 78 : 70],
            "day": ["accent": hue[0]], "night": ["accent": hue[1]],
            "motion": ["duration": compact ? 200 : 250, "curve": compact ? "desktop" : "easeOut"] as [String: Any]
        ]
        if compact { style["glass"] = "flat" }
        if contrast {
            style["day"] = ["background": "#F1F3F5", "card": "#FFFFFF", "text": "#000000", "secondary": "#303941", "accent": "#004893", "accentText": "#FFFFFF"]
            style["night"] = ["background": "#000000", "card": "#101215", "text": "#FFFFFF", "secondary": "#DBE2E8", "accent": "#8ED7FF", "accentText": "#000000"]
        }
        return style
    }
}
