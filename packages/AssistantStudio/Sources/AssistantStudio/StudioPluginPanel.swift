import PlatformServices
import Foundation
import LoomCore
import LoomPlugins
@_spi(LoomTools) import LoomUI

struct StudioManifestDraft {
    var form: StudioManifestForm?
    private var source = ""
    var reasonPermission = ""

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
        guard let form else { return .record(["catalog": .list([]), "entries": .list([]), "points": .list([]), "errors": .list([])]) }
        let declared = Dictionary(form.permissions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let catalogIDs = Set(StudioManifestForm.catalog.map(\.id))
        let custom = form.permissions.filter { !catalogIDs.contains($0.id) }.map { (id: $0.id, summary: "") }
        let catalog: [Value] = (StudioManifestForm.catalog + custom).map { row in
            .record(["id": .string(row.id), "summary": .string(row.summary), "on": .bool(declared[row.id] != nil), "reason": .string(declared[row.id]?.reason ?? ""),
                     "required": .bool(declared[row.id]?.required == true)])
        }
        let entries: [Value] = form.entries.map { entry in
            let point = entry["point"] as? String ?? ""
            return .record(["id": .string(entry["id"] as? String ?? ""), "point": .string(point), "title": .string(entry["title"] as? String ?? "")])
        }
        return .record(["catalog": .list(catalog), "entries": .list(entries),
                        "points": .list(StudioManifestForm.points.map(Value.string)), "errors": .list(form.problems.map(Value.string))])
    }
}

public final class StudioPluginPanel {
    public let session: StudioDeveloperSession
    public let view: LoomView
    public var onRun: ((String) -> Void)?
    public var exportDirectory: URL?
    public var importAssetSource: (() -> (name: String, data: Data)?)?
    public private(set) var stage: StudioStageWindow?
    private let screen: StudioLoomScreen
    private var draft = StudioManifestDraft()
    private var preparingManifest: Data?
    private var built: (title: String, detail: String) = ("", "")

    private static let events: [String: (StudioPluginPanel, String) -> Void] = [
        "open": { $0.session.open(file: $1) },
        "new": { $0.startProject($1) },
        "permission": { $0.togglePermission($1) },
        "editReason": { $0.editReason($1) },
        "addEntry": { $0.addEntry($1) },
        "removeEntry": { $0.removeEntry($1) },
        "required": { $0.toggleRequired($1) },
        "run": { $0.run(entry: $1) },
    ]

    private static let buttons: [String: (StudioPluginPanel) -> Void] = [
        "addL10n": { $0.session.addLocalization() },
        "importAsset": { $0.pickAsset() },
        "form.setReason": { $0.commitReason() },
        "form.addHost": { $0.addHost() },
        "form.save": { $0.saveForm() },
        "form.json": { $0.session.open(file: "plugin.json") },
        "build": { $0.buildPackage() },
        "export": { $0.export() },
        "install": { $0.session.install() },
        "rollback": { $0.session.rollbackInstalled() },
    ]

    public init(session: StudioDeveloperSession, frame: NSRect = NSRect(x: 0, y: 0, width: 820, height: 260)) {
        self.session = session
        let screen = StudioLoomScreen(document: StudioPanelDocuments.pluginPanel, localize: session.studio.environment.localize, frame: frame)
        self.screen = screen
        view = screen.view
        view.setAccessibilityIdentifier("developer.pluginPanel")
        view.runtime.set("starters", .list(AssistantStudio.starters().map { .record(["kind": .string($0.kind), "summary": .string($0.summary)]) }))
        view.onEmit = { [weak self] name, args in self?.trigger(name, args) }
        screen.onRefresh = { [weak self] in self?.refresh() }
        screen.follow(session)
        refresh()
    }

    deinit {
        stage?.close()
    }

    public func refresh() {
        let runtime = view.runtime
        runtime.set("busy", .bool(session.isBusy || session.streamer.isStreaming))
        runtime.set("allowsDraftInstallation", .bool(session.studio.environment.allowsDraftInstallation))
        runtime.set("built", .record(["title": .string(built.title), "detail": .string(built.detail)]))
        runtime.set("reasonPermission", .string(draft.reasonPermission))
        if let id = session.projectID {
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
                runtime.set("formName", .string(draft.form?.name ?? ""))
                runtime.set("formVersion", .string(draft.form?.version ?? ""))
            }
        } else {
            draft.clear()
        }
        runtime.set("project", .record([
            "id": .string(session.projectID ?? ""),
            "file": .string(session.currentPath),
            "files": .list(session.files.map(Value.string)),
            "installed": .bool(session.projectID.map { session.studio.origin(of: $0) != nil } ?? false),
        ]))
        runtime.set("form", draft.value)
        view.updateNow()
    }

    public func trigger(_ name: String, _ args: [Value] = []) {
        let argument: String? = args.first.flatMap { if case let .string(text) = $0 { return text } else { return nil } }
        if let argument {
            if name == "button" {
                Self.buttons[argument]?(self)
            } else {
                Self.events[name]?(self, argument)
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
        draft.form?.addEntry(point: point, title: stringValue("entryTitle"))
        view.runtime.set("entryTitle", .string(""))
        saveForm()
    }

    private func removeEntry(_ id: String) {
        draft.form?.removeEntry(id)
        saveForm()
    }

    private func toggleRequired(_ id: String) {
        draft.form?.toggleRequired(id)
        saveForm()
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

    private func buildPackage() {
        _ = session.build { [weak self] build in
            self?.built = ("\(build.name) \(build.version) · ready to export",
                           ["sha256 \(build.digest)", build.places.joined(separator: " · "), build.files.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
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
            session.export(to: directory.appendingPathComponent(filename))
            return
        }
        let request = PlatformSavePanelRequest(nameFieldStringValue: filename, canCreateDirectories: true, allowedFileExtensions: ["loomplugin"])
        Platform.current.filePanels.save(request, host: view.window.map { .sheet(window: $0) } ?? .modal) { [weak self] result in
            guard let self, let url = result.value else { return }
            self.session.export(to: url)
            self.refresh()
        }
    }

    public func pickAsset() {
        if let source = importAssetSource {
            if let asset = source() { session.importAsset(name: asset.name, data: asset.data) }
            refresh()
            return
        }
        let request = PlatformOpenPanelRequest(allowedFileExtensions: ["png", "jpg", "jpeg"])
        Platform.current.filePanels.open(request, host: view.window.map { .sheet(window: $0) } ?? .modal) { [weak self] result in
            guard let self, let url = result.value?.first else { return }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard let values, values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, (1...DraftStore.maxAssetBytes).contains(size),
                  let data = try? Data(contentsOf: url), data.count == size else {
                self.session.notice("Choose a PNG or JPEG image up to 512 KB.", status: "failed")
                return
            }
            self.session.importAsset(name: url.lastPathComponent, data: data)
            self.refresh()
        }
    }

    func run(entry: String, prepared: Bool = false) {
        if let onRun {
            onRun(entry)
            return
        }
        guard let id = session.projectID else { return }
        session.flushUserEdits()
        do {
            let package = try session.studio.compilePackage(id)
            let stage = try StudioStage(package: package)
            try stage.open(entry: entry, dark: view.effectiveAppearance.loomIsDark)
            self.stage?.close()
            self.stage = StudioStageWindow.present(stage)
        } catch {
            if !prepared, session.retryAfterPreparing(error, { [weak self] in self?.run(entry: entry, prepared: true) }) { return }
            session.notice(StudioDeveloperSession.describe(error), status: "failed")
        }
    }
}
