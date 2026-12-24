import Foundation
import LoomAssetWire
import LoomAudioPayload
import LoomModelPayload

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

    package static func allowedPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...200).contains(path.utf8.count), parts.count <= 4, parts.allSatisfy({ part in
            !part.isEmpty && !part.hasPrefix(".") && part.utf8.allSatisfy {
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
        var info = stat()
        return lstat(folder(id).path, &info) == 0
    }

    package func files(_ id: String) throws -> [String: Data] {
        if let folder = linked[id] { return try LoomDeveloperProjects.readFolder(folder) }
        guard Self.validPluginID(id) else { throw StudioError.denied("Invalid draft id") }
        let rootFD = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootFD >= 0 else { throw StudioError.denied("Draft folder is unavailable") }
        defer { close(rootFD) }
        let project = openat(rootFD, id, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard project >= 0 else { throw StudioError("Draft \(id) is unavailable", kind: "missing") }
        defer { close(project) }
        var out: [String: Data] = [:]
        var budget = Self.maxTotalBytes
        var members = 0
        try Self.read(project, prefix: "", remaining: &budget, members: &members, into: &out)
        return out
    }

    static func directoryEntryName(_ entry: dirent) -> String? {
        var bytes: [UInt8] = []
        for child in Mirror(reflecting: entry.d_name).children {
            guard let character = child.value as? CChar, character != 0 else {
                break
            }
            bytes.append(UInt8(bitPattern: character))
        }
        let name = String(decoding: bytes, as: UTF8.self)
        return Array(name.utf8) == bytes ? name : nil
    }

    static func readUpTo(_ fd: Int32, count: Int) -> Data? {
        guard count >= 0 else {
            return nil
        }
        var data = Data(capacity: count)
        var chunk = [UInt8](repeating: 0, count: min(max(count, 1), 1 << 16))
        while data.count < count {
            let wanted = min(chunk.count, count - data.count)
            let received = pread(fd, &chunk, wanted, off_t(data.count))
            if received == 0 {
                break
            }
            if received < 0 {
                if errno == EINTR {
                    continue
                }
                return nil
            }
            guard received <= wanted else {
                return nil
            }
            data.append(contentsOf: chunk[0 ..< received])
        }
        return data
    }

    private static func read(_ fd: Int32, prefix: String, remaining: inout Int, members: inout Int, into files: inout [String: Data]) throws {
        let duplicate = dup(fd)
        guard duplicate >= 0 else { throw StudioError.denied("Cannot read the draft folder") }
        guard let directory = fdopendir(duplicate) else {
            close(duplicate)
            throw StudioError.denied("Cannot read the draft folder")
        }
        defer { closedir(directory) }
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw StudioError.denied("Cannot enumerate the draft folder") }
                return
            }
            let name = directoryEntryName(entry.pointee)
            guard let name, !name.hasPrefix(".") else { continue }
            members += 1
            guard members <= maxFiles * 4 else { throw StudioError.budget("Too many draft entries") }
            let path = prefix + name
            guard path.utf8.count <= 200, path.split(separator: "/").count <= 4,
                  let first = path.split(separator: "/").first,
                  ["documents", "l10n", "tests", "assets", "plugin.json"].contains(first) else { continue }
            let child = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard child >= 0 else { throw StudioError.denied("Cannot open draft member \(path)") }
            defer { close(child) }
            var info = stat()
            guard fstat(child, &info) == 0 else { throw StudioError.denied("Cannot inspect draft member \(path)") }
            if info.st_mode & S_IFMT == S_IFDIR {
                if first != "plugin.json", (first == "documents" || prefix.isEmpty), path.split(separator: "/").count < 4 {
                    try read(child, prefix: path + "/", remaining: &remaining, members: &members, into: &files)
                }
                continue
            }
            guard allowedPath(path) else { continue }
            let limit = path.hasPrefix("assets/") ? maxAssetBytes : maxFileBytes
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                  info.st_size >= 0, info.st_size <= min(remaining, limit), files.count < maxFiles else {
                throw StudioError.denied("Draft member \(path) is not a bounded regular file")
            }
            let size = Int(info.st_size)
            guard let data = readUpTo(child, count: size + 1), data.count == size else {
                throw StudioError.denied("Draft member \(path) changed while reading")
            }
            remaining -= size
            files[path] = data
        }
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
                let limit = path.hasPrefix("assets/") ? Self.maxAssetBytes : Self.maxFileBytes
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
            guard allowedPath(path), data.count <= (path.hasPrefix("assets/") ? maxAssetBytes : maxFileBytes) else {
                throw StudioError.denied("Unsupported or oversized draft member \(path)")
            }
        }
    }

    package func replace(_ id: String, files: [String: Data]) throws {
        if let folder = linked[id] {
            try Self.validate(files)
            let current = try LoomDeveloperProjects.readFolder(folder)
            for (path, data) in files where current[path] != data {
                let url = folder.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
            for path in current.keys where files[path] == nil && path != "plugin.json" {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(path))
            }
            return
        }
        guard Self.validPluginID(id) else { throw StudioError.denied("Invalid draft id") }
        try Self.validate(files)
        let base = folder(id)
        let rootFD = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootFD >= 0 else { throw StudioError.denied("Draft folder is unavailable") }
        defer { close(rootFD) }
        var info = stat()
        if fstatat(rootFD, id, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { throw StudioError.denied("Invalid draft folder") }
        } else if errno != ENOENT {
            throw StudioError.denied("Cannot inspect the draft folder")
        }
        let staging = root.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for (path, data) in files {
                let url = staging.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
            if exists(id) {
                try Self.exchange(base, with: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: base)
            }
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func exchange(_ folder: URL, with staging: URL) throws {
        #if os(macOS)
        _ = try FileManager.default.replaceItemAt(folder, withItemAt: staging)
        #else
        let previous = folder.deletingLastPathComponent().appendingPathComponent(".replaced-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: previous)
        do {
            try FileManager.default.moveItem(at: staging, to: folder)
        } catch {
            try FileManager.default.moveItem(at: previous, to: folder)
            throw error
        }
        try? FileManager.default.removeItem(at: previous)
        #endif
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
