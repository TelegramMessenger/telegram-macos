import Cocoa
import LoomAppKit; import FoundationUtils
import TelegramContext
import InputDataUI
import AssistantStudio
import Localization
import LoomCompiler
import LoomCore
import LoomTelegramAPI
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

public struct LoomDeveloperDictatorState: Equatable, Encodable {
    public let supported: Bool, installed: Bool, running: Bool, enabled: Bool, ready: Bool
    public let task: String, progress: Int, error: String

    public init(supported: Bool, installed: Bool, running: Bool, enabled: Bool, ready: Bool, task: String, progress: Int, error: String) {
        (self.supported, self.installed, self.running, self.enabled, self.ready) = (supported, installed, running, enabled, ready)
        (self.task, self.progress, self.error) = (task, progress, error)
    }
}

public enum LoomDeveloperHooks {
    public static var externalToolsEnabled = false
    public static var runHost: ((any AccountContextProtocol) -> LoomDeveloperRunHost?)?
    public static var makeAssistant: ((any AccountContextProtocol, Window, LoomDeveloperAssistantRequest) -> LoomScreenHost?)?
    public static var dictatorState: (() -> Signal<LoomDeveloperDictatorState, NoError>)?
    public static var dictatorAction: ((any AccountContextProtocol, Window, String) -> Void)?
    public static var linkStudioProject: ((any AccountContextProtocol, String?, URL?, @escaping ([String], [String: Data], [String: Data]) -> Void) -> Void)?
    public static var screens: (() -> LoomDeveloperScreenHost?)?
    public static var screenCompletion: (() -> LoomCompletionData)?
    public static var fetchScreens: ((@escaping () -> Void) -> Void)?
    public static var screenTool: ((String, [String: Any], @escaping ([String: Any]) -> Void) -> Void)?
    public static var appTool: ((String, [String: Any], @escaping ([String: Any]) -> Void) -> Void)?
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

private final class LoomDeveloperAssistantControl: LoomNativeControl {
    let view: NSView
    private let controller: LoomScreenHost
    private var didRequestFocus = false

    init(_ controller: LoomScreenHost) {
        self.controller = controller
        self.view = controller.view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard !didRequestFocus else { return }
        didRequestFocus = true
        focusInput()
        DispatchQueue.main.async { [weak self] in self?.focusInput() }
    }

    private func focusInput() {
        guard let window = view.window else { return }
        let inner = (controller as? LoomNavigationHost)?.controller ?? controller
        guard let responder = inner.firstResponder() ?? controller.firstResponder(), window.firstResponder !== responder else { return }
        window.makeFirstResponder(responder)
    }
}

private final class LoomDeveloperFeedbackLocalization: LoomEnvironment {
    func localized(_ key: String) -> String { translate(key: key, []) }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        translate(key: key, args.map(\.text))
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
    private(set) var assistantController: LoomScreenHost?
    private var assistantRevision = 0
    private var stopObservingTools: (() -> Void)?

    weak var window: Window?
    var key: String?
    var path = "plugin.json"
    var skin: SkinProject? { didSet { TelegramSkins.shared.project = skin } }
    var dirty = false { didSet { skin?.dirty = dirty } }
    var notice = "" { didSet { noticeRecord = .null } }
    private var noticeRecord: Value = .null
    var assistantKey: String?
    var listeners: [UUID: (Value) -> Void] = [:]
    var pendingSave: DispatchWorkItem?
    let history: LoomDeveloperHistory
    private static let feedbackDocument = try? LoomScreenSource.bundled(id: "developer.workspace.feedback", bundle: .module).bundledDocument()
    private lazy var feedbackRuntime = Self.feedbackDocument.map {
        LoomRuntime(document: $0, environment: LoomDeveloperFeedbackLocalization(), trust: .app)
    }
    private var toast: Value = .null
    private var toastRevision = 0
    private var flash: Value = .null
    private var flashRevision = 0
    var screenList: Value?
    var previewPane: LoomPreviewPane?
    var previewKey: String?
    var libraryQuery = ""
    var libraryFilter = LoomBrowserFilter.all
    private var libraryRevision = 0
    private var libraryValue: Value = .record(["items": .list([]), "revision": .int(0)])
    var libraryEntries: [(entry: LoomDocEntry, library: String?)] = []
    private var docsRevision = 0
    private var docsValue: Value = .record(["query": .string(""), "items": .list([]), "revision": .int(0)])
    private var docValue: Value = .null
    var dictator: LoomDeveloperDictatorState?
    let dictatorDisposable = MetaDisposable()

