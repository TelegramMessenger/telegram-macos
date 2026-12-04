import AppKit
import Foundation
import LoomCore
import LoomPlugins
@_spi(LoomTools) import LoomUI
import UniformTypeIdentifiers

struct StudioManifestDraft {
    private(set) var form: StudioManifestForm?
    private var source = ""
    var reasonPermission = ""

    var name: String { form?.name ?? "" }
    var version: String { form?.version ?? "" }

    mutating func clear() {
        form = nil
        source = ""
    }

    mutating func load(_ manifest: String) -> Bool {
        guard manifest != source || form == nil else { return false }
        source = manifest
        form = try? StudioManifestForm(json: manifest)
        return true
    }

    func reason(of id: String) -> String {
        form?.permissions.first { $0.id == id }?.reason ?? ""
    }

    mutating func togglePermission(_ id: String) {
        form?.toggle(permission: id)
        reasonPermission = form?.permissions.contains(where: { $0.id == id }) == true ? id : ""
    }

    mutating func addEntry(point: String, title: String) {
        form?.addEntry(point: point, title: title)
    }

    mutating func removeEntry(_ id: String) {
        form?.removeEntry(id)
    }

    mutating func toggleRequired(_ id: String) {
        form?.toggleRequired(id)
    }

    mutating func commitReason(_ text: String) {
        if !reasonPermission.isEmpty { form?.setReason(text, for: reasonPermission) }
        reasonPermission = ""
    }

    mutating func addHost(_ host: String) -> String? {
        guard let id = form?.addNetworkHost(host) else { return nil }
        reasonPermission = id
        return id
    }

    mutating func commit(name: String, version: String) -> String? {
        guard var form else { return nil }
        if !name.isEmpty { form.name = name }
        if !version.isEmpty { form.version = version }
        self.form = form
        source = form.json
        return source
    }

    var value: Value {
        guard let form else { return .record(["name": "", "version": "", "catalog": .list([]), "entries": .list([]), "points": .list([]), "errors": .list([])]) }
        let declared = Dictionary(form.permissions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let catalogIDs = Set(StudioManifestForm.catalog.map(\.id))
        let custom = form.permissions.filter { !catalogIDs.contains($0.id) }.map { (id: $0.id, summary: "") }
        let sorted = (StudioManifestForm.catalog + custom).sorted { lhs, rhs in
            let leftOn = declared[lhs.id] != nil
            let rightOn = declared[rhs.id] != nil
            if leftOn != rightOn { return leftOn }
            return lhs.id < rhs.id
        }
        let catalog: [Value] = sorted.map { row in
            .record(["id": .string(row.id), "summary": .string(row.summary), "on": .bool(declared[row.id] != nil), "reason": .string(declared[row.id]?.reason ?? ""),
                     "required": .bool(declared[row.id]?.required == true)])
        }
        let entries: [Value] = form.entries.map { entry in
            let point = entry["point"] as? String ?? ""
            let visible = LoomPluginPoint(rawValue: point).map { !$0.background } ?? false
            return .record(["id": .string(entry["id"] as? String ?? ""), "point": .string(point), "title": .string(entry["title"] as? String ?? ""), "visible": .bool(visible || point == "timer" || LoomPluginPoint(rawValue: point)?.background == true)])
        }
        return .record(["name": .string(form.name), "version": .string(form.version), "catalog": .list(catalog), "entries": .list(entries),
                        "points": .list(StudioManifestForm.points.map(Value.string)), "errors": .list(form.problems.map(Value.string))])
    }
}

public final class StudioPluginPanel {
    public let session: StudioDeveloperSession
    public let view: LoomView
    public var onRun: ((String) -> Void)?
    public var exportDirectory: URL?
    public var importAssetSource: (() -> (name: String, data: Data)?)?
    public var sign: LoomPluginArchive.Sign?
    public var verifier: LoomPluginPackage.VerifySignature?
    public private(set) var stage: StudioStageWindow?
    private let screen: StudioLoomScreen
    private var draft = StudioManifestDraft()
    private var preparingManifest: Data?
    private var built: (title: String, detail: String) = ("", "")

