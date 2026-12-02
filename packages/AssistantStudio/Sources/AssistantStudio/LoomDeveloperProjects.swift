import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomUI

public struct LoomDeveloperProject: Equatable {
    public let key: String
    public let folder: URL
    public let name: String
    public let pluginID: String
    public let linked: Bool
    public let modified: Date
}

public struct LoomDeveloperTemplate: Equatable {
    public let kind: String
    public let title: String
    public let summary: String
}

public struct LoomDeveloperDiagnostic: Equatable {
    public let file: String
    public let line: Int
    public let column: Int
    public let message: String

    public init(file: String, line: Int, column: Int, message: String) {
        self.file = file
        self.line = line
        self.column = column
        self.message = message
    }

    public var location: String {
        line > 0 ? "\(file):\(line):\(column)" : file
    }
}

public final class LoomDeveloperProjects {
    public static let author = "Loom Developer"
    static let maxLinked = 32

    public let root: URL
    public var projectsFolder: URL { root.appendingPathComponent("Projects", isDirectory: true) }
    private var linkedFile: URL { root.appendingPathComponent("linked.json") }

    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: projectsFolder, withIntermediateDirectories: true)
    }

    public static var templates: [LoomDeveloperTemplate] {
        [LoomDeveloperTemplate(kind: "empty", title: "Empty add-on", summary: "One floating panel with a title, ready to grow.")]
            + StudioTemplates.kinds.map { template in
                LoomDeveloperTemplate(kind: template.kind, title: title(template.kind), summary: template.summary)
            }
    }

    static func title(_ kind: String) -> String {
        let words = kind.split(separator: "_").map(String.init)
        guard let first = words.first else { return kind }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }

    static let emptyTemplate = StudioTemplate(
        kind: "empty",
        summary: "One floating panel with a title.",
        entries: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "{{TITLE}}"],
                  ["point": "chatMenu", "id": "menu", "document": "main", "title": "{{TITLE}}"]],
        permissions: [],
        source: #"""
        state context = [:]

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                Row(id: "hello") { RowTitle(text: "Edit documents/main.loom and save to see it here") }
            }
        }
        """#,
        test: #"""
        test "shows the title" {
            expect(element("title").text == "{{TITLE}}")
        }
        """#,
        mock: nil
    )

    public func list() -> [LoomDeveloperProject] {
        let managed = ((try? FileManager.default.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap { project(at: $0, linked: false) }
        let linked = linkedFolders().compactMap { project(at: $0, linked: true) }
        return (managed + linked).sorted { $0.modified > $1.modified }
    }

    public func project(_ key: String) -> LoomDeveloperProject? {
        list().first { $0.key == key }
    }

    private func project(at folder: URL, linked: Bool) -> LoomDeveloperProject? {
        let manifestURL = folder.appendingPathComponent("plugin.json")
        guard let data = try? Self.readBounded(manifestURL, limit: DraftStore.maxFileBytes) else { return nil }
        let manifest = StudioJSON.object(data) ?? [:]
        let modified = Self.latestModification(folder)
        return LoomDeveloperProject(key: folder.standardizedFileURL.path, folder: folder.standardizedFileURL,
                                    name: (manifest["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder.lastPathComponent,
                                    pluginID: manifest["id"] as? String ?? "", linked: linked, modified: modified)
    }

    private static func latestModification(_ folder: URL) -> Date {
        var latest = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        for path in ["plugin.json", "documents"] {
            if let date = try? folder.appendingPathComponent(path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date > latest {
                latest = date
            }
        }
        return latest
    }

    public func create(kind: String, name: String) throws -> LoomDeveloperProject {
        let template = kind == "empty" ? Self.emptyTemplate : StudioTemplates.template(kind)
        guard let template else { throw StudioError("Unknown template \(kind)") }
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let display = title.isEmpty ? Self.title(kind) : title
        let folder = uniqueFolder(DraftStore.slug(display))
        var files = template.files(id: "dev." + folder.lastPathComponent, name: display, title: display)
        files["plugin.json"] = Self.authored(files["plugin.json"] ?? "{}")
        try write(files: files.mapValues { Data($0.utf8) }, into: folder)
        guard let project = project(at: folder, linked: false) else { throw StudioError("The project could not be created") }
        return project
    }

    public func duplicate(_ key: String) throws -> LoomDeveloperProject {
        guard let source = project(key) else { throw StudioError("The project is unavailable", kind: "missing") }
        var files = try self.files(key)
        let folder = uniqueFolder(DraftStore.slug(source.name + " copy"))
        if let data = files["plugin.json"], var manifest = StudioJSON.object(data) {
            manifest["id"] = "dev." + folder.lastPathComponent
            manifest["name"] = String((source.name + " Copy").prefix(60))
            files["plugin.json"] = StudioJSON.data(manifest)
        }
        try write(files: files, into: folder)
        guard let project = project(at: folder, linked: false) else { throw StudioError("The copy could not be created") }
        return project
    }

    public func rename(_ key: String, to name: String) throws -> LoomDeveloperProject {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty else { throw StudioError("Enter a name") }
        guard let data = try? Self.readBounded(URL(fileURLWithPath: key).appendingPathComponent("plugin.json"), limit: DraftStore.maxFileBytes),
              var manifest = StudioJSON.object(data) else { throw StudioError("plugin.json is not valid JSON") }
        manifest["name"] = trimmed
        try write(key, path: "plugin.json", text: String(decoding: StudioJSON.data(manifest), as: UTF8.self))
        guard let project = project(key) else { throw StudioError("The project is unavailable", kind: "missing") }
        return project
    }

    @discardableResult
    public func delete(_ key: String) throws -> URL? {
        guard let project = project(key) else { return nil }
        if project.linked {
            saveLinked(linkedFolders().filter { $0.standardizedFileURL.path != key })
            return nil
        }
        var trashed: NSURL?
        try FileManager.default.trashItem(at: project.folder, resultingItemURL: &trashed)
        return trashed as URL?
    }

    public func restore(trashed: URL, to folder: URL) throws {
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw StudioError("\(folder.lastPathComponent) already exists") }
        try FileManager.default.moveItem(at: trashed, to: folder)
    }

    public func snapshot(_ key: String, paths: [String]) -> [String: Data?] {
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        var out: [String: Data?] = [:]
        for path in Set(paths) where DraftStore.allowedPath(path) {
            let limit = path.hasPrefix("assets/") ? DraftStore.maxAssetBytes : DraftStore.maxFileBytes
            out.updateValue(try? Self.readBounded(folder.appendingPathComponent(path), limit: limit), forKey: path)
        }
        return out
    }

    public func restore(_ key: String, snapshot: [String: Data?]) throws {
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        for (path, data) in snapshot where DraftStore.allowedPath(path) {
            let url = folder.appendingPathComponent(path)
            if let data {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    public func renameFile(_ key: String, from path: String, to newPath: String) throws {
        guard path != "plugin.json", DraftStore.allowedPath(path), DraftStore.allowedPath(newPath), project(key) != nil else {
            throw StudioError.denied("\(path) can't be renamed to \(newPath)")
        }
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent(newPath).path) else { throw StudioError("\(newPath) already exists") }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(newPath).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.appendingPathComponent(path), to: folder.appendingPathComponent(newPath))
    }

    public func duplicateFile(_ key: String, path: String) throws -> String {
        guard path != "plugin.json", DraftStore.allowedPath(path), project(key) != nil else { throw StudioError.denied("\(path) can't be duplicated") }
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        let ext = (path as NSString).pathExtension
        let base = (path as NSString).deletingPathExtension
        var counter = 2
        var copy = "\(base)_copy.\(ext)"
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(copy).path) {
            copy = "\(base)_copy\(counter).\(ext)"
            counter += 1
        }
        guard DraftStore.allowedPath(copy) else { throw StudioError.denied("\(copy) is not allowed") }
        try FileManager.default.copyItem(at: folder.appendingPathComponent(path), to: folder.appendingPathComponent(copy))
        return copy
    }

    public func link(_ folder: URL) throws -> LoomDeveloperProject {
        let folder = folder.standardizedFileURL
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("plugin.json").path) else {
            throw StudioError("The folder has no plugin.json")
        }
        if let existing = project(folder.path) { return existing }
        var folders = linkedFolders()
        guard folders.count < Self.maxLinked else { throw StudioError.budget("At most \(Self.maxLinked) linked folders") }
        folders.append(folder)
        saveLinked(folders)
        guard let project = project(at: folder, linked: true) else { throw StudioError("The folder is not a project") }
        return project
    }

    public func files(_ key: String) throws -> [String: Data] {
        guard project(key) != nil else { throw StudioError("The project is unavailable", kind: "missing") }
        return try Self.readFolder(URL(fileURLWithPath: key, isDirectory: true))
    }

    public func paths(_ key: String) -> [String] {
        ((try? files(key)) ?? [:]).keys.sorted { Self.order($0) < Self.order($1) }
    }

    static func order(_ path: String) -> String {
        let rank: String
        if path == "plugin.json" { rank = "0" }
        else if path.hasPrefix("documents/") { rank = "1" }
        else if path.hasPrefix("l10n/") { rank = "2" }
        else if path.hasPrefix("assets/") { rank = "3" }
        else { rank = "4" }
        return rank + path
    }

    public func read(_ key: String, path: String) throws -> String {
        guard DraftStore.allowedPath(path), !path.hasPrefix("assets/") else { throw StudioError.denied("\(path) is not a text file of the project") }
        let data = try Self.readBounded(URL(fileURLWithPath: key, isDirectory: true).appendingPathComponent(path), limit: DraftStore.maxFileBytes)
        return String(decoding: data, as: UTF8.self)
    }

    public func write(_ key: String, path: String, text: String) throws {
        guard project(key) != nil else { throw StudioError("The project is unavailable", kind: "missing") }
        guard DraftStore.allowedPath(path), !path.hasPrefix("assets/") else { throw StudioError.denied("\(path) is not allowed in a project") }
        let data = Data(text.utf8)
        guard data.count <= DraftStore.maxFileBytes else { throw StudioError.budget("\(path) is over \(DraftStore.maxFileBytes / 1024) KB") }
        let url = URL(fileURLWithPath: key, isDirectory: true).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public func removeFile(_ key: String, path: String) throws {
        guard path != "plugin.json", DraftStore.allowedPath(path), project(key) != nil else { throw StudioError.denied("\(path) can't be removed") }
        try FileManager.default.removeItem(at: URL(fileURLWithPath: key, isDirectory: true).appendingPathComponent(path))
    }

    public func addDocument(_ key: String, name: String) throws -> String {
        let slug = DraftStore.slug(name).replacingOccurrences(of: "-", with: "_")
        var path = "documents/\(slug).loom"
        var counter = 2
        while FileManager.default.fileExists(atPath: URL(fileURLWithPath: key).appendingPathComponent(path).path) {
            path = "documents/\(slug)_\(counter).loom"
            counter += 1
        }
        try write(key, path: path, text: "Screen {\n    SectionGap()\n    Header(text: \"\(name.replacingOccurrences(of: "\"", with: "'"))\")\n}\n")
        return path
    }

    public func packageFiles(_ key: String) throws -> [String: Data] {
        var files = DraftStore.packageFiles(try files(key))
        if let data = files["plugin.json"], var manifest = StudioJSON.object(data) {
            if manifest["format"] == nil { manifest["format"] = 1 }
            if manifest["author"] == nil { manifest["author"] = Self.author }
            if manifest["minimumEngineVersion"] == nil { manifest["minimumEngineVersion"] = "1.0.0" }
            if manifest["permissions"] == nil { manifest["permissions"] = [Any]() }
            if manifest["version"] == nil { manifest["version"] = "1.0.0" }
            files["plugin.json"] = StudioJSON.data(manifest)
        }
        return files
    }

    public static let appExportRefusal = "App access: for your own testing on this Mac only. This plugin can use Telegram's internal functions, so it can't be exported or shared."

    public func exportArchive(_ key: String, compile: LoomPluginPackage.Compile? = nil) throws -> Data {
        guard access(key) != .app else { throw StudioError.denied(Self.appExportRefusal) }
        return try LoomPluginArchive.export(files: try packageFiles(key), compile: compile).archive
    }

    public struct RunSettings {
        public var access: LoomDeveloperAccess = .full
        public var denied: Set<String> = []
    }

    private var settingsURL: URL { root.appendingPathComponent("run-settings.json") }

    private func allSettings() -> [String: Any] {
        guard let data = try? Self.readBounded(settingsURL, limit: 256 << 10) else { return [:] }
        return StudioJSON.object(data) ?? [:]
    }

    public func runSettings(_ key: String) -> RunSettings {
        guard let entry = allSettings()[key] as? [String: Any] else { return RunSettings() }
        return RunSettings(access: (entry["access"] as? String).flatMap(LoomDeveloperAccess.init(rawValue:)) ?? .full,
                           denied: Set(entry["denied"] as? [String] ?? []))
    }

    public func saveRunSettings(_ settings: RunSettings, for key: String) {
        var all = allSettings()
        all[key] = ["access": settings.access.rawValue, "denied": settings.denied.sorted()]
        try? StudioJSON.data(all).write(to: settingsURL, options: .atomic)
    }

    public func access(_ key: String) -> LoomDeveloperAccess {
        runSettings(key).access
    }

    public static func completionData(access: LoomDeveloperAccess, colorTokens: [String] = [], fontStyles: [String] = []) -> LoomCompletionData {
        let declared = access == .app ? LoomPluginLibraries.appDeclarations() : LoomPluginLibraries.declarations()
        let libraries = declared.libraries.values.compactMap { library -> LoomLibrary? in
            let functions = library.functions.filter { $0.sensitive == nil }
            return functions.isEmpty ? nil : LoomLibrary(name: library.name, summary: library.summary, functions: functions)
        }.sorted { $0.name < $1.name }
        var data = LoomCompletionData(colorTokens: colorTokens, fontStyles: fontStyles, libraries: libraries, trust: access.trust)
        LoomPluginEditor.addReference(to: &data)
        return data
    }

    public static var manifestCompletions: [LoomCompletionItem] {
        StudioManifestForm.catalog.map { LoomCompletionItem(label: $0.id, insert: $0.id, detail: "permission", kind: .value, summary: $0.summary) }
            + LoomPluginPoint.allCases.map { LoomCompletionItem(label: $0.rawValue, insert: $0.rawValue, detail: "extension point", kind: .enumCase) }
    }

    public static func diagnose(_ files: [String: Data], compile: LoomPluginPackage.Compile) -> [LoomDeveloperDiagnostic] {
        var out: [LoomDeveloperDiagnostic] = []
        guard let data = files["plugin.json"] else { return [LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: "plugin.json is missing")] }
        guard let manifest = StudioJSON.object(data) else { return [LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: "plugin.json is not valid JSON")] }
        if let form = try? StudioManifestForm(json: String(decoding: data, as: UTF8.self)) {
            for problem in form.problems where !problem.contains("still being prepared") {
                out.append(LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: problem))
            }
        }
        for (path, data) in files.sorted(by: { $0.key < $1.key }) where path.hasSuffix(".json") && path.hasPrefix("l10n/") {
            if StudioJSON.object(data) == nil {
                out.append(LoomDeveloperDiagnostic(file: path, line: 0, column: 0, message: "\(path) is not valid JSON"))
            }
        }
        let documents = manifest["documents"] as? [String: String] ?? [:]
        for (_, path) in documents.sorted(by: { $0.key < $1.key }) {
            guard let sourceData = files[path] else {
                out.append(LoomDeveloperDiagnostic(file: path, line: 0, column: 0, message: "Missing file; plugin.json documents points to \(path)"))
                continue
            }
            var current = path
            do {
                _ = try compile(String(decoding: sourceData, as: UTF8.self), path) { modulePath, importer in
                    let base = (importer ?? "").split(separator: "/").dropLast().joined(separator: "/")
                    let member = String((("/" + base + "/" + modulePath) as NSString).standardizingPath.dropFirst())
                    guard member.hasPrefix("documents/"), member.hasSuffix(".loom"), let text = files[member] else {
                        throw StudioError("module \(modulePath) is not in documents/")
                    }
                    current = member
                    return LoomModuleSource(id: member, text: String(decoding: text, as: UTF8.self))
                }
            } catch let error as CompileError {
                out.append(LoomDeveloperDiagnostic(file: error.file ?? current, line: error.line, column: error.column, message: error.message))
            } catch let error as LoomCompilation.Failure {
                out.append(LoomDeveloperDiagnostic(file: current, line: error.line, column: error.column, message: error.message))
            } catch {
                out.append(LoomDeveloperDiagnostic(file: current, line: 0, column: 0, message: (error as? LocalizedError)?.errorDescription ?? "\(error)"))
            }
        }
        return out
    }

    private func uniqueFolder(_ slug: String) -> URL {
        var candidate = projectsFolder.appendingPathComponent(slug, isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = projectsFolder.appendingPathComponent("\(slug)-\(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    private static func authored(_ json: String) -> String {
        guard var manifest = StudioJSON.object(Data(json.utf8)) else { return json }
        manifest["author"] = author
        return String(decoding: StudioJSON.data(manifest), as: UTF8.self)
    }

    private func write(files: [String: Data], into folder: URL) throws {
        let staging = projectsFolder.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        do {
            for (path, data) in files where DraftStore.allowedPath(path) {
                let url = staging.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            }
            try FileManager.default.moveItem(at: staging, to: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private func linkedFolders() -> [URL] {
        guard let data = try? Self.readBounded(linkedFile, limit: 64 << 10),
              let paths = LoomJSON.decodeUTF8(data, maxBytes: 64 << 10, maxNodes: 256)?.asList else { return [] }
        return paths.compactMap { $0.asString }.prefix(Self.maxLinked).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func saveLinked(_ folders: [URL]) {
        let data = (try? JSONSerialization.data(withJSONObject: folders.map { $0.standardizedFileURL.path }, options: [])) ?? Data("[]".utf8)
        try? data.write(to: linkedFile, options: .atomic)
    }

    static func readBounded(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) <= limit else {
            throw StudioError.denied("\(url.lastPathComponent) is not a bounded regular file")
        }
        return try Data(contentsOf: url)
    }

    static func readFolder(_ folder: URL) throws -> [String: Data] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw StudioError.denied("The project folder is unavailable")
        }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        var out: [String: Data] = [:]
        var total = 0
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            guard visited <= DraftStore.maxFiles * 8 else { throw StudioError.budget("The project folder has too many entries") }
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(base + "/") else { continue }
            let path = String(full.dropFirst(base.count + 1))
            if path.split(separator: "/").count > 4 { enumerator.skipDescendants(); continue }
            guard DraftStore.allowedPath(path) else { continue }
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let limit = path.hasPrefix("assets/") ? DraftStore.maxAssetBytes : DraftStore.maxFileBytes
            let size = values.fileSize ?? 0
            guard size <= limit, total + size <= DraftStore.maxTotalBytes, out.count < DraftStore.maxFiles else {
                throw StudioError.budget("\(path) makes the project larger than its limits")
            }
            out[path] = try Data(contentsOf: url)
            total += size
        }
        return out
    }
}
