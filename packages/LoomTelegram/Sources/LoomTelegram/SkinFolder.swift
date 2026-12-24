import Foundation

public enum LoomSkinFolder {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        init(_ description: String) { self.description = description }
    }

    public static let parts = ["manifest.json", "theme.json", "style.json", "palette.json"]
    public static let single = "skin.json"
    public static let maximumFiles = 4096
    public static let maximumFolderBytes = 16 << 20
    static let paletteGroups: [(name: String, key: String?)] = [("loom", nil), ("native", "palette")]
    static let sides = ["day", "night"]
    private static let sourceGroups: [(kind: String, directory: String, suffix: String)] = [
        ("screens", "", ".loom"), ("replacements", "replacements", ".loom"), ("components", "components", ".loom"), ("icons", "icons", ".svg")
    ]
    static let manifestOrder = ["formatVersion", "id", "name", "author", "platform", "version", "extends", "abstract"]
    static let lineWidth = 120

    public static var contractVersions: [String: Int] { LoomSkinContracts.all.mapValues(\.version) }

    private static func matches(_ name: String, suffix: String) -> Bool {
        suffix == ".loom" ? LoomScreenExamples.isScreenSource(name) : name.hasSuffix(suffix)
    }

    static func isEntryName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    public static func isFolder(_ url: URL) -> Bool {
        ([single] + parts).contains { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    public static func read(_ folder: URL, limit: Int = 2 << 20) throws -> [String: String] {
        let manager = FileManager.default
        var files = [String: String]()
        var total = 0
        func add(_ url: URL, as path: String) throws {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
            total += values.fileSize ?? 0
            guard total <= limit, files.count < maximumFiles else { throw Failure("Reduce the skin folder to \(limit) bytes.") }
            guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw Failure("Save \(path) as UTF-8.") }
            files[path] = LoomTelegramResources.normalized(text)
        }
        for name in [single] + parts where manager.fileExists(atPath: folder.appendingPathComponent(name).path) {
            try add(folder.appendingPathComponent(name), as: name)
        }
        for group in sourceGroups {
            let directory = group.directory.isEmpty ? folder : folder.appendingPathComponent(group.directory)
            let entries = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where matches(url.lastPathComponent, suffix: group.suffix) {
                try add(url, as: group.directory.isEmpty ? url.lastPathComponent : group.directory + "/" + url.lastPathComponent)
            }
        }
        return files
    }

    static func object(_ text: String, _ name: String) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw Failure("Make \(name) a JSON object.")
        }
        return object
    }

    public static func package(_ files: [String: String], versions: [String: Int] = contractVersions) throws -> [String: Any] {
        var package: [String: Any]
        let split = files[single] == nil
        if let text = files[single] {
            guard !parts.contains(where: { files[$0] != nil }) else { throw Failure("Keep either \(single) or \(parts.joined(separator: ", ")).") }
            package = try object(text, single)
        } else if let text = files["manifest.json"] {
            var manifest = try object(text, "manifest.json")
            package = [:]
            if let format = manifest.removeValue(forKey: "formatVersion") { package["formatVersion"] = format }
            package["manifest"] = manifest
            if let text = files["theme.json"] {
                var theme = try object(text, "theme.json")
                if let slots = theme.removeValue(forKey: "slots") { package["slots"] = slots }
                if !theme.isEmpty { package["theme"] = theme }
            }
            if let text = files["style.json"] { package["style"] = try object(text, "style.json") }
            if let text = files["palette.json"] {
                var style = package["style"] as? [String: Any] ?? [:]
                for (group, value) in try object(text, "palette.json") {
                    guard let entry = paletteGroups.first(where: { $0.name == group }), let colors = value as? [String: Any] else {
                        throw Failure("Use the palette.json groups \(paletteGroups.map(\.name).joined(separator: ", ")).")
                    }
                    let key = entry.key
                    var target = key.map { style[$0] as? [String: Any] ?? [:] } ?? style
                    for (color, pair) in colors {
                        guard let pair = pair as? [String: Any], Set(pair.keys).isSubset(of: sides) else {
                            throw Failure("Give palette.json \(group).\(color) day and night values.")
                        }
                        for side in sides {
                            guard let value = pair[side] else { continue }
                            var colors = target[side] as? [String: Any] ?? [:]
                            colors[color] = value
                            target[side] = colors
                        }
                    }
                    if let key { style[key] = target } else { style = target }
                }
                package["style"] = style
            }
        } else {
            throw Failure("Add manifest.json.")
        }
        var components = [String]()
        for (path, text) in files {
            let pieces = path.components(separatedBy: "/")
            guard pieces.count <= 2, let name = pieces.last,
                  let group = sourceGroups.first(where: { $0.directory == (pieces.count == 1 ? "" : pieces[0]) }),
                  matches(name, suffix: group.suffix) else { continue }
            let stem = String(name.dropLast(group.suffix.count))
            var entries = package[group.kind] as? [String: Any] ?? [:]
            entries[stem] = text
            package[group.kind] = entries
            if group.kind == "components" { components.append(stem) }
        }
        if split, !components.isEmpty, var manifest = package["manifest"] as? [String: Any] {
            var contracts = [String: Any]()
            for name in components { if let version = versions[name] { contracts[name] = version } }
            for (name, version) in manifest["contracts"] as? [String: Any] ?? [:] { contracts[name] = version }
            if !contracts.isEmpty || manifest["contracts"] != nil {
                manifest["contracts"] = contracts
                package["manifest"] = manifest
            }
        }
        return package
    }

    public static func data(_ package: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: package, options: [.sortedKeys])
    }

    public static func files(_ package: [String: Any], versions: [String: Int] = contractVersions) throws -> [String: String] {
        var remaining = package
        var files = [String: String]()
        for group in sourceGroups {
            for (name, source) in remaining.removeValue(forKey: group.kind) as? [String: Any] ?? [:] {
                guard let source = source as? String, isEntryName(name) else {
                    throw Failure("Rename \(group.kind) entry \(name) to letters, digits, dots, dashes or underscores.")
                }
                files[(group.directory.isEmpty ? "" : group.directory + "/") + name + group.suffix] = source
            }
        }
        var expected = package
        for kind in sourceGroups.map(\.kind) where (expected[kind] as? [String: Any])?.isEmpty == true { expected[kind] = nil }
        if let split = try? splitParts(remaining, components: files, versions: versions) {
            let candidate = files.merging(split) { _, part in part }
            if let packed = try? LoomSkinFolder.package(candidate, versions: versions), NSDictionary(dictionary: packed).isEqual(to: expected) {
                return candidate
            }
        }
        files[single] = dump(remaining) + "\n"
        return files
    }

    static func splitParts(_ package: [String: Any], components: [String: String], versions: [String: Int]) throws -> [String: String] {
        let known: Set<String> = ["formatVersion", "manifest", "theme", "slots", "style"]
        guard Set(package.keys).isSubset(of: known), var manifest = package["manifest"] as? [String: Any] else {
            throw Failure("Keep the package in \(single).")
        }
        let names = components.keys.filter { $0.hasPrefix("components/") }.map { String($0.dropFirst("components/".count).dropLast(5)) }
        let contracts = manifest.removeValue(forKey: "contracts") as? [String: Any] ?? [:]
        let pinned = contracts.filter { !names.contains($0.key) || versions[$0.key] != ($0.value as? Int) }
        if !pinned.isEmpty { manifest["contracts"] = pinned }
        if let format = package["formatVersion"] { manifest["formatVersion"] = format }
        var style = package["style"] as? [String: Any] ?? [:]
        var palette = [String: Any]()
        for group in paletteGroups {
            var source = group.key.map { style[$0] as? [String: Any] ?? [:] } ?? style
            var colors = [String: [String: Any]]()
            for side in sides {
                for (color, value) in source.removeValue(forKey: side) as? [String: Any] ?? [:] { colors[color, default: [:]][side] = value }
            }
            if let key = group.key {
                if style[key] != nil { style[key] = source.isEmpty ? nil : source }
            } else {
                style = source
            }
            if !colors.isEmpty { palette[group.name] = colors }
        }
        var theme = package["theme"] as? [String: Any] ?? [:]
        if let slots = package["slots"] { theme["slots"] = slots }
        var result = ["manifest.json": dump(manifest, order: manifestOrder) + "\n"]
        for (name, value) in [("theme.json", theme), ("style.json", style), ("palette.json", palette)] where !value.isEmpty {
            result[name] = dump(value) + "\n"
        }
        return result
    }

    static func scalar(_ value: Any) -> String {
        var options: JSONSerialization.WritingOptions = []
        if #available(macOS 10.15, *) { options.insert(.withoutEscapingSlashes) }
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: options),
              let text = String(data: data, encoding: .utf8), text.count >= 2 else { return "null" }
        return String(text.dropFirst().dropLast())
    }

    static func dump(_ value: Any, level: Int = 0, prefix: Int = 0, order: [String] = []) -> String {
        func keys(_ object: [String: Any]) -> [String] {
            order.filter { object[$0] != nil } + object.keys.filter { !order.contains($0) }.sorted()
        }
        let entries: [(label: String, value: Any)]
        let open: String
        let close: String
        if let object = value as? [String: Any] {
            entries = keys(object).map { (scalar($0) + ": ", object[$0] ?? NSNull()) }
            (open, close) = ("{", "}")
        } else if let list = value as? [Any] {
            entries = list.map { ("", $0) }
            (open, close) = ("[", "]")
        } else {
            return scalar(value)
        }
        guard !entries.isEmpty else { return open + close }
        if !entries.contains(where: { $0.value is [String: Any] || $0.value is [Any] }) {
            let inline = open + entries.map { $0.label + scalar($0.value) }.joined(separator: ", ") + close
            if 2 * level + prefix + inline.count <= lineWidth { return inline }
        }
        let pad = String(repeating: "  ", count: level)
        let items = entries.map { pad + "  " + $0.label + dump($0.value, level: level + 1, prefix: $0.label.count) }
        return open + "\n" + items.joined(separator: ",\n") + "\n" + pad + close
    }
}
