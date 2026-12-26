import Foundation
import LoomAssetWire
import LoomAudioPayload
import LoomModelPayload
import PlatformServices

package final class DraftStore {
    static let maxFileBytes = 128 * 1024
    package static let maxAssetBytes = max(2 * 1024 * 1024, Int(ModelPreviewLimits.plugin.maxFileSize), LoomAudioLimits.plugin.maxFileBytes)
    static let maxFiles = 192
    static let maxTotalBytes = LoomAssetArchivePayload.maximumInputBytes
    static let maxDrafts = 32

    package let root: URL
    package var linked: [String: URL] = [:]

    package init(root: URL) {
        self.root = root
    }

    package func isLinked(_ id: String) -> Bool {
        linked[id] != nil
    }

    package static func validPluginID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "assistant" else { return false }
        return identifier(String(parts[1]))
    }

    package static func identifier(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard (1...48).contains(bytes.count), let first = bytes.first, (97...122).contains(first) else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    private static let cyrillicMap: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh",
        "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o",
        "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "h", "ц": "ts",
        "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu",
        "я": "ya", "і": "i", "ї": "yi", "є": "ye", "ґ": "g"
    ]

    package static func slug(_ text: String) -> String {
        var transliterated = ""
        for ch in text.lowercased() {
            if let mapped = cyrillicMap[ch] {
                transliterated += mapped
            } else {
                transliterated.append(ch)
            }
        }
        let folded = transliterated.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var dash = false
        for scalar in folded.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                out.unicodeScalars.append(scalar)
                dash = false
            } else if !out.isEmpty, !dash {
                out += "-"
                dash = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        if out.isEmpty || !("a"..."z").contains(out.unicodeScalars.first!) { out = "addon" + (out.isEmpty ? "" : "-" + out) }
        return String(out.prefix(40))
    }

    static let assetExtensions = Set(["png", "jpg", "jpeg"]).union(ModelPreviewLimits.pluginExtensions).union(LoomAudioContainer.pluginExtensions)

    package static func fileLimit(for path: String) -> Int {
        path.hasPrefix("assets/") ? maxAssetBytes : maxFileBytes
    }

    package static func writeAtomically(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    package static func stageFiles(_ files: [String: Data], in parent: URL, filter: (String) -> Bool = { _ in true }, commit: (URL) throws -> Void) throws {
        let staging = parent.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for (path, data) in files where filter(path) {
                try writeAtomically(data, to: staging.appendingPathComponent(path))
            }
            try commit(staging)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    package static func allowedPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...200).contains(path.utf8.count), parts.count <= 4, parts.allSatisfy({ part in
            !part.isEmpty && !part.hasPrefix(".") && !part.hasSuffix(".") && part.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }
        }) else { return false }
        if path == "plugin.json" { return true }
        if path.hasPrefix("documents/") { return path.hasSuffix(".loom") && !path.hasSuffix(".test.loom") && !path.hasSuffix(".mock.loom") }
        if path.hasPrefix("l10n/") { return path.hasSuffix(".json") && parts.count == 2 }
        if path.hasPrefix("tests/") { return parts.count == 2 && (path.hasSuffix(".test.loom") || path.hasSuffix(".mock.json")) }
        if path.hasPrefix("assets/") { return parts.count == 2 && assetExtensions.contains((path as NSString).pathExtension.lowercased()) }
        return false
    }

    package func folder(_ id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    package func ids() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter(Self.validPluginID).sorted()
    }

    package func exists(_ id: String) -> Bool {
        if let folder = linked[id] { return FileManager.default.fileExists(atPath: folder.appendingPathComponent("plugin.json").path) }
        guard Self.validPluginID(id) else { return false }
        return (try? FileManager.default.attributesOfItem(atPath: folder(id).path)) != nil
    }

    package func files(_ id: String) throws -> [String: Data] {
        if let folder = linked[id] { return try LoomDeveloperProjects.readFolder(folder) }
        guard Self.validPluginID(id) else { throw StudioError.denied("Invalid draft id") }
        guard let project = try member(id) ?? nil, project.kind == .folder else { throw StudioError("Draft \(id) is unavailable", kind: "missing") }
        var out: [String: Data] = [:]
        var budget = Self.maxTotalBytes
        var members = 0
        try Self.read(project, prefix: "", remaining: &budget, members: &members, into: &out)
        return out
    }

    private func member(_ id: String) throws -> PlatformOpenFile?? {
        guard let folder = try? Platform.current.regularFiles.openFolder(root.path) else { throw StudioError.denied("Draft folder is unavailable") }
        var found: PlatformOpenFile??
        guard folder.forEachMember({ name, open in
            if name == id { found = .some(open()) }
        }) else { throw StudioError.denied("Cannot inspect the draft folder") }
        return found
    }

    private static func read(_ folder: PlatformOpenFile, prefix: String, remaining: inout Int, members: inout Int, into files: inout [String: Data]) throws {
        let isComplete = try folder.forEachMember { name, open in
            guard let name, !name.hasPrefix(".") else { return }
            members += 1
            guard members <= maxFiles * 4 else { throw StudioError.budget("Too many draft entries") }
            let path = prefix + name
            guard path.utf8.count <= 200, path.split(separator: "/").count <= 4,
                  let first = path.split(separator: "/").first,
                  ["documents", "l10n", "tests", "assets", "plugin.json"].contains(first) else { return }
            guard let child = open() else { throw StudioError.denied("Cannot open draft member \(path)") }
            if child.kind == .folder {
                if first != "plugin.json", (first == "documents" || prefix.isEmpty), path.split(separator: "/").count < 4 {
                    try read(child, prefix: path + "/", remaining: &remaining, members: &members, into: &files)
                }
                return
            }
            guard allowedPath(path) else { return }
            let limit = fileLimit(for: path)
            guard child.kind == .file, child.links == 1, child.size <= min(remaining, limit), files.count < maxFiles else {
                throw StudioError.denied("Draft member \(path) is not a bounded regular file")
            }
            guard let data = try? child.read(upTo: child.size + 1), data.count == child.size else {
                throw StudioError.denied("Draft member \(path) changed while reading")
            }
            remaining -= data.count
            files[path] = data
        }
        guard isComplete else { throw StudioError.denied("Cannot enumerate the draft folder") }
    }

    package func updated(_ id: String, files: [String: Data], changes: [String: Data?]) throws -> [String: Data] {
        guard !changes.isEmpty else { throw StudioError("pass files: {path: text} (null deletes a file)") }
        if !exists(id), ids().count >= Self.maxDrafts {
            throw StudioError.budget("at most \(Self.maxDrafts) drafts; remove an old one with addon_remove or reuse it")
        }
        var current = files
        for (path, text) in changes {
            guard Self.allowedPath(path) else {
                throw StudioError.denied("\(path) is not allowed. Use plugin.json, documents/<name>.loom, l10n/<lang>.json, tests/<doc>.test.loom or tests/<doc>.mock.json")
            }
            if let text {
                let limit = Self.fileLimit(for: path)
                guard text.count <= limit else { throw StudioError.budget("\(path) is over \(limit / 1024) KB; split it into modules") }
                current[path] = text
            } else {
                current[path] = nil
            }
        }
        try Self.validate(current)
        return current
    }

    private static func validate(_ files: [String: Data]) throws {
        guard files.count <= maxFiles, files.values.reduce(0, { $0 + $1.count }) <= maxTotalBytes else {
            throw StudioError.budget("A draft holds at most \(maxFiles) files and \(maxTotalBytes >> 20) MB")
        }
        guard Set(files.keys.map { $0.lowercased() }).count == files.count else {
            throw StudioError.denied("Draft file names must be distinct")
        }
        for (path, data) in files {
            guard allowedPath(path), data.count <= fileLimit(for: path) else {
                throw StudioError.denied("Unsupported or oversized draft member \(path)")
            }
        }
    }

    package func replace(_ id: String, files: [String: Data]) throws {
        if let folder = linked[id] {
            try Self.validate(files)
            let current = try LoomDeveloperProjects.readFolder(folder)
            for (path, data) in files where current[path] != data {
                try Self.writeAtomically(data, to: folder.appendingPathComponent(path))
            }
            for path in current.keys where files[path] == nil && path != "plugin.json" {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(path))
            }
            return
        }
        guard Self.validPluginID(id) else { throw StudioError.denied("Invalid draft id") }
        try Self.validate(files)
        let base = folder(id)
        if let existing = try member(id), existing?.kind != .folder { throw StudioError.denied("Invalid draft folder") }
        try Self.stageFiles(files, in: root) { staging in
            if exists(id) {
                try Platform.current.regularFiles.replaceItem(at: base, with: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: base)
            }
        }
    }

    package func remove(_ id: String) throws {
        guard !isLinked(id) else { throw StudioError.denied("A Loom Developer project is removed by the user in Loom Developer") }
        guard exists(id) else { return }
        try FileManager.default.removeItem(at: folder(id))
    }

    package static func packageFiles(_ files: [String: Data]) -> [String: Data] {
        files.filter { !$0.key.hasPrefix("tests/") }
    }
}
