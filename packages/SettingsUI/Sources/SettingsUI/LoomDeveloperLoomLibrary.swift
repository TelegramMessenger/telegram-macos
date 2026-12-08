import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import AssistantStudio
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomTelegram
import LoomTools
import LoomUI
import SwiftSignalKit

public struct LoomDeveloperAssistantRequest {
    public let key: String
    public let title: String
    public let chipLabel: String
    public let context: () -> String?
    public let run: () -> Void
    public let stop: () -> Void
    public let newChat: () -> Void
    public let greeting: String?
}

public struct LoomDeveloperDictatorState: Equatable {
    public let supported: Bool
    public let installed: Bool
    public let running: Bool
    public let enabled: Bool
    public let ready: Bool
    public let task: String
    public let progress: Int
    public let error: String

    public init(supported: Bool, installed: Bool, running: Bool, enabled: Bool, ready: Bool, task: String, progress: Int, error: String) {
        self.supported = supported
        self.installed = installed
        self.running = running
        self.enabled = enabled
        self.ready = ready
        self.task = task
        self.progress = progress
        self.error = error
    }

    var value: Value {
        .record([
            "supported": .bool(supported), "installed": .bool(installed), "running": .bool(running), "enabled": .bool(enabled),
            "ready": .bool(ready), "task": .string(task), "progress": .int(progress), "error": .string(error),
        ])
    }
}

public enum LoomDeveloperHooks {
    public static var externalToolsEnabled = false
    public static var runHost: ((any AccountContextProtocol) -> LoomDeveloperRunHost?)?
    public static var makeAssistant: ((any AccountContextProtocol, Window, LoomDeveloperAssistantRequest) -> ViewController?)?
    public static var dictatorState: (() -> Signal<LoomDeveloperDictatorState, NoError>)?
    public static var dictatorAction: ((any AccountContextProtocol, Window, String) -> Void)?
    public static var linkStudioProject: ((any AccountContextProtocol, String?, URL?, @escaping ([String], [String: Data], [String: Data]) -> Void) -> Void)?
    public static var screens: (() -> LoomDeveloperScreenHost?)?
    public static var screenCompletion: (() -> LoomCompletionData)?
    public static var fetchScreens: ((@escaping () -> Void) -> Void)?
    public static var root: () -> URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let profile = ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"].map { "-" + $0 } ?? ""
        return support.appendingPathComponent((Bundle.main.bundleIdentifier ?? "Telegram") + profile, isDirectory: true)
            .appendingPathComponent("Loom Developer", isDirectory: true)
    }
}

final class LoomDeveloperHostedView: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class LoomDeveloperAssistantContainer: NSView {
    var controller: ViewController?

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        controller?.view.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        focusInput()
        DispatchQueue.main.async { [weak self] in self?.focusInput() }
    }

    private func focusInput() {
        guard let window, let controller else { return }
        let inner = (controller as? NavigationViewController)?.controller ?? controller
        guard let responder = inner.firstResponder() ?? controller.firstResponder(), window.firstResponder !== responder else { return }
        window.makeFirstResponder(responder)
    }
}

final class LoomDeveloperWorkspace {
    let context: any AccountContextProtocol
    let projects: LoomDeveloperProjects
    let runner: LoomDeveloperRunner
    let screens: LoomDeveloperScreenRunner?
    let demos = LoomDeveloperDemoRunner()
    let runHost: LoomDeveloperRunHost?
    let editor = LoomCodeEditorView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let assistant = LoomDeveloperAssistantContainer(frame: NSRect(x: 0, y: 0, width: 360, height: 400))
    #if !APP_STORE
    var bridge: LoomDeveloperBridgeLibrary?

    func startBridge() {
        guard LoomDeveloperHooks.externalToolsEnabled else { return }
        do { bridge = try LoomDeveloperBridgeLibrary(workspace: self) }
        catch { notice = error.localizedDescription }
        publish()
    }
    #endif

    weak var window: Window?
    var key: String?
    var path = "plugin.json"
    var dirty = false
    var notice = ""
    var assistantKey: String?
    var listeners: [UUID: (Value) -> Void] = [:]
    var pendingSave: DispatchWorkItem?
    let history: LoomDeveloperHistory
    var toast = ""
    var toastUndo = false
    var toastToken = 0
    var flash = ""
    var flashKind = ""
    var flashToken = 0
    var screenList: Value?
    var previewPane: LoomPreviewPane?
    var previewKey: String?
    var libraryQuery = ""
    var libraryFilter = LoomBrowserFilter.all
    var librarySelection = ""
    var libraryActive = false
    var libraryEntries: [(entry: LoomDocEntry, library: String?)] = []
    var dictator: LoomDeveloperDictatorState?
    let dictatorDisposable = MetaDisposable()

