import Foundation
import LoomCompiler
import LoomCore
import SwiftSignalKit

final class ClientSkins {
    static let allPlatforms = ["macos", "ios", "android", "linux", "windows", "web"]
    static let allPlatformSet: Set<String> = Set(allPlatforms)
    static let formFactors = ["desktop", "mobile"]
    static let targetSet: Set<String> = Set(allPlatforms + formFactors)

    static var hostPlatform: String {
        #if os(macOS)
        return "macos"
        #elseif os(Linux)
        return "linux"
        #elseif os(Windows)
        return "windows"
        #else
        return "web"
        #endif
    }

    static func formFactor(for platform: String) -> String {
        platform == "ios" || platform == "android" ? "mobile" : "desktop"
    }

    static func precedence(platform: String, formFactor: String? = nil) -> [String] {
        let factor = formFactor ?? Self.formFactor(for: platform)
        return factor == platform ? [platform] : [factor, platform]
    }

    struct RawPackage {
        let id: String
        let name: String
        let author: String
        let version: String
        let platforms: [String]
        let extends: String?
        let abstract: Bool
        let official: Bool
        let object: [String: Any]

        func supports(_ platform: String) -> Bool { platforms.contains(platform) }
    }

    struct ResolvedSkin {
        let id: String
        let name: String
        let author: String
        let version: String
        let official: Bool
        let platforms: [String]
        let chain: [String]
        let style: [String: Any]
        let theme: [String: Any]
        let layers: [(id: String, components: [String: String])]
        let icons: [String: String]
        let screens: [String: String]
        let slots: [String: String]
        let preview: Value
        let featured: [Value]
        let settingsOrder: [String]?
    }

    let platform: String
    let formFactor: String
    private let assets: URL
    private let root: URL
    private var packages: [String: RawPackage]
    private(set) var items: [ResolvedSkin] = []
    private(set) var selected: String = "builtin"
    private(set) var active: ResolvedSkin?
    private(set) var preludeURL: URL?
    private(set) var themeURL: URL?
    private(set) var iconsURL: URL?
    private(set) var drawerURL: URL?
    private var refused: (id: String, message: String)?
    let catalog = ValuePromise<Value>(ignoreRepeated: false)
    var onChange: (() -> Void)?

    init(assets: URL, root: URL, explicit: String? = nil, platform: String = ClientSkins.hostPlatform, formFactor: String? = nil) {
        self.assets = assets
        self.root = root
        self.platform = platform
        self.formFactor = formFactor ?? Self.formFactor(for: platform)
        packages = Self.loadAll(assets: assets, root: root)
        reloadItems()
        let saved = explicit ?? Self.readSelected(in: root)
        if let saved, saved != "builtin", items.contains(where: { $0.id == saved }) {
            apply(saved, notify: false)
        } else {
            publish()
        }
    }

    private func reloadItems() {
        items = packages.values
            .filter { !$0.abstract && $0.supports(self.platform) }
            .sorted { ($0.official ? 0 : 1, $0.id) < ($1.official ? 0 : 1, $1.id) }
            .compactMap { try? Self.resolve($0.id, in: packages, platform: self.platform, formFactor: self.formFactor) }
    }

    func choose(_ id: String) {
        apply(id, notify: true)
    }

