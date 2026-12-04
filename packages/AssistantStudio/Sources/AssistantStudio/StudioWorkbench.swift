import AppKit
import Foundation
import LoomCompiler
import LoomCore
import LoomPlugins
import LoomTelegramAPI
import LoomTools
@_spi(LoomTools) import LoomUI

public final class StudioWorkbench {
    public static var openAppBubble: ((StudioWorkbench, LoomEditorView, AssistantDropTarget) -> Bool)?

    public let studio: AssistantStudio
    public let session: StudioDeveloperSession
    public let pluginPanel: StudioPluginPanel
    public let bubble: StudioFloatingBubble
    public let adapter = StudioEditorAdapter()
    public private(set) weak var editor: LoomEditorView?
    private let captureImages: StudioFileImages

    static let placeholderPath = "assistant:start"
    static let placeholder = #"""
    VStack(spacing: 10, alignment: .leading) {
        Text("No project yet").font(size: 20, weight: .semibold)
        Text("Click the AI Assistant button in the toolbar to describe a plugin, or open the Plugin tab in the bottom panel to pick a starter.").font(size: 13).color(.secondary).fillWidth()
    }.padding(24).fillWidth()
    """#

    public init(studio: AssistantStudio, model: StudioModel, projectID: String? = nil) {
        self.studio = studio
        session = StudioDeveloperSession(studio: studio, model: model, projectID: projectID)
        pluginPanel = StudioPluginPanel(session: session)
        bubble = StudioFloatingBubble(session: session)
        captureImages = StudioFileImages(directory: studio.environment.renderDirectory)
        adapter.onShow = { [weak self] path, text in self?.show(path: path, text: text) }
    }

    public func configuration() -> LoomEditorConfiguration {
        var config = fileConfiguration(session.projectID == nil ? Self.placeholderPath : session.currentPath)
        config.attach = { [self] editor in self.attach(editor) }
        return config
    }

    public func attach(_ editor: LoomEditorView) {
        self.editor = editor
        adapter.attach(editor, path: session.projectID == nil ? Self.placeholderPath : session.currentPath)
        editor.setPluginPanel(pluginPanel.view)
        editor.toolbarActions = makeToolbarActions(for: editor)
        editor.onCaptureDayNight = { [weak self] in
            self?.session.capture()
        }
        editor.onFixTestFailure = { [weak self, weak editor] failing in
            guard let self, let editor else { return }
            let target = self.failingTestTarget(in: editor, failing: failing) ?? editor.assistantDefaultContextTarget()
            if let target {
                self.openAssistantBubble(in: editor, target: target)
            }
            self.session.fixFailures()
        }
        editor.onInvokeAssistant = { [weak self] editor, target in
            self?.openAssistantBubble(in: editor, target: target)
        }
        bubble.onClose = { [weak editor] in
            editor?.isAssistantBubbleActive = false
        }
        let previous = session.onChange
        session.onChange = { [weak self, weak editor] in
            previous?()
            guard let self, let editor else { return }
            self.syncEditorTests(editor)
            editor.refreshToolbar()
        }
        syncEditorTests(editor)
        editor.refreshToolbar()
        session.surface = adapter
    }

    public func openAssistantBubble(in editor: LoomEditorView, target: AssistantDropTarget) {
        session.attachContext(target)
        if let appBubble = StudioWorkbench.openAppBubble, appBubble(self, editor, target) {
            editor.isAssistantBubbleActive = true
            return
        }
        if bubble.isOpen && bubble.view.superview === editor && session.attachedContext?.id == target.id {
            bubble.close()
            editor.isAssistantBubbleActive = false
            return
        }
        bubble.open(in: editor, target: target)
        editor.isAssistantBubbleActive = true
    }

    private func failingTestTarget(in editor: LoomEditorView, failing: LoomEditorTestResult?) -> AssistantDropTarget? {
        guard let window = editor.window, let failing else { return nil }
        return AssistantDropTarget(
            id: "loom-test:\(failing.name)",
            zone: .testResult,
            chipLabel: "Failed · \(failing.name)",
            title: failing.name,
            symbol: "xmark.diamond",
            highlightRectInWindow: editor.convert(editor.bounds, to: nil),
            view: editor,
            window: window,
            conversationKey: "loom-editor:\(editor.title)",
            metadata: ["testName": failing.name, "location": failing.location, "error": failing.error],
            contextSummary: {
                "[Attached failing Loom test]\nTest: \(failing.name)\nLocation: \(failing.location)\nError:\n\(failing.error)"
            }
        )
    }

    private func makeToolbarActions(for editor: LoomEditorView) -> LoomEditorToolbarActions {
        LoomEditorToolbarActions(
            run: { [weak self, weak editor] in
                guard let self else { return }
                if let entry = self.primaryEntryID() {
                    self.pluginPanel.run(entry: entry)
                } else {
                    editor?.openPluginPanel()
                }
            },
            test: { [weak self, weak editor] in
                editor?.setBottomPanelVisible(true, animated: false)
                editor?.selectBottomTab("tests", revealPanel: true)
                self?.session.runTests()
            },
            build: { [weak self, weak editor] in
                editor?.openPluginPanel()
                self?.pluginPanel.trigger("button", [.string("build")])
            },
            export: { [weak self] in
                self?.pluginPanel.export()
            },
            install: { [weak self] in
                self?.session.install()
            },
            state: { [weak self] in
                self?.toolbarState() ?? LoomEditorToolbarState()
            }
        )
    }

    private func primaryEntryID() -> String? {
        guard let id = session.projectID,
              let json = session.studio.draftText(id, path: "plugin.json"),
              let form = try? StudioManifestForm(json: json) else { return nil }
        return form.entries.first?["id"] as? String
    }

    private func toolbarState() -> LoomEditorToolbarState {
        var state = LoomEditorToolbarState()
        guard let id = session.projectID else {
            state.run = .disabled
            state.test = .disabled
            state.build = .disabled
            state.export = .disabled
            state.install = .disabled
            return state
        }
        let busy = session.isBusy || session.streamer.isStreaming
        state.run = busy ? .running : .idle
        if session.phase == .checking {
            state.test = .running
        } else if !session.lastTests.isEmpty {
            let passed = session.lastTests.filter { $0["passed"] as? Bool == true }.count
            state.test = passed == session.lastTests.count ? .passed : .failed
            state.testSummary = "\(passed)/\(session.lastTests.count)"
        } else {
            state.test = .idle
        }
        state.build = busy ? .running : .idle
        state.export = session.lastExport != nil ? .passed : .idle
        let installed = session.studio.origin(of: id) != nil
        if session.studio.environment.allowsDraftInstallation {
            state.install = busy ? .running : (installed ? .passed : .idle)
        } else {
            state.install = .disabled
        }
        state.installTitle = installed ? "Installed" : "Install"
        return state
    }

    private func syncEditorTests(_ editor: LoomEditorView) {
        let mapped: [LoomEditorTestResult] = session.lastTests.map { test in
            let file = test["file"] as? String ?? ""
            let line = test["line"] as? Int ?? 0
            let loc = line > 0 ? "\(file):\(line)" : file
            return LoomEditorTestResult(
                name: test["name"] as? String ?? "",
                passed: test["passed"] as? Bool == true,
                location: loc,
                error: test["error"] as? String ?? ""
            )
        }
        let passed = mapped.filter(\.passed).count
        let summary = mapped.isEmpty ? "" : "\(passed)/\(mapped.count) passed"
        editor.updateTestResults(mapped, summary: summary, running: session.phase == .checking)
        editor.setTestCaptures(
            day: session.lastCaptures.day.map { StudioFileImages.prefix + $0 },
            night: session.lastCaptures.night.map { StudioFileImages.prefix + $0 },
            images: captureImages
        )
    }

    func show(path: String, text: String) {
        guard let editor else { return }
        editor.reconfigure(fileConfiguration(path, text: text), source: text)
    }

    public func fileConfiguration(_ path: String, text explicit: String? = nil) -> LoomEditorConfiguration {
        let themes: [(name: String, theme: LoomTheme)] = [("Day", .light), ("Night", .dark)]
        guard let id = session.projectID, path != Self.placeholderPath else {
            var config = LoomEditorConfiguration(title: "New Plugin", source: Self.placeholder, context: LoomUIContext(theme: .light, localize: { $0 }), themes: themes)
            config.trust = .user
            return config
        }
        let files = (try? studio.draftFiles(id)) ?? [:]
        let text = explicit ?? files[path].map { String(decoding: $0, as: UTF8.self) } ?? ""
        let metadata = LoomPluginPackage.metadataInputs(files)
        if (try? LoomPluginMetadata.require(metadata)) == nil { prepareMetadata(metadata, path: path) }
        studio.prepareMetadata(id)
        let manifest = files["plugin.json"].flatMap { $0.count <= 64 << 10 ? try? LoomPluginMetadata.decode(LoomPluginManifest.self, from: $0) : nil }
        let name = manifest?.name ?? id
        var completion = LoomCompletionData()
        LoomPluginEditor.addReference(to: &completion)
        guard DraftStore.allowedPath(path), path.hasPrefix("documents/"), path.hasSuffix(".loom"),
              let manifest, (try? manifest.validate()) != nil else {
            var config = LoomEditorConfiguration(title: "\(name) · \(path)", source: text, context: LoomUIContext(theme: .light, localize: { $0 }), completion: completion, themes: themes)
            config.trust = .user
            config.compilesSource = false
            config.validatesBeforePreview = true
            config.highlightsSyntax = path.hasSuffix(".loom")
            config.plainStatus = { source in Self.plainProblem(path: path, text: source) }
            return config
        }
        let document = manifest.documents.first { $0.value == path }?.key
        let entry = manifest.extensions.first { $0.document == document && !$0.point.background } ?? manifest.extensions.first { $0.document == document }
        let preview = LoomPluginGallery.preview(manifest: manifest, files: files, entryID: entry?.id, documentPath: path, storeID: "assistant-" + id,
                                                theme: .light, backend: StudioFixtureBackend(), simulatesApproval: false)
        var config = LoomEditorConfiguration(title: "\(name) · \(path)", source: text, context: preview.context, completion: completion,
                                             initialState: preview.initialState, themes: themes)
        config.trust = .user
        config.validatesBeforePreview = true
        config.images = preview.images
        config.moduleResolver = preview.moduleResolver
        config.sourceID = path
        let compile = studio.environment.compile
        let resolver = preview.moduleResolver
        config.isolatedCompiler = { source in try compile(source, path, resolver) }
        config.validate = { document in
            do {
                guard document.encoded().count <= 256 * 1024 else { return "Compiled document exceeds 256 KiB" }
                try LoomPluginRuntime.validate(document, manifest: manifest, documentID: entry?.document ?? "")
                return nil
            } catch {
                return (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
        return config
    }

    private func prepareMetadata(_ inputs: [Data], path: String) {
        LoomPluginMetadata.prepare(inputs) { [weak self] error in
            guard error == nil, let self, let editor = self.editor, self.adapter.path == path,
                  (try? LoomPluginMetadata.require(inputs)) != nil else { return }
            let text = editor.source
            editor.reconfigure(self.fileConfiguration(path, text: text), source: text)
        }
    }

    static func plainProblem(path: String, text: String) -> String? {
        if path == "plugin.json" {
            do { return try StudioManifestForm(json: text).problems.first } catch { return "\(error)" }
        }
        if path.hasSuffix(".json") {
            return LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 256 << 10, maxNodes: 32_768) == nil ? "\(path) is not valid JSON" : nil
        }
        return nil
    }

    public static func browserItems(studio: AssistantStudio, make: @escaping (String?) -> StudioWorkbench) -> [LoomEditorBrowserItem] {
        var items = [LoomEditorBrowserItem(
            title: "New plugin project",
            subtitle: "Ask AI Assistant or pick a starter in the Plugin panel",
            section: "Plugins",
            pluginID: "new"
        ) {
            make(nil).configuration()
        }]
        for id in studio.draftIDs {
            let name = (try? studio.draftFiles(id))?["plugin.json"].flatMap { StudioJSON.object($0)?["name"] as? String } ?? id
            items.append(LoomEditorBrowserItem(
                title: name,
                subtitle: id,
                section: "Plugins",
                pluginID: id,
                pluginContext: { [weak studio] in
                    guard let studio, let files = try? studio.draftFiles(id) else { return nil }
                    let manifest = files["plugin.json"].map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                    let fileList = files.keys.sorted().joined(separator: ", ")
                    return "[Attached Loom plugin from sidebar]\nPlugin: \(name) (\(id))\nFiles: \(fileList)\nManifest (plugin.json):\n```json\n\(String(manifest.prefix(2400)))\n```"
                }
            ) {
                make(id).configuration()
            })
        }
        return items
    }

    @discardableResult
    public static func present(studio: AssistantStudio, model: @escaping () -> StudioModel, configure: ((StudioWorkbench) -> Void)? = nil,
                               extraItems: [LoomEditorBrowserItem] = [], selecting projectID: String? = nil) -> NSWindow {
        let items = browserItems(studio: studio) { id in
            let workbench = StudioWorkbench(studio: studio, model: model(), projectID: id)
            configure?(workbench)
            return workbench
        }
        let selected = projectID.flatMap { id in items.firstIndex { $0.subtitle == id } } ?? 0
        return LoomEditorBrowserWindow.present(title: "Developer", items: items + extraItems, selected: selected, autosaveName: "LoomAssistantWorkbench", warmCapacity: 2)
    }
}