    init(context: any AccountContextProtocol) {
        self.context = context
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
        #if !APP_STORE
        stopObservingTools = LoomDeveloperTools.shared.observe { [weak self] in self?.publish() }
        #endif
    }

    deinit {
        pendingSave?.cancel()
        dictatorDisposable.dispose()
        stopObservingTools?()
    }

    func attach(_ window: Window) {
        self.window = window
        window.isDocumentEdited = dirty
        if let dictatorState = LoomDeveloperHooks.dictatorState {
            dictatorDisposable.set((dictatorState() |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.dictator = state
                self?.publish()
            }))
        }
        if key != nil { refreshPreview(restart: true) }
        publish()
    }

    func detach() {
        if skin != nil { skin = nil; key = nil; dirty = false }
        if dirty { load() }
        window = nil
        listeners.removeAll()
        dictatorDisposable.set(nil)
        previewPane?.release()
        previewPane?.removeFromSuperview()
        previewPane = nil
        previewKey = nil
        assistantController?.view.removeFromSuperview()
        assistantController = nil
        assistantKey = nil
        editor.removeFromSuperview()
    }

    var project: LoomDeveloperProject? { kind == .addon ? key.flatMap { projects.project($0) } : nil }

    var kind: LoomDeveloperKind { key.map(LoomDeveloperKind.of) ?? .addon }

    var active: LoomDeveloperKindRunner? {
        switch kind {
        case .addon: return runner
        case .screen: return screens
        case .demo: return demos
        case .skin: return nil
        }
    }

    var screen: LoomDeveloperScreen? {
        guard kind == .screen, let key else { return nil }
        return screens?.host.screen(LoomDeveloperKind.id(key))
    }

    func publish() {
        refreshAssistant()
        if !listeners.isEmpty {
            let value = state()
            for listener in listeners.values { listener(value) }
        }
    }

    func open(_ key: String, check: Bool = true) { open(key, check: check, skin: nil) }

    func open(_ key: String, check: Bool = true, skin: SkinProject?) {
        guard (LoomDeveloperKind.of(key) == .skin) == (skin != nil) else { return }
        if dirty, self.skin != nil { return save { [weak self] in self?.open(key, check: check, skin: skin) } }
        save()
        guard !dirty else { return }
        self.skin = skin
        self.key = key
        switch kind {
        case .skin: path = skin?.entry ?? ""
        case .addon: path = "plugin.json"
        case .screen, .demo: path = LoomDeveloperKind.id(key) + ".loom"
        }
        notice = ""
        load()
        refreshPreview()
        if check { active?.check(key) }
    }