    private static let events: [String: (StudioPluginPanel) -> (String) -> Void] = [
        "open": StudioPluginPanel.openFile,
        "new": StudioPluginPanel.startProject,
        "permission": StudioPluginPanel.togglePermission,
        "editReason": StudioPluginPanel.editReason,
        "addEntry": StudioPluginPanel.addEntry,
        "removeEntry": StudioPluginPanel.removeEntry,
        "required": StudioPluginPanel.toggleRequired,
        "run": StudioPluginPanel.runEntry,
    ]

    private static let buttons: [String: (StudioPluginPanel) -> () -> Void] = [
        "addL10n": StudioPluginPanel.addLocalization,
        "importAsset": StudioPluginPanel.pickAsset,
        "form.setReason": StudioPluginPanel.commitReason,
        "form.addHost": StudioPluginPanel.addHost,
        "form.save": StudioPluginPanel.saveForm,
        "form.json": StudioPluginPanel.openManifest,
        "build": StudioPluginPanel.buildPackage,
        "export": StudioPluginPanel.export,
        "install": StudioPluginPanel.installDraft,
        "rollback": StudioPluginPanel.rollback,
    ]

    public init(session: StudioDeveloperSession, frame: NSRect = NSRect(x: 0, y: 0, width: 820, height: 260)) {
        self.session = session
        let screen = StudioLoomScreen(document: StudioPanelDocuments.pluginPanel, localize: session.studio.environment.localize, frame: frame)
        self.screen = screen
        view = screen.view
        view.setAccessibilityIdentifier("developer.pluginPanel")
        view.onEmit = { [weak self] name, args in self?.handle(name, args) }
        screen.onRefresh = { [weak self] in self?.refresh() }
        screen.follow(session)
        refresh()
    }

    deinit {
        stage?.close()
    }

    public func setTheme(dark: Bool) {
        screen.setTheme(dark: dark)
    }

    public func refresh() {
        let runtime = view.runtime
        runtime.set("busy", .bool(session.isBusy || session.streamer.isStreaming))
        runtime.set("allowsDraftInstallation", .bool(session.studio.environment.allowsDraftInstallation))
        runtime.set("starters", .list(AssistantStudio.starters().map { .record(["kind": .string($0.kind), "summary": .string($0.summary)]) }))
        runtime.set("built", .record(["title": .string(built.title), "detail": .string(built.detail)]))
        runtime.set("reasonPermission", .string(draft.reasonPermission))
        var project: [String: Value] = ["id": .string(session.projectID ?? ""), "name": .string(""), "file": .string(session.currentPath), "files": .list([]), "tested": .bool(false), "installed": .bool(false)]
        if let id = session.projectID {
            project["files"] = .list(session.files.map { .record(["path": .string($0), "current": .bool($0 == session.currentPath)]) })
            project["tested"] = .bool(session.studio.isTested(id))
            project["installed"] = .bool(session.studio.origin(of: id) != nil)
            let manifest = session.studio.draftText(id, path: "plugin.json") ?? ""
            let bytes = Data(manifest.utf8)
            if (try? LoomPluginMetadata.require([bytes])) == nil, preparingManifest != bytes {
                preparingManifest = bytes
                LoomPluginMetadata.prepare([bytes]) { [weak self] error in
                    guard let self, self.preparingManifest == bytes else { return }
                    self.preparingManifest = nil
                    if error == nil { self.refresh() }
                }
            }
            if draft.load(manifest) {
                runtime.set("formName", .string(draft.name))
                runtime.set("formVersion", .string(draft.version))
            }
            project["name"] = .string(draft.form?.name ?? id)
        } else {
            draft.clear()
        }
        runtime.set("project", .record(LoomRecord(project)))
        runtime.set("form", draft.value)
        view.updateNow()
    }

    public func trigger(_ name: String, _ args: [Value] = []) {
        handle(name, args)
    }

    private func handle(_ name: String, _ args: [Value]) {
        let argument: String? = args.first.flatMap { if case let .string(text) = $0 { return text } else { return nil } }
        if let argument {
            if name == "button" {
                Self.buttons[argument]?(self)()
            } else {
                Self.events[name]?(self)(argument)
            }
        }
        refresh()
    }

    private func stringValue(_ name: String) -> String {
        if case let .string(text)? = view.runtime.value(of: name) { return text }
        return ""
    }

    private func publishReasonDraft(for id: String) {
        view.runtime.set("reasonDraft", .string(draft.reason(of: id)))
    }

    private func openFile(_ path: String) {
        session.open(file: path)
    }