    func importPackage(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let parsed = try Self.parse(data: data, official: false)
            guard parsed.supports(platform) else {
                refused = (parsed.id, "Incompatible skin. It is made for \(parsed.platforms.joined(separator: ", ")); this app is \(platform).")
                publish()
                return
            }
            guard packages[parsed.id]?.official != true else {
                refused = (parsed.id, "Cannot overwrite official skin \(parsed.id).")
                publish()
                return
            }
            let dir = root.appendingPathComponent("skins", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(parsed.id + ".tgskin"), options: .atomic)
            packages = Self.loadAll(assets: assets, root: root)
            reloadItems()
            apply(parsed.id, notify: true)
        } catch {
            refused = (url.deletingPathExtension().lastPathComponent, "\(error)")
            publish()
        }
    }

    func deleteSkin(_ id: String) {
        guard packages[id]?.official == false else { return }
        let file = root.appendingPathComponent("skins/\(id).tgskin")
        try? FileManager.default.removeItem(at: file)
        packages = Self.loadAll(assets: assets, root: root)
        reloadItems()
        if selected == id {
            apply("builtin", notify: true)
        } else {
            publish()
        }
    }

    var hidesTabBar: Bool {
        active?.style["tabBar"] as? String == "hidden"
    }

    var hasDrawer: Bool {
        drawerURL != nil
    }

    var drawerWidth: Int {
        (active?.style["tokens"] as? [String: Int])?["drawerWidth"] ?? 280
    }

    var sidebarWidth: Int {
        active?.style["sidebarWidth"] as? Int ?? 300
    }

    var settingsLayerWidth: Int? {
        guard let presentations = active?.style["presentations"] as? [String: Any] else { return nil }
        let raw = presentations["settings.root"] ?? presentations["*"]
        if let kind = raw as? String, kind == "layer" || kind == "modal" { return 392 }
        if let dict = raw as? [String: Any], let kind = dict["kind"] as? String, kind == "layer" || kind == "modal" {
            return dict["width"] as? Int ?? 392
        }
        return nil
    }

    var chatBackground: String? {
        guard let style = active?.style else { return nil }
        func pick(_ side: String) -> String? {
            if let wall = (style["wallpaper"] as? [String: Any])?[side] as? [String: Any],
               let colors = wall["colors"] as? [String], let first = colors.first, Self.isHexColor(first) {
                return String(first.prefix(7))
            }
            if let palette = (style["palette"] as? [String: Any])?[side] as? [String: String],
               let bg = palette["chatBackground"], Self.isHexColor(bg) {
                return String(bg.prefix(7))
            }
            return nil
        }
        guard let day = pick("day") ?? pick("night"), let night = pick("night") ?? pick("day") else { return nil }
        return "\(day)|\(night)"
    }

    var settingsInfo: Value {
        guard let active else { return [:] }
        var fields: [String: Value] = [:]
        if let order = active.settingsOrder {
            fields["order"] = .list(order.map(Value.string))
        }
        return .record(LoomRecord(fields))
    }

    private func apply(_ id: String, notify: Bool) {
        refused = nil
        if id == "builtin" {
            selected = "builtin"
            active = nil
            preludeURL = nil
            themeURL = nil
            iconsURL = nil
            drawerURL = nil
            Screen.skinTheme = nil
            Screen.clearCompiledDocuments()
            Self.writeSelected("builtin", in: root)
            publish()
            if notify { onChange?() }
            return
        }
        guard let skin = items.first(where: { $0.id == id }) else {
            if let raw = packages[id], !raw.supports(platform) {
                refused = (id, "Incompatible skin. It is made for \(raw.platforms.joined(separator: ", ")); this app is \(platform).")
            } else {
                refused = (id, "Skin \(id) is unavailable for \(platform).")
            }
            publish()
            return
        }
        do {
            let built = try materialize(skin)
            selected = skin.id
            active = skin
            preludeURL = built.prelude
            themeURL = built.theme
            iconsURL = built.icons
            drawerURL = built.drawer
            Screen.skinTheme = built.theme
            Screen.clearCompiledDocuments()
            Self.writeSelected(skin.id, in: root)
            publish()
            if notify { onChange?() }
        } catch {
            refused = (id, "\(error)")
            publish()
        }
    }

    private func publish() {
        let entries: [Value] = items.map { skin in
            [
                "id": .string(skin.id),
                "name": .string(skin.name),
                "author": .string(skin.author),
                "version": .string(skin.version),
                "official": .bool(skin.official),
                "preview": skin.preview,
            ]
        }
        let refusedValue: Value = refused.map { ["id": .string($0.id), "message": .string($0.message)] } ?? .null
        let featured = active?.featured ?? []
        catalog.set([
            "selected": .string(selected),
            "items": .list(entries),
            "featured": .list(featured),
            "busy": false,
            "refused": refusedValue,
            "skipped": 0,
        ])
    }

    private static func readSelected(in root: URL) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent("skin.txt"), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func writeSelected(_ id: String, in root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? (id + "\n").write(to: root.appendingPathComponent("skin.txt"), atomically: true, encoding: .utf8)
    }

    private static func loadAll(assets: URL, root: URL) -> [String: RawPackage] {
        var found = [String: RawPackage]()
        for (folder, official) in [(assets.appendingPathComponent("skins"), true), (root.appendingPathComponent("skins"), false)] {
            let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "tgskin" {
                guard let parsed = try? parse(file, official: official) else { continue }
                if found[parsed.id] == nil || !found[parsed.id]!.official {
                    found[parsed.id] = parsed
                }
            }
        }
        return found
    }

    static func parse(_ file: URL, official: Bool) throws -> RawPackage {
        let data = try Data(contentsOf: file)
        return try parse(data: data, official: official)
    }

    static func parse(data: Data, official: Bool) throws -> RawPackage {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let manifest = object["manifest"] as? [String: Any],
              let id = manifest["id"] as? String,
              let name = manifest["name"] as? String,
              let author = manifest["author"] as? String else {
            throw Failure("Invalid skin package")
        }
        let version: String
        if let text = manifest["version"] as? String { version = text }
        else if let number = manifest["version"] as? Int { version = "\(number).0.0" }
        else { version = "1.0.0" }
        let platforms: [String]
        if let list = manifest["platforms"] as? [String] {
            guard !list.isEmpty, Set(list).count == list.count, list.allSatisfy({ allPlatformSet.contains($0) }) else {
                throw Failure("Invalid platforms in \(id)")
            }
            platforms = list
        } else {
            let single = manifest["platform"] as? String ?? "macos"
            if single == "any" {
                platforms = allPlatforms
            } else {
                guard allPlatformSet.contains(single) else { throw Failure("Invalid platform \(single) in \(id)") }
                platforms = [single]
            }
        }
        try validateVariantSignatures(object)
        return RawPackage(
            id: id,
            name: name,
            author: author,
            version: version,
            platforms: platforms,
            extends: manifest["extends"] as? String,
            abstract: manifest["abstract"] as? Bool ?? false,
            official: official,
            object: object
        )
    }

    static func componentSignature(_ source: String) -> String? {
        var stripped = ""
        var index = source.startIndex
        let end = source.endIndex
        var inString = false
        var depth = 0
        while index < end {
            let ch = source[index]
            let next = source.index(after: index)
            if !inString, ch == "/", next < end, source[next] == "/" {
                index = next
                while index < end, source[index] != "\n" { index = source.index(after: index) }
                continue
            }
            if !inString, ch == "/", next < end, source[next] == "*" {
                index = source.index(after: next)
                while index < end {
                    let c = source[index]
                    let n = source.index(after: index)
                    if c == "*", n < end, source[n] == "/" {
                        index = source.index(after: n)
                        break
                    }
                    index = n
                }
                continue
            }
            if ch == "\"" {
                inString.toggle()
                stripped.append(ch)
                index = next
                continue
            }
            if inString {
                stripped.append(ch)
                if ch == "\\", next < end {
                    stripped.append(source[next])
                    index = source.index(after: next)
                } else {
                    index = next
                }
                continue
            }
            if ch == "(" || ch == "[" { depth += 1 }
            else if ch == ")" || ch == "]" { depth -= 1 }
            else if ch == "{", depth == 0 {
                return stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            stripped.append(ch)
            index = next
        }
        return nil
    }

    private static func validateVariantSignatures(_ object: [String: Any]) throws {
        guard let variants = object["variants"] as? [String: [String: Any]], !variants.isEmpty else { return }
        for target in variants.keys where !targetSet.contains(target) {
            throw Failure("Unknown platform variant \(target)")
        }
        var seen = [String: (String, String)]()
        func check(_ components: [String: String], target: String) throws {
            for (name, source) in components {
                guard let sig = componentSignature(source) else { throw Failure("Missing header for \(name) in \(target)") }
                if let existing = seen[name], existing.1 != sig {
                    throw Failure("Contract \(name) signature differs between \(existing.0) and \(target)")
                }
                seen[name] = (target, sig)
            }
        }
        try check(object["components"] as? [String: String] ?? [:], target: "base")
        for target in variants.keys.sorted() {
            try check(variants[target]?["components"] as? [String: String] ?? [:], target: target)
        }
    }

    static func merge(_ base: [String: Any], _ child: [String: Any], depth: Int = 0) -> [String: Any] {
        var result = base
        for (key, value) in child {
            if value is NSNull {
                result[key] = nil
            } else if depth < 3, let nested = value as? [String: Any], let current = result[key] as? [String: Any] {
                result[key] = merge(current, nested, depth: depth + 1)
            } else {
                result[key] = value
            }
        }
        return result
    }

    static func resolve(_ id: String, in packages: [String: RawPackage], platform: String, formFactor: String? = nil) throws -> ResolvedSkin {
        var layers = [RawPackage]()
        var current: String? = id
        while let name = current {
            guard layers.count < 4, !layers.contains(where: { $0.id == name }), let item = packages[name] else {
                throw Failure("Invalid skin chain for \(id)")
            }
            guard item.supports(platform) else {
                throw Failure("Skin \(name) does not support \(platform)")
            }
            layers.insert(item, at: 0)
            current = item.extends
        }
        guard let leaf = layers.last else { throw Failure("Missing skin \(id)") }
        let order = precedence(platform: platform, formFactor: formFactor)
        var style = [String: Any]()
        var theme = [String: Any]()
        var resolvedLayers = [(id: String, components: [String: String])]()
        var icons = [String: String]()
        var screens = [String: String]()
        var slots = [String: String]()
        for layer in layers {
            let variants = layer.object["variants"] as? [String: [String: Any]] ?? [:]
            style = merge(style, layer.object["style"] as? [String: Any] ?? [:])
            theme = merge(theme, layer.object["theme"] as? [String: Any] ?? [:])
            var layerComponents = layer.object["components"] as? [String: String] ?? [:]
            for (name, svg) in layer.object["icons"] as? [String: String] ?? [:] { icons[name] = svg }
            for (name, src) in layer.object["screens"] as? [String: String] ?? [:] { screens[name] = src }
            for (slot, target) in layer.object["slots"] as? [String: String] ?? [:] { slots[slot] = target }
            for target in order {
                guard let variant = variants[target] else { continue }
                style = merge(style, variant["style"] as? [String: Any] ?? [:])
                theme = merge(theme, variant["theme"] as? [String: Any] ?? [:])
                for (name, source) in variant["components"] as? [String: String] ?? [:] { layerComponents[name] = source }
                for (name, svg) in variant["icons"] as? [String: String] ?? [:] { icons[name] = svg }
                for (slot, targetName) in variant["slots"] as? [String: String] ?? [:] { slots[slot] = targetName }
            }
            resolvedLayers.append((layer.id, layerComponents))
        }
        let preview = makePreview(style)
        let featured = makeFeatured(id: leaf.id, style: style)
        let settingsOrder = style["settingsOrder"] as? [String]
        return ResolvedSkin(
            id: leaf.id,
            name: leaf.name,
            author: leaf.author,
            version: leaf.version,
            official: leaf.official,
            platforms: leaf.platforms,
            chain: layers.map(\.id),
            style: style,
            theme: theme,
            layers: resolvedLayers,
            icons: icons,
            screens: screens,
            slots: slots,
            preview: preview,
            featured: featured,
            settingsOrder: settingsOrder
        )
    }

    private static func isHexColor(_ text: String) -> Bool {
        let digits = text.utf8.dropFirst()
        return text.utf8.first == UInt8(ascii: "#") && (digits.count == 6 || digits.count == 8)
            && digits.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    private static func makePreview(_ style: [String: Any]) -> Value {
        func pick(_ dict: [String: String]?, _ keys: [String]) -> Value {
            var fields = LoomRecord()
            for key in keys {
                if let value = dict?[key], isHexColor(value) { fields[key] = .string(value) }
            }
            return .record(fields)
        }
        func look(_ side: String) -> Value {
            let colors = style[side] as? [String: String]
            let palette = (style["palette"] as? [String: Any])?[side] as? [String: String]
            let wallpaper = (style["wallpaper"] as? [String: Any])?[side] as? [String: Any]
            let wallColors = (wallpaper?["colors"] as? [String] ?? []).filter(isHexColor).prefix(4).map(Value.string)
            let rotation = wallpaper?["rotation"] as? Int ?? 0
            return [
                "colors": pick(colors, ["background", "card", "accent", "separator", "secondary"]),
                "palette": pick(palette, ["bubbleBackground_incoming", "bubbleBackground_outgoing", "bubbleBorder_incoming", "bubbleBorder_outgoing", "chatBackground"]),
                "wallpaper": .list(wallColors),
                "rotation": .int(rotation),
            ]
        }
        let tokens = style["tokens"] as? [String: Int]
        return ["day": look("day"), "night": look("night"), "bubbleRadius": tokens?["bubbleRadius"].map(Value.int) ?? .null]
    }

    private static func makeFeatured(id: String, style: [String: Any]) -> [Value] {
        var result = [Value]()
        for (side, dark) in [("day", false), ("night", true)] {
            let loom = style[side] as? [String: String] ?? [:]
            let native = (style["palette"] as? [String: Any])?[side] as? [String: String] ?? [:]
            if !loom.isEmpty || !native.isEmpty {
                result.append(["id": .string("palette.\(id).\(side)"), "dark": .bool(dark)])
            }
        }
        return result
    }

    private static let nativeToLoom: [(String, String)] = [
        ("text", "text"), ("grayText", "secondary"), ("listGrayText", "listGray"), ("accent", "accent"),
        ("listBackground", "background"), ("background", "card"), ("border", "separator"), ("grayHighlight", "highlight"),
        ("grayBackground", "surface"), ("link", "link"), ("grayIcon", "grayIcon"), ("accentIcon", "accentIcon"),
        ("badge", "chatBadge"), ("badgeMuted", "chatBadgeMuted"), ("accentSelect", "listSelection"),
        ("redUI", "red"), ("greenUI", "green"),
    ]

    private func materialize(_ skin: ResolvedSkin) throws -> (prelude: URL, theme: URL, icons: URL?, drawer: URL?) {
        let basePrelude = assets.appendingPathComponent("prelude/prelude.loom")
        let baseThemes = assets.appendingPathComponent("theme/themes.json")
        let compiled = try Prelude.cached(basePrelude)
        var text = try compiled.text()
        if let tokens = skin.style["tokens"] as? [String: Int] {
            for (key, value) in tokens.sorted(by: { $0.key < $1.key }) {
                text = Self.replaceToken(key, value: value, in: text)
            }
        }
        if skin.layers.contains(where: { !$0.components.isEmpty }) {
            let pinnedLinuxOnly: Set<String> = ["SettingsGiftGlyph"]
            let renames = Self.componentRenames(assets.appendingPathComponent("prelude/contracts.json"))
            var composition = LoomPreludeComposition(text)
            var currentDefinitions = [String: String]()
            for layer in skin.layers {
                for name in layer.components.keys.sorted() {
                    guard let raw = layer.components[name] else { continue }
                    let declared = renames[name] ?? name
                    if pinnedLinuxOnly.contains(declared) { continue }
                    let renamed = declared == name ? raw : raw.replacingOccurrences(
                        of: #"^\s*component\s+"# + name + #"\b"#, with: "component " + declared, options: .regularExpression)
                    let resolved: String
                    if renamed.contains("BuiltIn()") {
                        guard let base = currentDefinitions[declared] ?? Self.extractComponent(declared, in: text),
                              let expanded = try? LoomComponentContracts.implementation(renamed, contract: base, base: base) else {
                            continue
                        }
                        resolved = expanded
                    } else {
                        resolved = renamed
                    }
                    composition = composition.appending(resolved, declaring: declared)
                    currentDefinitions[declared] = resolved
                }
            }
            text = composition.text
        }
        let cacheDir = root.appendingPathComponent("skin-cache/\(skin.id)-\(platform)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let preludeOut = cacheDir.appendingPathComponent("prelude.loom")
        try text.write(to: preludeOut, atomically: true, encoding: .utf8)
        let libsSrc = assets.appendingPathComponent("prelude/TelegramLibraries.json")
        let libsDst = cacheDir.appendingPathComponent("TelegramLibraries.json")
        if !manager.fileExists(atPath: libsDst.path) {
            try? manager.copyItem(at: libsSrc, to: libsDst)
        }
        let modsSrc = assets.appendingPathComponent("prelude/modules")
        let modsDst = cacheDir.appendingPathComponent("modules")
        if !manager.fileExists(atPath: modsDst.path), manager.fileExists(atPath: modsSrc.path) {
            try? manager.copyItem(at: modsSrc, to: modsDst)
        }
        let themeOut = cacheDir.appendingPathComponent("themes.json")
        var themes = try JSONSerialization.jsonObject(with: Data(contentsOf: baseThemes)) as? [String: Any] ?? [:]
        for name in ["Day", "Night", "Current"] {
            guard var entry = themes[name] as? [String: Any] else { continue }
            let dark = entry["isDark"] as? Bool ?? (name == "Night")
            let side = dark ? "night" : "day"
            var colors = entry["colors"] as? [String: String] ?? [:]
            if let native = (skin.style["palette"] as? [String: Any])?[side] as? [String: String] {
                for (key, color) in native where Self.isHexColor(color) {
                    colors["palette." + key] = color
                }
                for (src, dst) in Self.nativeToLoom {
                    if let color = native[src], Self.isHexColor(color) {
                        colors[dst] = String(color.prefix(7))
                    }
                }
            }
            if let loom = skin.style[side] as? [String: String] {
                for (key, color) in loom where Self.isHexColor(color) {
                    colors[key] = color
                }
            }
            entry["colors"] = colors
            if var fonts = entry["fonts"] as? [String: [Any]], let tokens = skin.style["tokens"] as? [String: Int] {
                for (fontKey, tokenKey) in [("body", "fontSize"), ("row", "rowFontSize")] {
                    if let size = tokens[tokenKey], var spec = fonts[fontKey], !spec.isEmpty {
                        spec[0] = size
                        fonts[fontKey] = spec
                    }
                }
                entry["fonts"] = fonts
            }
            themes[name] = entry
        }
        let themeBytes = try JSONSerialization.data(withJSONObject: themes, options: [.sortedKeys])
        try themeBytes.write(to: themeOut, options: .atomic)
        var iconsOut: URL?
        if !skin.icons.isEmpty {
            let baseIcons = assets.appendingPathComponent("icons")
            let dir = cacheDir.appendingPathComponent("icons", isDirectory: true)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            let baseFiles = (try? manager.contentsOfDirectory(at: baseIcons, includingPropertiesForKeys: nil)) ?? []
            for file in baseFiles where file.pathExtension == "svg" {
                let dst = dir.appendingPathComponent(file.lastPathComponent)
                if !manager.fileExists(atPath: dst.path) {
                    try? manager.copyItem(at: file, to: dst)
                }
            }
            var table = (try? JSONSerialization.jsonObject(with: Data(contentsOf: baseIcons.appendingPathComponent("icons.json")))) as? [String: Any] ?? [:]
            let roles = skin.theme["icons"] as? [String: String] ?? [:]
            for (name, svg) in skin.icons {
                let fileName = name + ".svg"
                try svg.write(to: dir.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
                var entry: [String: Any] = ["file": fileName]
                if let role = roles[name], let tint = Self.tintForRole(role) {
                    entry["tint"] = tint
                }
                table[name] = entry
                if !name.hasPrefix("icon.") {
                    table["icon." + name] = entry
                    if name.hasPrefix("settings") {
                        table["icon." + name + "Active"] = entry
                    }
                }
                for alias in Self.iconAliases[name] ?? [] {
                    table[alias] = entry
                }
            }
            table["symbol:plus:12:accentText"] = ["file": "Icon_Notification_Add.svg", "tint": "palette.accentText"]
            table["symbol:star.fill:14:accent"] = ["file": "Icon_Settings_Stars.svg", "tint": "palette.accent"]
            let tableBytes = try JSONSerialization.data(withJSONObject: table, options: [.sortedKeys])
            try tableBytes.write(to: dir.appendingPathComponent("icons.json"), options: .atomic)
            iconsOut = dir
        }
        var drawerOut: URL?
        if let slotScreen = skin.slots["chatList.leading"], let source = skin.screens[slotScreen] {
            let screensDir = cacheDir.appendingPathComponent("screens", isDirectory: true)
            try manager.createDirectory(at: screensDir, withIntermediateDirectories: true)
            let file = screensDir.appendingPathComponent(slotScreen + ".loom")
            try source.write(to: file, atomically: true, encoding: .utf8)
            drawerOut = file
        }
        return (preludeOut, themeOut, iconsOut, drawerOut)
    }

    private static let iconAliases: [String: [String]] = [
        "settingsSecurity": ["icon.settingsPrivacy", "icon.settingsPrivacyActive", "icon.settingsPassport", "icon.settingsPassportActive"],
        "settingsGift": ["icon.settingsGiftPremium"],
        "settingsStar": ["icon.settingsStars"],
        "drawer_profile": ["icon.settingsProfile"],
    ]

    private static func tintForRole(_ role: String) -> String? {
        switch role {
        case "darkGrayText", "grayIcon", "grayText", "listGrayText", "badgeMuted": return "palette.grayIcon"
        case "accent", "accentIcon", "badge", "link", "accentSelect": return "palette.accent"
        case "text": return "palette.text"
        case "redUI": return "palette.redUI"
        case "greenUI": return "palette.greenUI"
        case "underSelectedColor": return "palette.accentText"
        default: return nil
        }
    }

    private static func extractComponent(_ name: String, in text: String) -> String? {
        let needle = "component \(name)("
        guard let found = text.range(of: needle, options: .backwards) else { return nil }
        var index = found.lowerBound
        let end = text.endIndex
        var braceDepth = 0
        var opened = false
        var inString = false
        while index < end {
            let ch = text[index]
            let next = text.index(after: index)
            if ch == "\"" {
                inString.toggle()
            } else if inString, ch == "\\", next < end {
                index = text.index(after: next)
                continue
            } else if !inString {
                if ch == "{" {
                    braceDepth += 1
                    opened = true
                } else if ch == "}" {
                    braceDepth -= 1
                    if opened && braceDepth == 0 {
                        return String(text[found.lowerBound..<next])
                    }
                }
            }
            index = next
        }
        return nil
    }

    private static func componentRenames(_ file: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contracts = object["contracts"] as? [String: [String: Any]] else {
            return ["Button": "ActionButton"]
        }
        var map = [String: String]()
        for (name, entry) in contracts {
            if let target = entry["component"] as? String { map[name] = target }
        }
        return map
    }

    private static func replaceToken(_ key: String, value: Int, in text: String) -> String {
        let prefix = "let \(key) = "
        var lines = text.components(separatedBy: "\n")
        for index in lines.indices where lines[index].hasPrefix(prefix) {
            lines[index] = "\(prefix)\(value)"
            return lines.joined(separator: "\n")
        }
        return text
    }
}