    func text() -> String {
        guard let key else { return "" }
        switch kind {
        case .addon: return (try? projects.read(key, path: path)) ?? ""
        case .screen: return screens?.text(key) ?? ""
        case .demo: return demos.text(key)
        case .skin: return skin?.files[path] ?? ""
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
        editor.isEditable = kind == .skin || kind == .addon || (kind == .screen && screen?.refusal == nil)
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
        if let skin, skin.files[path] == nil { return }
        if dirty, skin != nil { return save { [weak self] in self?.openFile(path) } }
        save()
        guard !dirty else { return }
        self.path = path
        load()
    }

    func save(announce: Bool = false, then: (() -> Void)? = nil) {
        guard let key, dirty else {
            if announce, key != nil {
                showFlash((path as NSString).lastPathComponent)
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
                history.recordScreenDraft(undoTitle("saveScreen", .string(LoomDeveloperKind.id(key))), key: key, before: before, after: screens.draftText(key))
                dirty = false
                window?.isDocumentEdited = false
            case .skin:
                guard let skin, editor.isEditable else { return }
                editor.isEditable = false
                TelegramSkins.shared.save(skin, path: path, text: editor.text) { [weak self] error in
                    guard let self, self.key == key else { return }
                    self.editor.isEditable = true
                    self.showFlash(name, failure: error)
                    self.publish()
                    if error == nil { then?() }
                }
                return
            case .demo: return
            }
            notice = ""
            showFlash(name)
        } catch {
            showFlash(name, failure: describe(error))
            notice = ""
            noticeRecord = flash
        }
        publish()
    }

    func undoTitle(_ change: String, _ value: Value) -> String {
        feedbackRuntime?.handle("undo", [.string(change), value])
        return feedbackRuntime?.value(of: "text")?.asString ?? ""
    }

    func showFlash(_ file: String, failure: String? = nil) {
        flashRevision += 1
        flash = ["file": .string(file), "failure": failure.map(Value.string) ?? .null, "revision": .int(flashRevision), "time": .double(ProcessInfo.processInfo.systemUptime)]
    }

    func showToast(_ outcome: String, value: Value = .string("")) {
        toastRevision += 1
        toast = ["outcome": .string(outcome), "value": value, "revision": .int(toastRevision), "time": .double(ProcessInfo.processInfo.systemUptime)]
    }

    func applied(_ step: LoomDeveloperHistory.Step) {
        defer { showToast(step.isUndo ? "undo" : "redo", value: .string(step.title)); publish() }
        if case let .screenDraft(changedKey, _, _) = step.change {
            if key == changedKey { load() }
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
            if runner.runningKey != key { runner.check(key) }
        }
    }

    func recordAssistantChange(_ written: [String], before: [String: Data], after: [String: Data], key: String) {
        guard !written.isEmpty else { return }
        func snapshot(_ source: [String: Data]) -> [String: Data?] {
            Dictionary(written.map { ($0, source[$0]) }, uniquingKeysWith: { first, _ in first })
        }
        let paths: Value = .list(written.map(Value.string))
        history.recordFiles(undoTitle("assistantFiles", paths), key: key, before: snapshot(before), after: snapshot(after))
        if self.key == key, written.contains(path), !dirty { load() }
        showToast("assistantFiles", value: paths)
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

    func showNotice(_ code: String, _ value: String? = nil) {
        notice = ""
        noticeRecord = .record(["code": .string(code), "value": value.map(Value.string) ?? .null])
    }

    var editedCopyTitle: String? {
        guard kind == .addon, let key else { return nil }
        return runner.editedCopy(key).flatMap(LoomDeveloperEditedCopy.title)
    }

    func showReadOnly(_ text: String, changesOf title: String) {
        save()
        editor.setText(text, language: .plain)
        editor.isEditable = false
        editor.changedLines = []
        dirty = false
        window?.isDocumentEdited = false
        showNotice("changes", title)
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
        let name = kind == .addon ? project?.name ?? "" : LoomDeveloperKind.id(key)
        feedbackRuntime?.handle("assistant", [.string(name), editedCopyTitle.map(Value.string) ?? .null])
        let title = feedbackRuntime?.value(of: "text")?.asString ?? ""
        let request = LoomDeveloperAssistantRequest(
            key: "loom-developer:" + key,
            title: title,
            chipLabel: title,
            context: { [weak self] in self?.assistantContext() },
            run: { [weak self] in self?.run() },
            stop: { [weak self] in self?.active?.stop() },
            newChat: { [weak self] in
                DispatchQueue.main.async {
                    self?.assistantKey = nil
                    self?.publish()
                }
            },
            greeting: feedbackRuntime?.value(of: "greeting")?.asString
        )
        guard let previousSize = assistantController?.view.bounds.size ?? feedbackRuntime?.pointSize(of: "assistantSize") else { return }
        assistantController?.view.removeFromSuperview()
        assistantController = nil
        assistantRevision += 1
        guard let controller = make(context, window, request) else { return }
        let frame = CGRect(origin: .zero, size: previousSize)
        controller.loadViewIfNeeded(frame)
        controller.view.frame = frame
        controller.view.wantsLayer = true
        controller.view.layer?.masksToBounds = true
        controller.viewWillAppear(false)
        assistantController = controller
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
        history.recordScreenDraft(undoTitle("discardDraft", .string(LoomDeveloperKind.id(key))), key: key, before: before, after: nil)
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
            history.recordScreenDraft(undoTitle("assistantScreen", .string(LoomDeveloperKind.id(key))), key: key, before: before, after: screens.draftText(key))
            load()
            showToast("assistantScreen", value: .string(LoomDeveloperKind.id(key)))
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
        let list = projects.list().map { item -> Value in
            ["key": .string(item.key), "name": .string(item.name), "pluginID": .string(item.pluginID), "linked": .bool(item.linked),
             "installed": .bool(runner.record(item.key) != nil), "access": .string(projects.access(item.key).rawValue)]
        }
        let active = self.active
        var root: [String: Value] = [
            "templates": (try? LoomValueEncoder.encode(LoomDeveloperProjects.templates)) ?? [], "projects": .list(list),
            "project": [:], "diagnostics": (try? LoomValueEncoder.encode(active?.diagnostics ?? [])) ?? [],
            "runnerPhase": active.map { .string($0.phase.rawValue) } ?? .null,
            "addonRunner": .record(["key": runner.runningKey.map(Value.string) ?? .null, "phase": .string(runner.phase.rawValue)]),
            "log": .list((active?.log ?? []).map { line in
                .record(["time": .double(line.time.timeIntervalSince1970), "text": .string(line.text), "error": .bool(line.isError)])
            }),
            "journal": .list([]),
            "notice": noticeRecord.isNull ? .string(notice) : noticeRecord,
            "toast": toast, "flash": flash, "observedAt": .double(ProcessInfo.processInfo.systemUptime),
            "assistantRevision": .int(assistantRevision), "screens": screenListValue(), "screensAvailable": .bool(screens != nil),
            "demos": demosValue(), "library": libraryValue, "docs": docsValue, "doc": docValue, "preview": previewValue(),
            "assistant": (try? LoomValueEncoder.encode(dictator)) ?? .null,
        ]
        #if !APP_STORE
        root["bridge"] = LoomDeveloperTools.shared.state
        #endif
        guard let key else { return .record(LoomRecord(root)) }
        let id = LoomDeveloperKind.id(key)
        var fields: [String: Value] = ["key": .string(key), "kind": .string(kind.rawValue), "file": .string(path), "dirty": .bool(dirty)]
        if kind != .addon {
            let title = skin?.name ?? (kind == .demo ? demos.page(key)?.title : id)
            fields["name"] = title.map(Value.string) ?? .null
            fields["paths"] = .list((skin?.files.keys.sorted() ?? [path]).map(Value.string))
            fields["phase"] = .string((active?.phase(of: key) ?? .stopped).rawValue)
            if kind != .skin { fields["access"] = .string(LoomDeveloperAccess.full.rawValue) }
            if kind == .screen {
                fields["overridden"] = .bool(screen?.overridden == true)
                fields["draft"] = .bool(screens?.hasDraft(key) ?? false)
                fields["refusal"] = screen?.refusal.map(Value.string) ?? .null
                syncDiagnostics()
            } else { fields["id"] = .string(id) }
            root["project"] = .record(LoomRecord(fields))
            return .record(LoomRecord(root))
        }
        guard let project else { return .record(LoomRecord(root)) }
        let record = runner.record(key), form = try? projects.manifestForm(key)
        let grants = (form?.permissions ?? []).map { permission -> Value in
            .record(["id": .string(permission.id), "required": .bool(permission.required), "reason": .string(permission.reason)])
        }
        let entries = (form?.entries ?? []).map { entry -> Value in
            .record(["id": .string(entry["id"] as? String ?? ""), "point": .string(entry["point"] as? String ?? ""), "title": .string(entry["title"] as? String ?? "")])
        }
        let catalog: [Value] = StudioManifestForm.catalog.map { entry in
            .record(["id": .string(entry.id), "summary": .string(entry.summary)])
        }
        fields.merge([
            "name": .string(project.name), "pluginID": .string(project.pluginID), "paths": .list(projects.paths(key).map(Value.string)),
            "installed": .bool(record != nil), "access": .string(runner.access(key).rawValue), "appAvailable": .bool(LoomPluginRecord.allowsAppTrust),
            "grants": .list(grants), "denied": .list(runner.deniedGrants(key).map(Value.string)), "catalog": .list(catalog),
            "manifestName": .string(form?.name ?? ""), "version": .string(form?.version ?? ""), "manifestID": (form?.object["id"] as? String).map(Value.string) ?? .null,
            "author": .string(form?.object["author"] as? String ?? ""), "entries": .list(entries), "points": .list(StudioManifestForm.points.map(Value.string)),
            "recordNotice": .string(record?.notice ?? "")
        ]) { _, value in value }
        do { fields["toolManaged"] = .bool(try projects.checkedRunSettings(key).toolManaged) }
        catch { root["notice"] = .string(describe(error)) }
        root["project"] = .record(LoomRecord(fields))
        root["journal"] = .list(runner.journal(project.key).map { access in
            .record(["time": .double(access.time.timeIntervalSince1970), "permission": .string(access.permission),
                     "operation": .string(access.operation), "allowed": .bool(access.allowed)])
        })
        syncDiagnostics()
        return .record(LoomRecord(root))
    }

    func screenListValue() -> Value {
        if let screenList { return screenList }
        let value = Value.list((screens?.host.screens() ?? []).map { screen in
            .record(["id": .string(screen.id), "key": .string(LoomDeveloperScreenRunner.key(screen.id)), "group": .string(screen.group),
                     "note": screen.note.map(Value.string) ?? .null, "overridden": .bool(screen.overridden), "refusal": screen.refusal.map(Value.string) ?? .null])
        })
        screenList = value
        return value
    }

    func demosValue() -> Value {
        let pages = demos.pages.map { page -> Value in
            .record(["id": .string(page.id), "key": .string(LoomDeveloperDemoRunner.key(page.id)), "section": .string(page.section),
                     "title": .string(page.title), "summary": .string(page.summary)])
        }
        let (download, done, total): (String, Int, Int) = switch demos.download {
        case .idle: ("idle", 0, 0)
        case let .loading(completed, count): ("loading", completed, count)
        case .failed: ("failed", 0, 0)
        }
        return .record([
            "download": .string(download), "done": .int(done), "total": .int(total),
            "pages": .list(pages), "stale": .bool(demos.isStale), "repository": .string(LoomDemoCatalog.repository),
        ])
    }

    func searchLibrary() {
        let sections = LoomCompletion.browserSections(source: editor.text, data: editor.completion, query: libraryQuery, filter: libraryFilter)
        var entries: [(entry: LoomDocEntry, library: String?)] = []
        for section in sections {
            for entry in section.items where entries.count < Self.libraryLimit {
                entries.append((entry, section.imported ? nil : section.libraryName))
            }
        }
        libraryEntries = entries
        libraryRevision += 1
        let items = entries.map { item -> Value in
            let entry = item.entry
            return .record([
                "id": .string(entry.qualifiedName), "name": .string(entry.name), "kind": .string(entry.kind.rawValue),
                "category": .string(entry.category), "summary": .string(entry.summary), "signature": .string(entry.signature),
                "example": entry.example.map(Value.string) ?? .null,
            ])
        }
        libraryValue = .record(["items": .list(items), "revision": .int(libraryRevision)])
        publish()
    }

    static let libraryLimit = 160

    func searchDocs(_ query: String) {
        docsRevision += 1
        let revision = docsRevision
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hits = query.isEmpty ? [] : LoomAgentDocs.search(query, limit: 30)
            DispatchQueue.main.async {
                guard let self, self.docsRevision == revision else { return }
                let items = hits.map { hit -> Value in
                    .record(["id": .string(hit.id), "title": .string(hit.title), "kind": .string(hit.kind), "excerpt": .string(hit.excerpt)])
                }
                self.docsValue = .record(["query": .string(query), "items": .list(items), "revision": .int(revision)])
                self.publish()
            }
        }
    }

    func readDoc(_ id: String) {
        guard let section = LoomAgentDocs.section(id) else {
            docValue = .null
            publish()
            return
        }
        docValue = .record(["id": .string(id), "title": .string(section.title), "text": .string(section.text)])
        publish()
    }

    func insertLibrary(_ id: String) {
        guard let item = libraryEntries.first(where: { $0.entry.qualifiedName == id }) else { return }
        editor.insert(item.entry.insertTemplate ?? item.entry.qualifiedName, importing: item.library)
        publish()
    }

}

extension LoomDeveloperWorkspace: LoomWorkspaceEditing {
    var controls: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let workspace = self else { return nil }
            switch element.style.image {
            case "loomdev:editor": return LoomDeveloperHostedView(workspace.editor)
            case "loomdev:assistant": return workspace.assistantController.map(LoomDeveloperAssistantControl.init)
            case "loomdev:preview": return workspace.previewPane.map { LoomDeveloperHostedView($0) }
            default: return nil
            }
        }
    }

    func observeWorkspace(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = UUID()
        listeners[id] = update
        update(state())
        return { [weak self] in self?.listeners[id] = nil }
    }

    func execute(_ command: LoomWorkspaceCommand) {
        let workspace = self
        func perform(_ body: () throws -> Void) {
            do { try body(); workspace.notice = "" }
            catch { workspace.notice = workspace.describe(error) }
            workspace.publish()
        }
        func created(_ project: LoomDeveloperProject, _ change: String) {
            workspace.history.createdProject(workspace.undoTitle(change, .string(project.name)), project: project)
            workspace.open(project.key)
        }
        switch command {
        case let .pair(.setPreviewState, name, literal): perform { try workspace.previewPane?.setState(name, literal: literal) }
        case .operation(.clearEvents): previewPane?.clearEvents()
        case .operation(.reviewPermissions): previewPane?.reviewConsent()
        case .operation(.restartPreview): refreshPreview(restart: true)
        #if !APP_STORE
        case let .setToolsEnabled(on):
            LoomDeveloperTools.shared.setEnabled(on)
        case let .item(.removeTool, name): perform { try LoomDeveloperTools.shared.remove(name) }
        case let .item(.copyToolSetup, client): _ = LoomDeveloperMCPLaunch.copy(client)
        case .operation(.addToClaude):
            let result = LoomDeveloperMCPLaunch.addToClaudeDesktop()
            LoomDeveloperMCPLaunch.claudeAdded = result == .added || result == .alreadyAdded
            workspace.publish()
            switch result {
            case .added: workspace.showToast("setupAdded")
            case .alreadyAdded: workspace.showToast("setupAlreadyAdded")
            case .notInstalled: workspace.showToast("setupMissing")
            case .unreadable, .failed: workspace.showToast("setupFailed")
            }
        #else
        case .setToolsEnabled, .item(.removeTool, _), .item(.copyToolSetup, _), .operation(.addToClaude): break
        #endif
        case let .pair(.newProject, first, second):
            perform { created(try workspace.projects.create(kind: first, name: second), "newProject") }
        case let .item(.openProject, first): workspace.open(first)
        case .operation(.linkFolder):
            let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowsMultipleSelection: false)
            let host: PlatformPanelHost = workspace.window.map { .sheet(window: $0) } ?? .modal
            Platform.current.filePanels.open(request, host: host) { response in
                guard let url = response.value?.first else { return }
                perform {
                    let known = workspace.projects.project(url.standardizedFileURL.path) != nil
                    let project = try workspace.projects.link(url)
                    if known { workspace.open(project.key) } else { created(project, "openFolder") }
                }
            }
        case let .item(.duplicate, first):
            perform { created(try workspace.projects.duplicate(first), "duplicateProject") }
        case let .edit(.rename, first, second, title):
            perform {
                try workspace.history.files(title, key: first, paths: ["plugin.json"]) {
                    _ = try workspace.projects.rename(first, to: second)
                }
                if workspace.key == first, workspace.path == "plugin.json" { workspace.load() }
            }
        case let .pair(.delete, key, second):
            perform {
                let name: Value = workspace.projects.project(key).map { .string($0.name) } ?? .null
                if workspace.key == key { workspace.save() }
                try workspace.history.deleteProject(second, key: key)
                if workspace.key == key { workspace.key = nil }
                workspace.showToast("deletedProject", value: ["name": name, "key": .string(key)])
            }
        case let .item(.reveal, first): Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: first, isDirectory: true)])
        case let .pair(.export, key, second):
            workspace.save()
            guard workspace.projects.access(key) != .app else {
                workspace.showNotice("appAccess")
                workspace.publish()
                return
            }
            guard workspace.projects.project(key) != nil else { return }
            let request = PlatformSavePanelRequest(nameFieldStringValue: second)
            let host: PlatformPanelHost = workspace.window.map { .sheet(window: $0) } ?? .modal
            Platform.current.filePanels.save(request, host: host) { response in
                guard let url = response.value else { return }
                perform { try workspace.projects.exportArchive(key).write(to: url, options: .atomic) }
            }
        case let .item(.install, first):
            workspace.save()
            workspace.runner.run(first)
        case let .item(.uninstall, first): workspace.runner.uninstall(first)
        case let .item(.openFile, first): workspace.openFile(first)
        case .operation(.save): workspace.save(announce: true)
        case .operation(.undo):
            workspace.save()
            workspace.history.undo()
        case let .edit(.renameFile, from, second, title):
            guard let key = workspace.key else { return }
            let to = ((from as NSString).deletingLastPathComponent as NSString).appendingPathComponent(second)
            perform {
                if workspace.path == from { workspace.save() }
                try workspace.history.files(title, key: key, paths: [from, to]) {
                    try workspace.projects.renameFile(key, from: from, to: to)
                }
                if workspace.path == from { workspace.openFile(to) }
            }
        case let .item(.duplicateFile, path):
            guard let key = workspace.key else { return }
            perform {
                workspace.save()
                let copy = try workspace.projects.duplicateFile(key, path: path)
                workspace.history.recordFiles(workspace.undoTitle("duplicateFile", .string(copy)), key: key,
                                              before: [copy: nil], after: workspace.projects.snapshot(key, paths: [copy]))
                workspace.openFile(copy)
            }
        case let .item(.addDocument, first):
            guard let key = workspace.key else { return }
            perform {
                let path = try workspace.projects.addDocument(key, name: first)
                workspace.history.recordFiles(workspace.undoTitle("newFile", .string(path)), key: key,
                                              before: [path: nil], after: workspace.projects.snapshot(key, paths: [path]))
                workspace.openFile(path)
            }
        case let .pair(.removeFile, path, second):
            guard let key = workspace.key else { return }
            perform {
                if workspace.path == path { workspace.save() }
                try workspace.history.files(second, key: key, paths: [path]) {
                    try workspace.projects.removeFile(key, path: path)
                }
                if workspace.path == path { workspace.openFile("plugin.json") }
                workspace.showToast("deletedFile", value: .string(path))
            }
        case .operation(.run): workspace.run()
        case .operation(.stop): workspace.active?.stop()
        case let .item(.openScreen, first):
            guard workspace.screens != nil else { return }
            workspace.open(LoomDeveloperScreenRunner.key(first))
        case .operation(.revert): workspace.revert()
        case .operation(.discardDraft): workspace.discardDraft()
        case let .item(.openDemo, first): workspace.open(LoomDeveloperDemoRunner.key(first))
        case .operation(.downloadDemos): workspace.demos.refresh()
        case .operation(.duplicateDemo):
            guard let key = workspace.key, workspace.kind == .demo else { return }
            perform { created(try workspace.demos.duplicate(key, into: workspace.projects), "duplicateProject") }
        case let .pair(.searchLibrary, first, second):
            workspace.libraryQuery = first
            if let filter = LoomBrowserFilter(rawValue: second) { workspace.libraryFilter = filter }
            workspace.searchLibrary()
        case let .item(.insertLibrary, first): workspace.insertLibrary(first)
        case let .item(.searchDocs, first): workspace.searchDocs(first)
        case let .item(.readDoc, first): workspace.readDoc(first)
        case .operation(.fetchScreens):
            LoomDeveloperHooks.fetchScreens? { [weak workspace] in
                workspace?.screenList = nil
                workspace?.publish()
            }
        case let .pair(.setAccess, first, second):
            guard let key = workspace.key else { return }
            if first == "manual" {
                perform {
                    try workspace.projects.returnToManual(key)
                    if workspace.runner.runningKey == key { workspace.runner.stop() }
                    workspace.configureCompletion()
                }
                return
            }
            guard let access = LoomDeveloperAccess(rawValue: first) else { return }
            workspace.history.settings(second, key: key) { workspace.runner.setAccess(access, for: key) }
            workspace.configureCompletion()
        case let .setGrant(permission, allowed, title):
            guard let key = workspace.key else { return }
            workspace.history.settings(title, key: key) {
                workspace.runner.setGrant(permission, allowed: allowed, for: key)
            }
        case let .edit(.setManifestField, field, value, title):
            guard ["name", "version", "author"].contains(field) else { return }
            workspace.editManifest(title) { form in
                switch field {
                case "name": form.name = value
                case "version": form.version = value
                default: form.setAuthor(value)
                }
            }
        case let .pair(.togglePermission, first, second):
            workspace.editManifest(second) { $0.toggle(permission: first) }
        case let .pair(.toggleRequired, first, second):
            workspace.editManifest(second) { $0.toggleRequired(first) }
        case let .pair(.addEntry, first, second):
            workspace.editManifest(second) { $0.addEntry(point: first, title: "") }
        case let .pair(.removeEntry, first, second):
            workspace.editManifest(second) { $0.removeEntry(first) }
        case let .revealDiagnostic(index):
            let diagnostics = workspace.active?.diagnostics ?? []
            guard diagnostics.indices.contains(index) else { return }
            let diagnostic = diagnostics[index]
            if workspace.kind == .addon, diagnostic.file != workspace.path, workspace.projects.paths(workspace.key ?? "").contains(diagnostic.file) {
                workspace.openFile(diagnostic.file)
            }
            if diagnostic.line > 0 { workspace.editor.reveal(line: diagnostic.line, column: diagnostic.column) }
        case .operation(.clearLog): workspace.active?.clearLog()
        case let .item(.dictator, first):
            guard let window = workspace.window, ["install", "open", "settings"].contains(first) else { return }
            LoomDeveloperHooks.dictatorAction?(workspace.context, window, first)
        }
    }
}
