import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomDeveloperBridge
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

    private final class ManifestEntry {
        let identity: DeveloperDirectory.FileIdentity
        var object: [String: Any]?
        var pending = false
        var completions: [() -> Void] = []
        var retryAfter = TimeInterval.infinity

        init(_ identity: DeveloperDirectory.FileIdentity) { self.identity = identity }
    }

    private let manifests = NSCache<NSString, ManifestEntry>()
    public var manifestsChanged: (() -> Void)?
    public private(set) var registrationError: String?
    private var refreshScheduled = false
    private var cachedSettings: (identity: DeveloperDirectory.FileIdentity, value: [String: Any])?

    public init(root: URL) {
        self.root = root
        manifests.countLimit = 192
        try? FileManager.default.createDirectory(at: projectsFolder, withIntermediateDirectories: true)
        do { try migrateLinkedFolders() } catch { registrationError = error.localizedDescription }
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
        registeredFolders().compactMap { project(at: $0.folder, linked: $0.linked) }.sorted { $0.modified > $1.modified }
    }

    private func managedFolders() -> [URL] {
        let managed = (try? FileManager.default.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return managed.filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }

    public var managedCount: Int {
        managedFolders().filter { (try? DeveloperDirectory($0).exists("plugin.json")) == true }.count
    }

    private func registeredFolders() -> [(folder: URL, linked: Bool)] {
        managedFolders().map { ($0, false) } + linkedFolders().map { ($0, true) }
    }

    public func project(_ key: String) -> LoomDeveloperProject? {
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        guard folder.standardizedFileURL.path == key else { return nil }
        if folder.deletingLastPathComponent().path == projectsFolder.standardizedFileURL.path, !folder.lastPathComponent.hasPrefix(".") {
            return project(at: folder, linked: false)
        }
        guard linkedFolders().contains(where: { $0.path == key }) else { return nil }
        return project(at: folder, linked: true)
    }

    private static func physicalPath(_ folder: URL) -> String? {
        ((folder.resolvingSymlinksInPath() as NSURL).fileReferenceURL() as NSURL?)?.filePathURL?.path
    }

    private static func overlaps(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || lhs.hasPrefix(rhs + "/") || rhs.hasPrefix(lhs + "/")
    }

    private func allowedToolRoot(_ path: String) -> Bool {
        guard let dataRoot = Self.physicalPath(root) else { return false }
        return path != "/" && path != Self.physicalPath(projectsFolder) && path != Self.physicalPath(FileManager.default.homeDirectoryForCurrentUser)
            && dataRoot != path && !dataRoot.hasPrefix(path + "/")
    }

    public func toolProject(_ key: String) -> LoomDeveloperProject? {
        guard let project = project(key), let path = Self.physicalPath(project.folder), allowedToolRoot(path) else { return nil }
        if linkedFolders().contains(where: { other in
            other.standardizedFileURL.path != key && Self.physicalPath(other).map { Self.overlaps(path, $0) } == true
        }) { return nil }
        if project.linked, let managed = Self.physicalPath(projectsFolder), path.hasPrefix(managed + "/"),
           let first = path.dropFirst(managed.count + 1).split(separator: "/").first {
            let parent = projectsFolder.appendingPathComponent(String(first), isDirectory: true)
            if parent.standardizedFileURL.path != key, self.project(parent.standardizedFileURL.path) != nil { return nil }
        }
        return project
    }

    public func toolProjects() -> [LoomDeveloperProject] {
        toolProjects { _ in true }
    }

    public func toolProjects(allowed: (String) throws -> Bool) rethrows -> [LoomDeveloperProject] {
        let roots = registeredFolders().compactMap { folder, linked in
            Self.physicalPath(folder).map { (folder, linked, $0) }
        }
        return try roots.compactMap { folder, linked, path in
            guard try allowed(folder.standardizedFileURL.path), allowedToolRoot(path), !roots.contains(where: { other, _, otherPath in
                other.path != folder.path && Self.overlaps(path, otherPath)
            }) else { return nil }
            return project(at: folder, linked: linked)
        }.sorted { $0.modified > $1.modified }
    }

    public func afterPreparingManifests(_ projects: [LoomDeveloperProject], completion: @escaping () -> Void) {
        let pending = projects.compactMap { manifests.object(forKey: $0.key as NSString) }.filter(\.pending)
        guard !pending.isEmpty else { completion(); return }
        let group = DispatchGroup()
        for entry in pending {
            group.enter()
            entry.completions.append { group.leave() }
        }
        group.notify(queue: .main, execute: completion)
    }

    private func project(at folder: URL, linked: Bool) -> LoomDeveloperProject? {
        guard let directory = try? DeveloperDirectory(folder), let identity = try? directory.identity("plugin.json") else { return nil }
        let path = folder.standardizedFileURL
        let entry: ManifestEntry
        if Thread.isMainThread, let cached = manifests.object(forKey: path.path as NSString),
           cached.identity == identity, cached.retryAfter > ProcessInfo.processInfo.systemUptime {
            entry = cached
        } else {
            guard let data = try? directory.read("plugin.json", limit: DraftStore.maxFileBytes) else { return nil }
            entry = ManifestEntry(identity)
            if Thread.isMainThread { manifests.setObject(entry, forKey: path.path as NSString) }
            do {
                entry.object = try LoomPluginMetadata.developerObject(data)
            } catch let pending as LoomPluginMetadataPending {
                entry.pending = true
                LoomPluginMetadata.prepare(pending.inputs) { [weak self] error in
                    entry.pending = false
                    if error != nil { entry.retryAfter = ProcessInfo.processInfo.systemUptime + 5 }
                    else { entry.object = try? LoomPluginMetadata.developerObject(data) }
                    for action in entry.completions { action() }
                    entry.completions.removeAll()
                    self?.scheduleManifestRefresh()
                }
            } catch {}
        }
        let name = (entry.object?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return LoomDeveloperProject(key: path.path, folder: path, name: name ?? folder.lastPathComponent,
                                    pluginID: entry.object?["id"] as? String ?? "", linked: linked, modified: Self.latestModification(folder))
    }

    public func manifestForm(_ key: String) throws -> StudioManifestForm {
        guard project(key) != nil else { throw StudioError("The project is unavailable", kind: "missing") }
        if Thread.isMainThread, let object = manifests.object(forKey: key as NSString)?.object {
            return StudioManifestForm(object: object)
        }
        return try StudioManifestForm(json: read(key, path: "plugin.json"))
    }

    private func scheduleManifestRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.manifestsChanged?()
        }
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
        return LoomDeveloperProject(key: project.key, folder: project.folder, name: display, pluginID: "dev." + folder.lastPathComponent,
                                    linked: false, modified: project.modified)
    }

    public func duplicate(_ key: String) throws -> LoomDeveloperProject {
        guard let source = project(key) else { throw StudioError("The project is unavailable", kind: "missing") }
        guard editedCopyID(key) == nil else { throw StudioError.denied("An edited copy of an installed plugin can't be duplicated") }
        var files = try self.files(key)
        let folder = uniqueFolder(DraftStore.slug(source.name + " copy"))
        if let data = files["plugin.json"] {
            var manifest = try LoomPluginMetadata.developerObject(data)
            manifest["id"] = "dev." + folder.lastPathComponent
            manifest["name"] = String((source.name + " Copy").prefix(60))
            files["plugin.json"] = StudioJSON.data(manifest)
        }
        try write(files: files, into: folder)
        guard let project = project(at: folder, linked: false) else { throw StudioError("The copy could not be created") }
        return project
    }

    public func createEditedCopy(named name: String, files: [String: Data]) throws -> LoomDeveloperProject {
        let refused = files.keys.filter { !DraftStore.allowedPath($0) || $0.hasPrefix("tests/") }.sorted()
        guard refused.isEmpty else {
            throw StudioError.denied("Loom Developer can't edit these files of the plugin yet: " + refused.prefix(6).joined(separator: ", "))
        }
        guard files["plugin.json"] != nil else { throw StudioError("The plugin has no plugin.json") }
        let folder = uniqueFolder(DraftStore.slug(String(name.prefix(48)) + " edited"))
        try write(files: files, into: folder)
        guard let project = project(at: folder, linked: false) else {
            try? FileManager.default.removeItem(at: folder)
            throw StudioError("The copy could not be created")
        }
        return project
    }

    public func rename(_ key: String, to name: String) throws -> LoomDeveloperProject {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty else { throw StudioError("Enter a name") }
        var manifest = try manifestForm(key).object
        manifest["name"] = trimmed
        try write(key, path: "plugin.json", text: String(decoding: StudioJSON.data(manifest), as: UTF8.self))
        guard let project = project(key) else { throw StudioError("The project is unavailable", kind: "missing") }
        return project
    }

    @discardableResult
    public func delete(_ key: String) throws -> URL? {
        guard let project = project(key) else { return nil }
        if project.linked {
            try saveLinked(linkedFolders().filter { $0.standardizedFileURL.path != key })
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

    public func toolFolder(_ selected: URL) throws -> URL {
        guard let physical = Self.physicalPath(selected), allowedToolRoot(physical) else {
            throw StudioError.denied("Select a separate add-on project folder")
        }
        return URL(fileURLWithPath: physical, isDirectory: true).standardizedFileURL
    }

    public func link(_ folder: URL, forTool: Bool = false) throws -> LoomDeveloperProject {
        let folder = try forTool ? toolFolder(folder) : folder.resolvingSymlinksInPath().standardizedFileURL
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("plugin.json").path) else {
            throw StudioError("The folder has no plugin.json")
        }
        let projects = list()
        if let existing = projects.first(where: { $0.key == folder.path }) { return existing }
        if let path = Self.physicalPath(folder) {
            for existing in projects {
                guard let other = Self.physicalPath(existing.folder) else { continue }
                if other == path { return existing }
                if forTool && Self.overlaps(path, other) {
                    throw StudioError.denied("Tool projects need separate project folders")
                }
            }
        } else if forTool {
            throw StudioError.denied("Could not resolve the selected project folder")
        }
        var folders = linkedFolders()
        guard folders.count < Self.maxLinked else { throw StudioError.budget("At most \(Self.maxLinked) linked folders") }
        guard let project = project(at: folder, linked: true) else { throw StudioError("The folder is not a project") }
        folders.append(folder)
        try saveLinked(folders)
        return project
    }

    public func files(_ key: String) throws -> [String: Data] {
        guard project(key) != nil else { throw StudioError("The project is unavailable", kind: "missing") }
        return try Self.readFolder(URL(fileURLWithPath: key, isDirectory: true))
    }

    public func paths(_ key: String) -> [String] {
        guard project(key) != nil, let directory = try? DeveloperDirectory(URL(fileURLWithPath: key, isDirectory: true)),
              let paths = try? Self.folderPaths(directory) else { return [] }
        return paths.sorted { Self.order($0) < Self.order($1) }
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
        try Self.packageFiles(files(key))
    }

    public static func packageFiles(_ snapshot: [String: Data]) throws -> [String: Data] {
        var files = DraftStore.packageFiles(snapshot)
        if let data = files["plugin.json"] {
            var manifest = try LoomPluginMetadata.developerObject(data)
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
        public fileprivate(set) var toolManaged = false
        public fileprivate(set) var toolName: String?
        public fileprivate(set) var toolIDs: Set<String> = []
        fileprivate var folderIdentity: String?
    }

    private var editedCopiesURL: URL { root.appendingPathComponent("edited-copies.json") }
    static let maxEditedCopies = 256

    private func editedCopies() -> [String: String] {
        guard let data = try? Self.readBounded(editedCopiesURL, limit: 128 << 10) else { return [:] }
        return (StudioJSON.object(data) ?? [:]).compactMapValues { $0 as? String }
    }

    public func editedCopyID(_ key: String) -> String? {
        editedCopies()[URL(fileURLWithPath: key, isDirectory: true).standardizedFileURL.path]
    }

    public func markEditedCopy(_ key: String, pluginID: String) throws {
        var all = editedCopies()
        all[URL(fileURLWithPath: key, isDirectory: true).standardizedFileURL.path] = pluginID
        guard all.count <= Self.maxEditedCopies else { throw StudioError.budget("At most \(Self.maxEditedCopies) edited copies") }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try StudioJSON.data(all).write(to: editedCopiesURL, options: .atomic)
    }

    private func allSettings() throws -> [String: Any] {
        let directory = try DeveloperDirectory(root)
        guard let identity = try directory.identity("run-settings.json") else { return [:] }
        if Thread.isMainThread, let cachedSettings, cachedSettings.identity == identity { return cachedSettings.value }
        guard let settings = StudioJSON.object(try directory.read("run-settings.json", limit: 256 << 10)) else {
            throw StudioError("Could not read the project permission settings")
        }
        if Thread.isMainThread { cachedSettings = (identity, settings) }
        return settings
    }

    public func runSettings(_ key: String) -> RunSettings {
        (try? checkedRunSettings(key)) ?? RunSettings(access: .user)
    }

    public func checkedRunSettings(_ key: String) throws -> RunSettings {
        guard let value = try allSettings()[key] else { return RunSettings() }
        guard let entry = value as? [String: Any], let raw = entry["access"] as? String,
              let access = LoomDeveloperAccess(rawValue: raw) else { throw StudioError("Could not read the project permission settings") }
        let managed = entry["toolManaged"] as? Bool == true
        let identity = entry["folderIdentity"] as? String
        let authorized = identity.map { id in (try? DeveloperDirectory(URL(fileURLWithPath: key)).folderIdentity()) == id } ?? false
        return RunSettings(access: managed ? .user : access, denied: Set(entry["denied"] as? [String] ?? []), toolManaged: managed,
                           toolName: entry["toolName"] as? String, toolIDs: authorized ? Set(entry["toolIDs"] as? [String] ?? []) : [], folderIdentity: identity)
    }

    public func saveRunSettings(_ settings: RunSettings, for key: String) throws {
        var current = try checkedRunSettings(key)
        current.access = current.toolManaged ? .user : settings.access
        current.denied = settings.denied
        try persist(current, for: key)
    }

    private func persist(_ settings: RunSettings, for key: String) throws {
        var all = try allSettings()
        var entry: [String: Any] = ["access": settings.access.rawValue, "denied": settings.denied.sorted(), "toolManaged": settings.toolManaged]
        entry["toolName"] = settings.toolName
        entry["folderIdentity"] = settings.folderIdentity
        if !settings.toolIDs.isEmpty { entry["toolIDs"] = settings.toolIDs.sorted() }
        all[key] = entry
        try writeSettings(all)
    }

    private func writeSettings(_ all: [String: Any]) throws {
        let bytes = StudioJSON.data(all)
        guard bytes.count <= 256 << 10 else { throw StudioError.budget("Project permission settings are full") }
        try DeveloperDirectory(root).write("run-settings.json", bytes: bytes, preservePermissions: false)
    }

    public func returnToManual(_ key: String) throws {
        var settings = try checkedRunSettings(key)
        settings.toolManaged = false
        settings.toolName = nil
        settings.toolIDs = []
        settings.folderIdentity = nil
        settings.access = .user
        try persist(settings, for: key)
    }

    public func grantFolder(_ key: String, to tool: DeveloperPairings.Tool, paired: Set<String>) throws {
        var settings = try checkedRunSettings(key)
        settings.folderIdentity = try DeveloperDirectory(URL(fileURLWithPath: key)).folderIdentity()
        settings.toolIDs = settings.toolIDs.intersection(paired).union([tool.identifier])
        try persist(settings, for: key)
    }

    public func requireToolConsent(_ key: String, tool: DeveloperPairings.Tool? = nil) throws {
        var settings = try checkedRunSettings(key)
        if let tool, !settings.toolIDs.contains(tool.identifier) { throw StudioError.denied("Select this folder in Loom Developer first") }
        if settings.toolManaged, settings.toolName == tool?.name { return }
        settings.toolName = tool?.name
        settings.toolManaged = true
        settings.access = .user
        try persist(settings, for: key)
    }

    public func toolFile(_ key: String, path: String) throws -> Data {
        guard DraftStore.allowedPath(path), project(key) != nil else { throw StudioError.denied("Unknown project file") }
        return try DeveloperDirectory(URL(fileURLWithPath: key)).read(path)
    }

    public func changeToolFile(_ key: String, path: String, bytes: Data?, beforeChange: () throws -> Void = {}) throws {
        guard DraftStore.allowedPath(path), project(key) != nil else { throw StudioError.denied("Unknown project file") }
        let directory = try DeveloperDirectory(URL(fileURLWithPath: key))
        if let bytes {
            let limit = path.hasPrefix("assets/") ? DraftStore.maxAssetBytes : DraftStore.maxFileBytes
            guard bytes.count <= limit else { throw StudioError.budget("File exceeds the Loom Developer project limit of \(limit) bytes") }
            var snapshot = try files(key)
            snapshot[path] = bytes
            guard snapshot.count <= DraftStore.maxFiles, snapshot.values.reduce(0, { $0 + $1.count }) <= DraftStore.maxTotalBytes else {
                throw StudioError.budget("Project exceeds the Loom Developer file or size limit")
            }
            try directory.write(path, bytes: bytes, beforeReplace: beforeChange)
        } else {
            guard path != "plugin.json" else { throw StudioError.denied("The project manifest is required") }
            guard try directory.exists(path) else { throw StudioError("The file does not exist", kind: "missing") }
            try beforeChange()
            try directory.remove(path)
        }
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
        checkDocuments(files) { source, path, modules in _ = try compile(source, path, modules) }
    }

    static func checkDocuments(_ files: [String: Data], check: (String, String, @escaping LoomModuleResolver) throws -> Void) -> [LoomDeveloperDiagnostic] {
        var out: [LoomDeveloperDiagnostic] = []
        guard let data = files["plugin.json"] else { return [LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: "plugin.json is missing")] }
        let manifest: [String: Any]
        do { manifest = try LoomPluginMetadata.developerObject(data) }
        catch { return [LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: (error as? LoomCompilation.Failure)?.message ?? error.localizedDescription)] }
        if let form = try? StudioManifestForm(json: String(decoding: data, as: UTF8.self)) {
            for problem in form.problems where !problem.contains("still being prepared") {
                out.append(LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: problem))
            }
        }
        for (path, data) in files.sorted(by: { $0.key < $1.key }) where path.hasSuffix(".json") && path.hasPrefix("l10n/") {
            do { _ = try LoomPluginMetadata.developerObject(data) }
            catch {
                out.append(LoomDeveloperDiagnostic(file: path, line: 0, column: 0, message: (error as? LoomCompilation.Failure)?.message ?? error.localizedDescription))
            }
        }
        let documents = manifest["documents"] as? [String: String] ?? [:]
        guard documents.count <= DraftStore.maxFiles else {
            return out + [LoomDeveloperDiagnostic(file: "plugin.json", line: 0, column: 0, message: "Too many document declarations")]
        }
        for path in Set(documents.values).sorted() {
            guard let sourceData = files[path] else {
                out.append(LoomDeveloperDiagnostic(file: path, line: 0, column: 0, message: "Missing file; plugin.json documents points to \(path)"))
                continue
            }
            var current = path
            do {
                try check(String(decoding: sourceData, as: UTF8.self), path) { modulePath, importer in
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

    private func migrateLinkedFolders() throws {
        let directory = try DeveloperDirectory(root)
        guard try directory.exists("linked.json") else { return }
        let data = try directory.read("linked.json", limit: 64 << 10)
        guard let paths = LoomJSON.decodeUTF8(data, maxBytes: 64 << 10, maxNodes: 256)?.asList else { return }
        var folders: [URL] = []
        var replacements: [(String, String)] = []
        for path in paths.prefix(Self.maxLinked).compactMap(\.asString) {
            let selected = URL(fileURLWithPath: path, isDirectory: true)
            let physical = Self.physicalPath(selected).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? selected
            let folder = physical.standardizedFileURL
            if !folders.contains(folder) { folders.append(folder) }
            if path != folder.path { replacements.append((path, folder.path)) }
        }
        if !replacements.isEmpty {
            var settings = try allSettings()
            var copies: [String: String] = [:]
            if try directory.exists("edited-copies.json") {
                copies = try JSONDecoder().decode([String: String].self, from: directory.read("edited-copies.json", limit: 128 << 10))
            }
            for (old, new) in replacements {
                if let entry = settings[old] as? [String: Any] {
                    if let current = settings[new] as? [String: Any] {
                        if !NSDictionary(dictionary: current).isEqual(to: entry) {
                            let denied = Set(entry["denied"] as? [String] ?? []).union(current["denied"] as? [String] ?? [])
                            settings[new] = ["access": "user", "toolManaged": true, "denied": denied.sorted()] as [String: Any]
                        }
                    } else { settings[new] = entry }
                }
                if let id = copies[old] { copies[new] = copies[new] ?? id }
            }
            if !settings.isEmpty { try writeSettings(settings) }
            if !copies.isEmpty {
                let data = try JSONEncoder().encode(copies)
                guard data.count <= 128 << 10 else { throw StudioError.budget("Edited copy settings are full") }
                try directory.write("edited-copies.json", bytes: data, preservePermissions: false)
            }
        }
        try saveLinked(folders)
    }

    private func linkedFolders() -> [URL] {
        guard let data = try? Self.readBounded(linkedFile, limit: 64 << 10),
              let value = LoomJSON.decodeUTF8(data, maxBytes: 64 << 10, maxNodes: 256) else { return [] }
        let paths: [Value]
        switch value {
        case let .record(record): paths = record["folders"]?.asList ?? []
        case let .list(legacy): paths = legacy
        default: return []
        }
        return paths.compactMap { $0.asString }.prefix(Self.maxLinked).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func saveLinked(_ folders: [URL]) throws {
        let data = try JSONEncoder().encode(["folders": folders.map { $0.standardizedFileURL.path }])
        guard data.count <= 64 << 10 else { throw StudioError.budget("Linked folder paths are too long") }
        try DeveloperDirectory(root).write("linked.json", bytes: data, preservePermissions: false)
    }

    static func readBounded(_ url: URL, limit: Int) throws -> Data {
        try DeveloperDirectory(url.deletingLastPathComponent()).read(url.lastPathComponent, limit: limit)
    }

    static func folderPaths(_ directory: DeveloperDirectory) throws -> [String] {
        let paths = try directory.files(allowed: DraftStore.allowedPath, descend: { path in
            ["documents", "assets", "l10n", "tests"].contains(path)
                || (path.hasPrefix("documents/") && path.split(separator: "/").count < 4)
        }, limit: DraftStore.maxFiles * 8)
        guard paths.count <= DraftStore.maxFiles else { throw StudioError.budget("Too many project files") }
        return paths
    }

    static func isSource(_ path: String) -> Bool {
        !path.hasPrefix("assets/")
    }

    static func fileIdentities(_ folder: URL) throws -> [String: DeveloperDirectory.FileIdentity] {
        let directory = try DeveloperDirectory(folder)
        var identities: [String: DeveloperDirectory.FileIdentity] = [:]
        for path in try folderPaths(directory) {
            identities[path] = try directory.identity(path)
        }
        return identities
    }

    static func readFolder(_ folder: URL, including: (String) -> Bool = { _ in true }) throws -> [String: Data] {
        let directory = try DeveloperDirectory(folder)
        let paths = try folderPaths(directory).filter(including)
        var files: [String: Data] = [:]
        var remaining = DraftStore.maxTotalBytes
        for path in paths {
            let limit = path.hasPrefix("assets/") ? DraftStore.maxAssetBytes : DraftStore.maxFileBytes
            let bytes = try directory.read(path, limit: min(remaining, limit))
            remaining -= bytes.count
            files[path] = bytes
        }
        return files
    }
}