    init(context: any AccountContextProtocol, window: Window?) {
        self.context = context
        self.window = window
        projects = LoomDeveloperProjects(root: LoomDeveloperHooks.root())
        runner = LoomDeveloperRunner(projects: projects)
        runHost = LoomDeveloperHooks.runHost?(context)
        runner.host = runHost
        history = LoomDeveloperHistory(projects: projects, runner: runner)
        let drafts = projects.root.appendingPathComponent("Screens", isDirectory: true)
        screens = LoomDeveloperHooks.screens?().map { LoomDeveloperScreenRunner(host: $0, drafts: drafts) }
        history.screens = screens
        notice = projects.registrationError ?? ""
        projects.manifestsChanged = { [weak self] in self?.publish() }
        runner.onSettingsError = { [weak self] message in self?.notice = message }
        runner.onChange = { [weak self] in self?.publish() }
        editor.fallbackUndoManager = history.undoManager
        history.onApplied = { [weak self] step in self?.applied(step) }
        history.onFailure = { [weak self] message in
            self?.notice = message
            self?.publish()
        }
        screens?.onChange = { [weak self] in
            self?.screenList = nil
            self?.publish()
        }
        demos.onChange = { [weak self] in self?.publish() }
        demos.preview = { [weak self] _ in self?.refreshPreview(restart: true) }
        demos.load()
        editor.wantsLayer = true
        editor.layer?.masksToBounds = true
        assistant.wantsLayer = true
        assistant.layer?.masksToBounds = true
        editor.onChange = { [weak self] text in
            guard let self else { return }
            let wasDirty = self.dirty
            self.dirty = true
            self.window?.isDocumentEdited = true
            self.markChanges(text)
            self.previewEdited(text)
            if !wasDirty { self.publish() }
        }
        editor.onSave = { [weak self] in self?.save() }
        if let dictatorState = LoomDeveloperHooks.dictatorState {
            dictatorDisposable.set((dictatorState() |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.dictator = state
                self?.publish()
            }))
        }
    }

    deinit {
        pendingSave?.cancel()
        dictatorDisposable.dispose()
    }

    var project: LoomDeveloperProject? { kind == .addon ? key.flatMap { projects.project($0) } : nil }

    var kind: LoomDeveloperKind { key.map(LoomDeveloperKind.of) ?? .addon }

    var active: LoomDeveloperKindRunner? {
        switch kind {
        case .addon: return runner
        case .screen: return screens
        case .demo: return demos
        }
    }

    var screen: LoomDeveloperScreen? {
        guard kind == .screen, let key else { return nil }
        return screens?.host.screen(LoomDeveloperKind.id(key))
    }

    func publish() {
        let value = state()
        for listener in listeners.values { listener(value) }
        refreshAssistant()
    }

    func open(_ key: String, check: Bool = true) {
        save()
        self.key = key
        switch kind {
        case .addon: path = "plugin.json"
        case .screen, .demo: path = LoomDeveloperKind.id(key) + ".loom"
        }
        notice = ""
        load()
        refreshPreview()
        if check { active?.check(key) }
        refreshAssistant()
    }

    func text() -> String {
        guard let key else { return "" }
        switch kind {
        case .addon: return (try? projects.read(key, path: path)) ?? ""
        case .screen: return screens?.text(key) ?? ""
        case .demo: return demos.text(key)
        }
    }

    var appliedSource: String?

    func markChanges(_ text: String) {
        guard kind == .screen, let appliedSource else {
            editor.changedLines = []
            return
        }
        editor.changedLines = LoomCodeEditorView.changedLines(from: appliedSource, to: text)
    }

    func load() {
        guard let key else {
            editor.setText("", language: .plain)
            editor.isEditable = false
            editor.changedLines = []
            return
        }
        appliedSource = kind == .screen ? screens?.host.source(of: LoomDeveloperKind.id(key)) : nil
        let text = self.text()
        configureCompletion()
        editor.setText(text, language: path.hasSuffix(".loom") ? .loom : (path.hasSuffix(".json") ? .json : .plain))
        editor.isEditable = kind == .addon || (kind == .screen && screen?.refusal == nil)
        markChanges(text)
        previewEdited(text)
        dirty = false
        window?.isDocumentEdited = false
        syncDiagnostics()
        publish()
    }

    func configureCompletion() {
        guard let key else { return }
        guard kind == .addon else {
            editor.completion = LoomDeveloperHooks.screenCompletion?() ?? LoomCompletionData()
            editor.jsonCompletions = []
            return
        }
        let theme = (context as? LoomUIContextProviding)?.loomUI.context.theme
        editor.completion = LoomDeveloperProjects.completionData(access: runner.access(key),
                                                                 colorTokens: theme.map { $0.colors.keys.sorted() } ?? [],
                                                                 fontStyles: theme.map { $0.fontSizes.keys.sorted() } ?? [])
        editor.jsonCompletions = path == "plugin.json" ? LoomDeveloperProjects.manifestCompletions : []
    }

    func openFile(_ path: String) {
        save()
        self.path = path
        load()
    }

    func save(announce: Bool = false) {
        guard let key, dirty else {
            if announce, key != nil {
                showFlash(L.loomDeveloper.savedFile((path as NSString).lastPathComponent), kind: "saved")
                publish()
            }
            return
        }
        let name = (path as NSString).lastPathComponent
        do {
            switch kind {
            case .addon:
                try projects.write(key, path: path, text: editor.text)
                dirty = false
                window?.isDocumentEdited = false
                if runner.runningKey != key { runner.check(key) }
            case .screen:
                guard let screens else { return }
                let before = screens.draftText(key)
                try screens.save(key, text: editor.text)
                history.recordScreenDraft(L.loomDeveloper.undoSaveScreen(LoomDeveloperKind.id(key)), key: key, before: before, after: screens.draftText(key))
                dirty = false
                window?.isDocumentEdited = false
            case .demo:
                return
            }
            notice = ""
            showFlash(L.loomDeveloper.savedFile(name), kind: "saved")
        } catch {
            let message = L.loomDeveloper.saveFailed(name, describe(error))
            notice = message
            showFlash(message, kind: "error")
        }
        publish()
    }

    func showFlash(_ text: String, kind: String) {
        flash = text
        flashKind = kind
        flashToken += 1
        let token = flashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + (kind == "error" ? 4 : 1.5)) { [weak self] in
            guard let self, self.flashToken == token else { return }
            self.flash = ""
            self.flashKind = ""
            self.publish()
        }
    }

    func showToast(_ text: String, undo: Bool) {
        toast = text
        toastUndo = undo
        toastToken += 1
        let token = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.toast = ""
            self.publish()
        }
    }

    func applied(_ step: LoomDeveloperHistory.Step) {
        if case let .screenDraft(changedKey, _, _) = step.change {
            if key == changedKey { load() }
            showToast(step.isUndo ? L.loomDeveloper.toastUndone(step.title) : L.loomDeveloper.toastRedone(step.title), undo: false)
            publish()
            return
        }
        if let key, kind == .addon, projects.project(key) == nil { self.key = nil }
        if key == nil {
            switch step.change {
            case let .linked(folder, _) where projects.project(folder.standardizedFileURL.path) != nil:
                key = folder.standardizedFileURL.path
                path = "plugin.json"
            case let .project(changedKey, _, _, _) where projects.project(changedKey) != nil:
                key = changedKey
                path = "plugin.json"
            default:
                break
            }
        }
        if let key, kind == .addon {
            if !projects.paths(key).contains(path) { path = "plugin.json" }
            load()
            configureCompletion()
            if runner.runningKey != key { runner.check(key) }
        }
        showToast(step.isUndo ? L.loomDeveloper.toastUndone(step.title) : L.loomDeveloper.toastRedone(step.title), undo: false)
        publish()
    }

    func recordAssistantChange(_ written: [String], before: [String: Data], after: [String: Data], key: String) {
        guard !written.isEmpty else { return }
        let names = written.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        var beforeSnapshot: [String: Data?] = [:]
        var afterSnapshot: [String: Data?] = [:]
        for path in written {
            beforeSnapshot.updateValue(before[path], forKey: path)
            afterSnapshot.updateValue(after[path], forKey: path)
        }
        let title = L.loomDeveloper.undoAssistant(names)
        history.recordFiles(title, key: key, before: beforeSnapshot, after: afterSnapshot)
        if self.key == key, written.contains(path), !dirty { load() }
        showToast(title, undo: true)
        publish()
    }

    func editManifest(_ title: String, _ edit: (inout StudioManifestForm) -> Void) {
        guard let key else { return }
        save()
        do {
            try history.files(title, key: key, paths: ["plugin.json"]) {
                var form = try projects.manifestForm(key)
                edit(&form)
                try projects.write(key, path: "plugin.json", text: form.json)
            }
            if path == "plugin.json" { load() }
            runner.check(key)
        } catch {
            notice = describe(error)
            publish()
        }
    }

    func syncDiagnostics() {
        editor.setDiagnostics((active?.diagnostics ?? []).filter { $0.file == path && $0.line > 0 }.map {
            LoomCodeDiagnostic(line: $0.line, column: $0.column, message: $0.message)
        })
    }

    func describe(_ error: Error) -> String {
        if let studio = error as? StudioError { return studio.description }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    func assistantContext() -> String? {
        guard let key else { return nil }
        return active?.assistantContext(key, file: path, dirty: dirty)
    }

    var title: String {
        guard let key else { return "" }
        if kind == .addon, let copy = editedCopyTitle { return L.loomDeveloper.editedCopyTitle(copy) }
        return kind == .addon ? project?.name ?? "" : LoomDeveloperKind.id(key)
    }

    var editedCopyTitle: String? {
        guard kind == .addon, let key else { return nil }
        return runner.editedCopy(key).flatMap(LoomDeveloperEditedCopy.title)
    }

    func showReadOnly(_ text: String, notice: String) {
        save()
        editor.setText(text, language: .plain)
        editor.isEditable = false
        editor.changedLines = []
        dirty = false
        window?.isDocumentEdited = false
        self.notice = notice
        publish()
    }

    func refreshAssistant() {
        guard let window, let key, active != nil, assistantKey != key, let make = LoomDeveloperHooks.makeAssistant else { return }
        assistantKey = key
        if let project {
            let projectKey = project.key
            LoomDeveloperHooks.linkStudioProject?(context, project.pluginID, project.folder) { [weak self] written, before, after in
                DispatchQueue.main.async { self?.recordAssistantChange(written, before: before, after: after, key: projectKey) }
            }
        }
        let request = LoomDeveloperAssistantRequest(
            key: "loom-developer:" + key,
            title: title + " · Loom Developer",
            chipLabel: title + " · Loom Developer",
            context: { [weak self] in self?.assistantContext() },
            run: { [weak self] in self?.run() },
            stop: { [weak self] in self?.active?.stop() },
            newChat: { [weak self] in
                DispatchQueue.main.async {
                    self?.assistantKey = nil
                    self?.refreshAssistant()
                }
            },
            greeting: editedCopyTitle.map { L.loomDeveloper.editedCopyGreeting($0) }
        )
        assistant.controller?.view.removeFromSuperview()
        assistant.controller = nil
        guard let controller = make(context, window, request) else { return }
        controller.loadViewIfNeeded(assistant.bounds)
        controller.view.frame = assistant.bounds
        controller.viewWillAppear(false)
        assistant.addSubview(controller.view)
        assistant.controller = controller
        controller.viewDidAppear(false)
    }

    func run() {
        guard let key else { return }
        save()
        active?.run(key)
    }

    func discardDraft() {
        guard let key, kind == .screen, let screens else { return }
        dirty = false
        let before = screens.draftText(key)
        screens.discardDraft(key)
        history.recordScreenDraft(L.loomDeveloper.undoDiscardDraft(LoomDeveloperKind.id(key)), key: key, before: before, after: nil)
        load()
    }

    func draft(of id: String) -> String? {
        guard kind == .screen, let key, LoomDeveloperKind.id(key) == id, let screens else { return nil }
        return dirty || screens.hasDraft(key) ? editor.text : nil
    }

    func writeDraft(id: String, source: String) -> Bool {
        guard kind == .screen, let key, LoomDeveloperKind.id(key) == id, let screens else { return false }
        do {
            let before = screens.draftText(key)
            try screens.save(key, text: source, byAssistant: true)
            history.recordScreenDraft(L.loomDeveloper.undoAssistant(LoomDeveloperKind.id(key) + ".loom"), key: key, before: before, after: screens.draftText(key))
            load()
            showToast(L.loomDeveloper.undoAssistant(LoomDeveloperKind.id(key) + ".loom"), undo: true)
            return true
        } catch {
            notice = describe(error)
            publish()
            return false
        }
    }

    func screenApplied(_ id: String) {
        screenList = nil
        guard kind == .screen, let key, LoomDeveloperKind.id(key) == id else { return publish() }
        screens?.discardDraft(key)
        load()
    }

    func revert() {
        guard let key, kind == .screen, let screens else { return }
        do {
            try screens.revert(key)
            load()
        } catch {
            notice = describe(error)
            publish()
        }
    }

    func state() -> Value {
        let projectList = projects.list()
        let templates = LoomDeveloperProjects.templates.map { template -> Value in
            .record(["kind": .string(template.kind), "title": .string(template.title), "summary": .string(template.summary)])
        }
        let list = projectList.map { item -> Value in
            .record([
                "key": .string(item.key), "name": .string(item.name), "pluginID": .string(item.pluginID), "linked": .bool(item.linked),
                "installed": .bool(runner.record(item.key) != nil), "running": .bool(runner.runningKey == item.key && runner.phase == .running),
                "access": .string(projects.access(item.key).rawValue),
            ])
        }
        var root: [String: Value] = [
            "templates": .list(templates),
            "projects": .list(list),
            "project": .record([:]),
            "diagnostics": .list([]),
            "runError": .string(active?.phase == .failed ? active?.log.last(where: { $0.isError })?.text ?? "" : ""),
            "log": .list((active?.log ?? []).suffix(80).reversed().map { line in
                .record(["time": .string(Self.time.string(from: line.time)), "text": .string(line.text), "error": .bool(line.isError)])
            }),
            "journal": .list([]),
            "notice": .string(notice),
            "toast": .record(["text": .string(toast), "undo": .bool(toastUndo)]),
            "flash": .record(["text": .string(flash), "kind": .string(flashKind)]),
            "history": .record(["canUndo": .bool(history.canUndo), "canRedo": .bool(history.canRedo),
                                "undoTitle": .string(history.undoTitle), "redoTitle": .string(history.redoTitle)]),
            "screens": screenListValue(),
            "screenGroups": screenGroupsValue(),
            "screensAvailable": .bool(screens != nil),
            "demos": demosValue(),
            "library": libraryValue(),
            "preview": previewValue(),
            "assistant": dictator?.value ?? .null,
        ]
        #if !APP_STORE
        root["bridge"] = bridge?.state ?? .record([:])
        #endif
        if kind == .screen, let key {
            root["project"] = screenProject(key)
            root["diagnostics"] = diagnosticsValue()
            root["issues"] = issuesValue()
            syncDiagnostics()
            return .record(LoomRecord(root))
        }
        if kind == .demo, let key {
            root["project"] = demoProject(key)
            return .record(LoomRecord(root))
        }
        guard let project else { return .record(LoomRecord(root)) }
        let record = runner.record(project.key)
        let denied = runner.deniedGrants(project.key)
        let form = try? projects.manifestForm(project.key)
        let grants = (form?.permissions ?? []).map { permission -> Value in
            .record(["id": .string(permission.id), "required": .bool(permission.required), "reason": .string(permission.reason),
                     "allowed": .bool(!denied.contains(permission.id)),
                     "granted": .bool(record?.grants.contains(permission.id) == true)])
        }
        let declared = Set((form?.permissions ?? []).map(\.id))
        let entries = (form?.entries ?? []).map { entry -> Value in
            .record(["id": .string(entry["id"] as? String ?? ""), "point": .string(entry["point"] as? String ?? ""), "title": .string(entry["title"] as? String ?? "")])
        }
        let files: [Value] = projects.paths(project.key).map { file -> Value in
            .record(["path": .string(file), "current": .bool(file == path)])
        }
        let catalogEntries: [(id: String, summary: String)] = StudioManifestForm.catalog.filter { !declared.contains($0.id) }
        let catalog: [Value] = catalogEntries.map { entry -> Value in
            .record(["id": .string(entry.id), "summary": .string(entry.summary)])
        }
        let phase: String = runner.runningKey == project.key ? runner.phase.rawValue : "stopped"
        let manifestID: String = (form?.object["id"] as? String) ?? project.pluginID
        let author: String = (form?.object["author"] as? String) ?? ""
        var fields: [String: Value] = [:]
        fields["key"] = .string(project.key)
        fields["kind"] = .string(LoomDeveloperKind.addon.rawValue)
        fields["name"] = .string(project.name)
        fields["pluginID"] = .string(project.pluginID)
        fields["folder"] = .string(project.folder.path)
        fields["linked"] = .bool(project.linked)
        fields["files"] = .list(files)
        fields["file"] = .string(path)
        fields["dirty"] = .bool(dirty)
        fields["installed"] = .bool(record != nil)
        fields["enabled"] = .bool(record?.enabled == true)
        fields["phase"] = .string(phase)
        fields["access"] = .string(runner.access(project.key).rawValue)
        do { fields["toolManaged"] = .bool(try projects.checkedRunSettings(project.key).toolManaged) }
        catch { root["notice"] = .string(describe(error)) }
        fields["appAvailable"] = .bool(LoomPluginRecord.allowsAppTrust)
        fields["grants"] = .list(grants)
        fields["manifestName"] = .string(form?.name ?? "")
        fields["version"] = .string(form?.version ?? "")
        fields["manifestID"] = .string(manifestID)
        fields["author"] = .string(author)
        fields["tree"] = .list(Self.tree(projects.paths(project.key), current: path, dirty: dirty))
        fields["entries"] = .list(entries)
        fields["points"] = .list(StudioManifestForm.points.map(Value.string))
        fields["catalog"] = .list(catalog)
        fields["recordNotice"] = .string(record?.notice ?? "")
        root["project"] = .record(LoomRecord(fields))
        root["diagnostics"] = diagnosticsValue()
        root["issues"] = issuesValue()
        root["journal"] = .list(runner.journal(project.key).suffix(60).reversed().map { access in
            .record(["time": .string(Self.time.string(from: access.time)), "permission": .string(access.permission),
                     "operation": .string(access.operation), "allowed": .bool(access.allowed)])
        })
        syncDiagnostics()
        return .record(LoomRecord(root))
    }

    func diagnosticsValue() -> Value {
        .list((active?.diagnostics ?? []).enumerated().map { index, item in
            .record(["index": .int(index), "file": .string(item.file), "line": .int(item.line), "column": .int(item.column),
                     "message": .string(item.message), "location": .string(item.location)])
        })
    }

    func issuesValue() -> Value {
        let grouped = Dictionary(grouping: (active?.diagnostics ?? []).enumerated(), by: { $0.element.file })
        return .list(grouped.keys.sorted().map { file in
            .record(["file": .string(file), "name": .string((file as NSString).lastPathComponent), "icon": .string(Self.icon(file)),
                     "count": .int(grouped[file]?.count ?? 0),
                     "items": .list((grouped[file] ?? []).map { index, item in
                         .record(["index": .int(index), "line": .int(item.line), "column": .int(item.column), "message": .string(item.message)])
                     })])
        })
    }

    func screenListValue() -> Value {
        if let screenList { return screenList }
        let value = Value.list((screens?.host.screens() ?? []).map { screen in
            .record(["id": .string(screen.id), "key": .string(LoomDeveloperScreenRunner.key(screen.id)), "group": .string(screen.group),
                     "note": .string(screen.note ?? ""), "overridden": .bool(screen.overridden), "locked": .bool(screen.refusal != nil)])
        })
        screenList = value
        return value
    }

    func screenGroupsValue() -> Value {
        guard case let .list(items) = screenListValue() else { return .list([]) }
        var order: [String] = []
        var groups: [String: [Value]] = [:]
        for item in items {
            guard case let .record(record) = item, case let .string(group)? = record["group"] else { continue }
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(item)
        }
        let current = kind == .screen ? key : nil
        return .list(order.sorted().map { group in
            let members = groups[group] ?? []
            let containsCurrent = members.contains { value in
                if case let .record(record) = value, case let .string(key)? = record["key"] { return key == current }
                return false
            }
            return .record(["group": .string(group.isEmpty ? "Telegram" : group), "count": .int(members.count), "current": .bool(containsCurrent), "items": .list(members)])
        })
    }

    func demosValue() -> Value {
        var sections: [String] = []
        var items: [String: [Value]] = [:]
        for page in demos.pages {
            if items[page.section] == nil { sections.append(page.section) }
            items[page.section, default: []].append(.record(["id": .string(page.id), "key": .string(LoomDeveloperDemoRunner.key(page.id)),
                                                             "title": .string(page.title), "summary": .string(page.summary)]))
        }
        var record: [String: Value] = [
            "phase": .string(demos.pages.isEmpty ? "empty" : "ready"), "stale": .bool(demos.isStale),
            "source": .string("github.com/" + LoomDemoCatalog.repository), "done": .int(0), "total": .int(0),
            "sections": .list(sections.map { .record(["section": .string($0.isEmpty ? "Demos" : $0), "items": .list(items[$0] ?? [])]) }),
        ]
        switch demos.download {
        case .idle: break
        case let .loading(done, total):
            record["phase"] = .string("loading")
            record["done"] = .int(done)
            record["total"] = .int(total)
        case .failed:
            record["phase"] = .string("failed")
        }
        return .record(LoomRecord(record))
    }

    func demoProject(_ key: String) -> Value {
        let page = demos.page(key)
        return .record([
            "key": .string(key), "kind": .string(LoomDeveloperKind.demo.rawValue), "kindTitle": .string(L.loomDeveloper.kindDemo),
            "name": .string(page?.title ?? LoomDeveloperKind.id(key)), "pluginID": .string(page?.section ?? ""), "summary": .string(page?.summary ?? ""),
            "folder": .string(""), "linked": .bool(false),
            "files": .list([.record(["path": .string(path), "current": .bool(true)])]),
            "file": .string(path), "dirty": .bool(false), "installed": .bool(false), "enabled": .bool(false),
            "readOnly": .bool(true), "phase": .string(demos.phase(of: key).rawValue), "access": .string(LoomDeveloperAccess.full.rawValue),
            "appAvailable": .bool(false), "grants": .list([]), "manifestName": .string(""), "version": .string(""), "manifestID": .string(""),
            "author": .string(""), "tree": .list(Self.tree([path], current: path)), "entries": .list([]), "points": .list([]), "catalog": .list([]),
            "recordNotice": .string(""),
        ])
    }

    func searchLibrary() {
        libraryActive = true
        let sections = LoomCompletion.browserSections(source: editor.text, data: editor.completion, query: libraryQuery, filter: libraryFilter)
        var entries: [(entry: LoomDocEntry, library: String?)] = []
        for section in sections {
            for entry in section.items where entries.count < Self.libraryLimit {
                entries.append((entry, section.imported ? nil : section.libraryName))
            }
        }
        libraryEntries = entries
        if !entries.contains(where: { $0.entry.qualifiedName == librarySelection }) {
            librarySelection = entries.first?.entry.qualifiedName ?? ""
        }
        publish()
    }

    static let libraryLimit = 160

    func insertLibrary(_ id: String) {
        guard let item = libraryEntries.first(where: { $0.entry.qualifiedName == id }) else { return }
        librarySelection = id
        editor.insert(item.entry.insertTemplate ?? item.entry.qualifiedName, importing: item.library)
        publish()
    }

    func libraryValue() -> Value {
        guard libraryActive else { return .record(["items": .list([]), "selected": .record([:]), "filter": .string(libraryFilter.rawValue)]) }
        let selected = libraryEntries.first { $0.entry.qualifiedName == librarySelection }?.entry
        let selection = librarySelection
        let items: [Value] = libraryEntries.map { item -> Value in
            var row: [String: Value] = [:]
            row["id"] = .string(item.entry.qualifiedName)
            row["name"] = .string(item.entry.name)
            row["kind"] = .string(item.entry.kind.badgeText)
            row["category"] = .string(item.entry.category)
            row["summary"] = .string(item.entry.summary)
            row["selected"] = .bool(item.entry.qualifiedName == selection)
            return .record(LoomRecord(row))
        }
        var chosen: [String: Value] = [:]
        if let entry = selected {
            chosen["id"] = .string(entry.qualifiedName)
            chosen["name"] = .string(entry.name)
            chosen["signature"] = .string(entry.signature)
            chosen["summary"] = .string(entry.summary)
            chosen["example"] = .string(entry.example ?? "")
            chosen["trust"] = .string(entry.trustDisplay ?? "")
        }
        var fields: [String: Value] = [:]
        fields["filter"] = .string(libraryFilter.rawValue)
        fields["items"] = .list(items)
        fields["selected"] = .record(LoomRecord(chosen))
        return .record(LoomRecord(fields))
    }

    func screenProject(_ key: String) -> Value {
        let id = LoomDeveloperKind.id(key)
        let screen = self.screen
        let draft = screens?.hasDraft(key) ?? false
        let phase = screens?.phase(of: key) ?? .stopped
        return .record([
            "key": .string(key), "kind": .string(LoomDeveloperKind.screen.rawValue), "kindTitle": .string(L.loomDeveloper.kindScreen),
            "name": .string(id), "pluginID": .string(screen?.group ?? ""), "folder": .string(""), "linked": .bool(false),
            "files": .list([.record(["path": .string(path), "current": .bool(true)])]),
            "file": .string(path), "dirty": .bool(dirty),
            "installed": .bool(screen?.overridden == true), "enabled": .bool(screen?.overridden == true),
            "overridden": .bool(screen?.overridden == true), "draft": .bool(draft),
            "canRevert": .bool(screen?.refusal == nil && (screen?.overridden == true || draft)),
            "readOnly": .bool(screen?.refusal != nil),
            "phase": .string(phase.rawValue), "access": .string(LoomDeveloperAccess.full.rawValue), "appAvailable": .bool(false),
            "grants": .list([]), "manifestName": .string(""), "version": .string(""), "manifestID": .string(""), "author": .string(""),
            "tree": .list(Self.tree([path], current: path)), "entries": .list([]), "points": .list([]), "catalog": .list([]),
            "recordNotice": .string(screen?.refusal ?? ""),
        ])
    }

    static func icon(_ path: String) -> String {
        if path == "plugin.json" { return "gearshape.fill" }
        if path.hasSuffix(".test.loom") { return "checkmark.diamond" }
        if path.hasSuffix(".loom") { return "chevron.left.forwardslash.chevron.right" }
        if path.hasSuffix(".mock.json") { return "testtube.2" }
        if path.hasSuffix(".json") { return "curlybraces" }
        if path.hasPrefix("assets/") { return "photo" }
        return "doc"
    }

    static func tree(_ paths: [String], current: String, dirty: Bool = false) -> [Value] {
        var rows: [Value] = []
        var groups: [String] = []
        for path in paths {
            let parts = path.split(separator: "/").map(String.init)
            for depth in 0..<max(0, parts.count - 1) {
                let group = parts[0...depth].joined(separator: "/")
                if !groups.contains(group) {
                    groups.append(group)
                    rows.append(.record(["kind": .string("group"), "id": .string("group:" + group), "path": .string(group), "name": .string(parts[depth]),
                                         "depth": .int(depth + 1), "icon": .string("folder.fill"), "current": .bool(false)]))
                }
            }
            rows.append(.record(["kind": .string("file"), "id": .string("file:" + path), "path": .string(path), "name": .string(parts.last ?? path),
                                 "depth": .int(parts.count), "icon": .string(icon(path)), "current": .bool(path == current), "dirty": .bool(dirty && path == current)]))
        }
        return rows
    }

    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

enum LoomDeveloperLoomLibrary {
    static func make(context: any AccountContextProtocol, window: Window?) -> (LoomLibraries, LoomNativeControlFactory, LoomDeveloperWorkspace) {
        let libraries = LoomLibraries([LoomTelegramLibraries.loomdev])
        let workspace = LoomDeveloperWorkspace(context: context, window: window)

        #if !APP_STORE
        libraries.implementAction("loomdev.decidePairing") { args, _ in
            guard args.count == 2 else { return }
            workspace.bridge?.decidePairing(ticket: args[0].text, allowed: args[1] == .bool(true))
        }
        libraries.implementAction("loomdev.removeTool") { args, _ in
            if let name = args.first?.asString { workspace.bridge?.remove(name) }
        }
        libraries.implementAction("loomdev.copyToolSetup") { args, _ in
            guard let client = args.first?.asString else { return }
            _ = LoomDeveloperMCPLaunch.copy(client)
        }
        libraries.implementAction("loomdev.addToClaude") { _, _ in
            let result = LoomDeveloperMCPLaunch.addToClaudeDesktop()
            LoomDeveloperMCPLaunch.claudeAdded = result == .added || result == .alreadyAdded
            workspace.publish()
            switch result {
            case .added: workspace.showToast(L.loomDeveloper.toolSetupClaudeAdded, undo: false)
            case .alreadyAdded: workspace.showToast(L.loomDeveloper.toolSetupClaudeAlready, undo: false)
            case .notInstalled: workspace.showToast(L.loomDeveloper.toolSetupClaudeMissing, undo: false)
            case .unreadable, .failed: workspace.showToast(L.loomDeveloper.toolSetupClaudeFailed, undo: false)
            }
        }
        #endif
        libraries.implementSource("loomdev.state") { _, _, update in
            let id = UUID()
            workspace.listeners[id] = update
            update(workspace.state())
            return { workspace.listeners[id] = nil }
        }
        func perform(_ body: () throws -> Void) {
            do {
                try body()
                workspace.notice = ""
            } catch {
                workspace.notice = workspace.describe(error)
            }
            workspace.publish()
        }
        libraries.implementAction("loomdev.newProject") { args, _ in
            perform {
                let project = try workspace.projects.create(kind: args[0].text, name: args[1].text)
                workspace.history.createdProject(L.loomDeveloper.undoNewProject(project.name), project: project)
                workspace.open(project.key)
            }
        }
        libraries.implementAction("loomdev.openProject") { args, _ in
            workspace.open(args[0].text)
        }
        libraries.implementAction("loomdev.closeProject") { _, _ in
            workspace.save()
            workspace.key = nil
            workspace.publish()
        }
        libraries.implementAction("loomdev.linkFolder") { _, _ in
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                perform {
                    let known = workspace.projects.project(url.standardizedFileURL.path) != nil
                    let project = try workspace.projects.link(url)
                    if !known { workspace.history.createdProject(L.loomDeveloper.undoOpenFolder(project.name), project: project) }
                    workspace.open(project.key)
                }
            }
            if let window = workspace.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
        }
        libraries.implementAction("loomdev.duplicate") { args, _ in
            perform {
                let project = try workspace.projects.duplicate(args[0].text)
                workspace.history.createdProject(L.loomDeveloper.undoDuplicate(project.name), project: project)
                workspace.open(project.key)
            }
        }
        libraries.implementAction("loomdev.rename") { args, _ in
            perform {
                try workspace.history.files(L.loomDeveloper.undoRenameProject, key: args[0].text, paths: ["plugin.json"]) {
                    _ = try workspace.projects.rename(args[0].text, to: args[1].text)
                }
                if workspace.key == args[0].text, workspace.path == "plugin.json" { workspace.load() }
            }
        }
        libraries.implementAction("loomdev.delete") { args, _ in
            let key = args[0].text
            perform {
                let name = workspace.projects.project(key)?.name ?? (key as NSString).lastPathComponent
                if workspace.key == key { workspace.save() }
                try workspace.history.deleteProject(L.loomDeveloper.undoDelete(name), key: key)
                if workspace.key == key { workspace.key = nil }
                workspace.showToast(L.loomDeveloper.toastDeleted(name), undo: true)
            }
        }
        libraries.implementAction("loomdev.reveal") { args, _ in
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: args[0].text, isDirectory: true)])
        }
        libraries.implementAction("loomdev.export") { args, _ in
            let key = args[0].text
            workspace.save()
            guard workspace.projects.access(key) != .app else {
                workspace.notice = L.loomDeveloper.appNotice
                workspace.publish()
                return
            }
            guard let project = workspace.projects.project(key) else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = DraftNames.file(project.name) + ".loomplugin"
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                perform { try workspace.projects.exportArchive(key).write(to: url, options: .atomic) }
            }
            if let window = workspace.window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
        }
        libraries.implementAction("loomdev.install") { args, _ in
            workspace.save()
            workspace.runner.run(args[0].text)
        }
        libraries.implementAction("loomdev.uninstall") { args, _ in
            workspace.runner.uninstall(args[0].text)
        }
        libraries.implementAction("loomdev.openFile") { args, _ in
            workspace.openFile(args[0].text)
        }
        libraries.implementAction("loomdev.save") { _, _ in
            workspace.save(announce: true)
        }
        libraries.implementAction("loomdev.undo") { _, _ in
            workspace.save()
            workspace.history.undo()
        }
        libraries.implementAction("loomdev.redo") { _, _ in
            workspace.save()
            workspace.history.redo()
        }
        libraries.implementAction("loomdev.renameFile") { args, _ in
            guard let key = workspace.key else { return }
            let from = args[0].text
            let name = args[1].text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let to = ((from as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
            perform {
                if workspace.path == from { workspace.save() }
                try workspace.history.files(L.loomDeveloper.undoRenameFile((from as NSString).lastPathComponent), key: key, paths: [from, to]) {
                    try workspace.projects.renameFile(key, from: from, to: to)
                }
                if workspace.path == from { workspace.openFile(to) }
            }
        }
        libraries.implementAction("loomdev.duplicateFile") { args, _ in
            guard let key = workspace.key else { return }
            let path = args[0].text
            perform {
                workspace.save()
                let copy = try workspace.projects.duplicateFile(key, path: path)
                workspace.history.recordFiles(L.loomDeveloper.undoDuplicate((copy as NSString).lastPathComponent), key: key,
                                              before: [copy: nil], after: workspace.projects.snapshot(key, paths: [copy]))
                workspace.openFile(copy)
            }
        }
        libraries.implementAction("loomdev.addDocument") { args, _ in
            guard let key = workspace.key else { return }
            perform {
                let path = try workspace.projects.addDocument(key, name: args[0].text.isEmpty ? "page" : args[0].text)
                workspace.history.recordFiles(L.loomDeveloper.undoNewFile((path as NSString).lastPathComponent), key: key,
                                              before: [path: nil], after: workspace.projects.snapshot(key, paths: [path]))
                workspace.openFile(path)
            }
        }
        libraries.implementAction("loomdev.removeFile") { args, _ in
            guard let key = workspace.key else { return }
            let path = args[0].text
            let name = (path as NSString).lastPathComponent
            perform {
                if workspace.path == path { workspace.save() }
                try workspace.history.files(L.loomDeveloper.undoDelete(name), key: key, paths: [path]) {
                    try workspace.projects.removeFile(key, path: path)
                }
                if workspace.path == path { workspace.openFile("plugin.json") }
                workspace.showToast(L.loomDeveloper.toastDeleted(name), undo: true)
            }
        }
        libraries.implementAction("loomdev.run") { _, _ in
            workspace.run()
        }
        libraries.implementAction("loomdev.stop") { _, _ in
            workspace.active?.stop()
        }
        libraries.implementAction("loomdev.openScreen") { args, _ in
            guard workspace.screens != nil else { return }
            workspace.open(LoomDeveloperScreenRunner.key(args[0].text))
        }
        libraries.implementAction("loomdev.revert") { _, _ in
            workspace.revert()
        }
        libraries.implementAction("loomdev.discardDraft") { _, _ in
            workspace.discardDraft()
        }
        workspace.installPreviewActions(libraries)
        libraries.implementAction("loomdev.openDemo") { args, _ in
            workspace.open(LoomDeveloperDemoRunner.key(args[0].text))
        }
        libraries.implementAction("loomdev.downloadDemos") { _, _ in
            workspace.demos.refresh()
        }
        libraries.implementAction("loomdev.duplicateDemo") { _, _ in
            guard let key = workspace.key, workspace.kind == .demo else { return }
            perform {
                let project = try workspace.demos.duplicate(key, into: workspace.projects)
                workspace.history.createdProject(L.loomDeveloper.undoDuplicate(project.name), project: project)
                workspace.open(project.key)
            }
        }
        libraries.implementAction("loomdev.searchLibrary") { args, _ in
            workspace.libraryQuery = args.first?.text ?? ""
            if args.count > 1, let filter = LoomBrowserFilter(rawValue: args[1].text) { workspace.libraryFilter = filter }
            workspace.searchLibrary()
        }
        libraries.implementAction("loomdev.selectLibrary") { args, _ in
            workspace.librarySelection = args[0].text
            workspace.publish()
        }
        libraries.implementAction("loomdev.insertLibrary") { args, _ in
            workspace.insertLibrary(args[0].text)
        }
        libraries.implementAction("loomdev.fetchScreens") { _, _ in
            LoomDeveloperHooks.fetchScreens? { [weak workspace] in
                workspace?.screenList = nil
                workspace?.publish()
            }
        }
        libraries.implementAction("loomdev.setAccess") { args, _ in
            guard let key = workspace.key else { return }
            if args[0].text == "manual" {
                perform {
                    try workspace.projects.returnToManual(key)
                    if workspace.runner.runningKey == key { workspace.runner.stop() }
                    workspace.configureCompletion()
                }
                return
            }
            guard let access = LoomDeveloperAccess(rawValue: args[0].text) else { return }
            workspace.history.settings(L.loomDeveloper.undoAccess, key: key) { workspace.runner.setAccess(access, for: key) }
            workspace.configureCompletion()
        }
        libraries.implementAction("loomdev.setGrant") { args, _ in
            guard let key = workspace.key else { return }
            workspace.history.settings(L.loomDeveloper.undoPermission(args[0].text), key: key) {
                workspace.runner.setGrant(args[0].text, allowed: args[1].isTruthy, for: key)
            }
        }
        libraries.implementAction("loomdev.setManifestName") { args, _ in
            workspace.editManifest(L.loomDeveloper.undoField(L.loomDeveloper.fieldName)) { $0.name = args[0].text }
        }
        libraries.implementAction("loomdev.setManifestField") { args, _ in
            let field = args[0].text
            guard ["name", "version", "author"].contains(field) else { return }
            let value = args[1].text.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = field == "name" ? L.loomDeveloper.fieldName : (field == "version" ? L.loomDeveloper.fieldVersion : L.loomDeveloper.fieldAuthor)
            workspace.editManifest(L.loomDeveloper.undoField(label)) { form in
                switch field {
                case "name": form.name = value
                case "version": form.version = value
                default: form.setAuthor(value)
                }
            }
        }
        libraries.implementAction("loomdev.togglePermission") { args, _ in
            workspace.editManifest(L.loomDeveloper.undoPermission(args[0].text)) { $0.toggle(permission: args[0].text) }
        }
        libraries.implementAction("loomdev.toggleRequired") { args, _ in
            workspace.editManifest(L.loomDeveloper.undoPermission(args[0].text)) { $0.toggleRequired(args[0].text) }
        }
        libraries.implementAction("loomdev.addEntry") { args, _ in
            workspace.editManifest(L.loomDeveloper.undoAddEntry(args[0].text)) { $0.addEntry(point: args[0].text, title: "") }
        }
        libraries.implementAction("loomdev.removeEntry") { args, _ in
            workspace.editManifest(L.loomDeveloper.undoRemoveEntry(args[0].text)) { $0.removeEntry(args[0].text) }
        }
        libraries.implementAction("loomdev.revealDiagnostic") { args, _ in
            let index = args[0].asInt ?? -1
            let diagnostics = workspace.active?.diagnostics ?? []
            guard diagnostics.indices.contains(index) else { return }
            let diagnostic = diagnostics[index]
            if workspace.kind == .addon, diagnostic.file != workspace.path, workspace.projects.paths(workspace.key ?? "").contains(diagnostic.file) {
                workspace.openFile(diagnostic.file)
            }
            if diagnostic.line > 0 { workspace.editor.reveal(line: diagnostic.line, column: diagnostic.column) }
        }
        libraries.implementAction("loomdev.clearLog") { _, _ in
            workspace.active?.clearLog()
        }
        libraries.implementAction("loomdev.dictator") { args, _ in
            guard let window = workspace.window, let action = args.first?.text, ["install", "open", "settings"].contains(action) else { return }
            LoomDeveloperHooks.dictatorAction?(workspace.context, window, action)
        }

        let media: LoomNativeControlFactory = { element, _ in
            switch element.style.image {
            case "loomdev:editor": return LoomDeveloperHostedView(workspace.editor)
            case "loomdev:assistant": return LoomDeveloperHostedView(workspace.assistant)
            case "loomdev:preview": return workspace.previewPane.map { LoomDeveloperHostedView($0) }
            default: return nil
            }
        }
        return (libraries, media, workspace)
    }
}

private enum DraftNames {
    static func file(_ name: String) -> String {
        let allowed = name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let text = String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return text.isEmpty ? "plugin" : text
    }
}