    private func startProject(_ kind: String) {
        let typed = stringValue("starterName").trimmingCharacters(in: .whitespacesAndNewlines)
        view.runtime.set("starterName", .string(""))
        session.newProject(kind: kind, name: typed.isEmpty ? kind.replacingOccurrences(of: "_", with: " ").capitalized : typed)
    }

    private func togglePermission(_ id: String) {
        draft.togglePermission(id)
        publishReasonDraft(for: id)
        saveForm()
    }

    private func editReason(_ id: String) {
        draft.reasonPermission = id
        publishReasonDraft(for: id)
    }

    private func addEntry(_ point: String) {
        draft.addEntry(point: point, title: stringValue("entryTitle"))
        view.runtime.set("entryTitle", .string(""))
        saveForm()
    }

    private func removeEntry(_ id: String) {
        draft.removeEntry(id)
        saveForm()
    }

    private func toggleRequired(_ id: String) {
        draft.toggleRequired(id)
        saveForm()
    }

    private func runEntry(_ id: String) {
        run(entry: id)
    }

    private func addLocalization() {
        session.addLocalization()
    }

    private func commitReason() {
        draft.commitReason(stringValue("reasonDraft"))
        saveForm()
    }

    private func addHost() {
        if let id = draft.addHost(stringValue("networkHost")) { publishReasonDraft(for: id) }
        view.runtime.set("networkHost", .string(""))
        saveForm()
    }

    private func openManifest() {
        session.open(file: "plugin.json")
    }

    private func buildPackage() {
        _ = session.build { [weak self] build in
            self?.built = ("\(build.name) \(build.version) · ready to export",
                           ["sha256 \(build.digest)", build.places.joined(separator: " · "), build.files.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }

    private func installDraft() {
        session.install()
    }

    private func rollback() {
        session.rollbackInstalled()
    }

    private func saveForm() {
        let name = stringValue("formName").trimmingCharacters(in: .whitespacesAndNewlines)
        let version = stringValue("formVersion").trimmingCharacters(in: .whitespacesAndNewlines)
        if let json = draft.commit(name: name, version: version) {
            session.applyManifest(json)
        }
    }

    public func export() {
        let name = (draft.form?.name ?? session.projectID ?? "plugin").replacingOccurrences(of: "/", with: "-")
        let filename = (DraftStore.slug(name).isEmpty ? "plugin" : DraftStore.slug(name)) + ".loomplugin"
        if let directory = exportDirectory {
            session.export(to: directory.appendingPathComponent(filename), sign: sign, verifier: verifier)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        if #available(macOS 11.0, *), let type = UTType(filenameExtension: "loomplugin") {
            panel.allowedContentTypes = [type]
        } else {
            panel.allowedFileTypes = ["loomplugin"]
        }
        panel.canCreateDirectories = true
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.session.export(to: url, sign: self.sign, verifier: self.verifier)
            self.refresh()
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    public func pickAsset() {
        if let source = importAssetSource {
            if let asset = source() { session.importAsset(name: asset.name, data: asset.data) }
            refresh()
            return
        }
        let panel = NSOpenPanel()
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.png, .jpeg]
        } else {
            panel.allowedFileTypes = ["png", "jpg", "jpeg"]
        }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard let values, values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, (1...DraftStore.maxAssetBytes).contains(size),
                  let data = try? Data(contentsOf: url), data.count == size else {
                self.session.report("Choose a PNG or JPEG image up to 512 KB.")
                return
            }
            self.session.importAsset(name: url.lastPathComponent, data: data)
            self.refresh()
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    public func run(entry: String) {
        run(entry: entry, prepared: false)
    }

    private func run(entry: String, prepared: Bool) {
        if let onRun {
            onRun(entry)
            return
        }
        guard let id = session.projectID else { return }
        session.flushUserEdits()
        do {
            let package = try session.studio.compilePackage(id)
            let stage = try StudioStage(package: package)
            try stage.open(entry: entry, dark: StudioTelegramTheme.isDark(view.effectiveAppearance))
            self.stage?.close()
            self.stage = StudioStageWindow.present(stage)
        } catch {
            if !prepared, session.retryAfterPreparing(error, { [weak self] in self?.run(entry: entry, prepared: true) }) { return }
            session.report(StudioDeveloperSession.describe(error))
        }
    }
}
