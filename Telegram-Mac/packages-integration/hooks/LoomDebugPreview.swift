#if DEBUG
import AIAssistantUI
import AssistantStudio
import AssistantStudioEditor
import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import LocalAgent
import LoomUI
import LoomCore
import LoomTelegram
import LoomTools
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import SettingsUI
import InputDataUI

enum LoomDebugPreview {
    private static let disposable = MetaDisposable()

    static func canOpen(_ media: Media) -> Bool {
        guard let file = media as? TelegramMediaFile, let name = file.fileName else { return false }
        return LoomFile.canOpen(fileName: name)
    }

    static func open(context: AccountContext, media: Media) {
        guard let file = media as? TelegramMediaFile, let name = file.fileName, LoomFile.canOpen(fileName: name) else { return }
        disposable.set((context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { data in
            guard let bytes = MediaBoxContent.read(path: data.storagePath), let source = try? LoomFile.source(bytes, fileName: name) else { return }
            LoomDebugEditor.open(source: source, fileName: name)
        }))
    }
}

enum LoomDebugEditor {
    private static var monitor: PlatformObservation?
    private static let activeWorkbenches = NSMapTable<LoomEditorView, StudioWorkbench>.weakToWeakObjects()

    private static let themeExport = DispatchQueue(label: "loom-theme-export", qos: .utility)

    static func exportTheme(to directory: URL) {
        telegramLoomUI.refresh()
        let themes = LoomEditorTools.themes.map { entry -> (name: String, theme: LoomTheme) in
            var theme = entry.theme
            if let images = theme.images {
                theme.images = { name in
                    Thread.isMainThread ? images(name) : DispatchQueue.main.sync { images(name) }
                }
            }
            return (entry.name, theme)
        }
        let imageNames = LoomEditorTools.imageNames
        themeExport.async {
            LoomTheme.exportThemes(themes, to: directory, imageNames: imageNames)
        }
    }

    static func installLiveReload() {
        LoomScreenSource.developmentResolver = { telegramLoomUI.resolver }
        guard let root = checkoutRoot() else { return }
        let prelude = root.appendingPathComponent(LoomPrelude.repositoryPath)
        let families = root.appendingPathComponent(LoomPrelude.familiesRepositoryPath, isDirectory: true)
        let catalog = root.appendingPathComponent(LoomTelegramLibraries.repositoryPath)
        let libraries = LoomTelegramLibraries.registry()
        libraries.declare(TelegramReadLibrary.declaration)
        let registry = LoomLiveRegistry(root: root, prelude: LoomPrelude.telegram, preludePath: LoomPrelude.repositoryPath,
                                        preludeFamiliesPath: LoomPrelude.familiesRepositoryPath, libraries: libraries, readPrelude: {
            (try? String(contentsOf: prelude, encoding: .utf8)).map { LoomPrelude.expand(LoomPrelude.assemble($0, families: families)) }
        }, librariesPath: LoomTelegramLibraries.repositoryPath, readLibraries: {
            checkoutLibraries(catalog)
        }, readStrings: {
            checkoutStrings(root.appendingPathComponent("Telegram-Mac"))
        })
        LoomLiveRegistry.shared = registry
        TelegramSkins.shared.observeCheckout(root.appendingPathComponent("skins/OfficialSkins", isDirectory: true))
        LoomLiveStubs.shared = LoomLiveStubs(registry: registry, screenID: { call in
            (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.screenId
        }, report: { event, call in
            showStub(event, origin: call?.origin as? NSView)
        })
        LoomScreenSource.liveDocuments = (registry.revisions, registry.register)
        LoomScreenResolver.developmentPrelude = { registry.prelude }
        LoomModalChromeLiveReload.install()
    }

    private static func checkoutLibraries(_ catalog: URL) -> LoomLibraries? {
        guard let data = try? Data(contentsOf: catalog) else { return nil }
        do {
            let libraries = try LoomTelegramLibraries.registry(catalog: data)
            libraries.declare(TelegramReadLibrary.declaration)
            return libraries
        } catch {
            NSLog("Loom checkout %@: %@", LoomTelegramLibraries.repositoryPath, String(describing: error))
            return nil
        }
    }

    private static var lastStubToast: CFTimeInterval = 0

    private static func showStub(_ event: LoomLiveStubs.Event, origin: NSView?) {
        NSLog("%@", event.line)
        guard event.kind == .action || event.warning != nil else { return }
        DispatchQueue.main.async {
            let now = CACurrentMediaTime()
            guard now - lastStubToast > 1.5 else { return }
            let window = (origin?.window as? Window) ?? (NSApp.keyWindow as? Window) ?? (NSApp.mainWindow as? Window)
            guard let window else { return }
            lastStubToast = now
            LoomAppUI.toast(event.line, for: window)
        }
    }

    private static func checkoutRoot() -> URL? {
        if let path = ProcessInfo.processInfo.environment["TG_LOOM_SOURCE_ROOT"] {
            return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
        }
        for start in [URL(fileURLWithPath: #filePath).deletingLastPathComponent(), URL(fileURLWithPath: FileManager.default.currentDirectoryPath)] {
            var candidate = start
            while candidate.path != "/" {
                if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("packages/Loom/Package.swift").path) {
                    return candidate
                }
                candidate.deleteLastPathComponent()
            }
        }
        return nil
    }

    private static func checkoutStrings(_ root: URL) -> [String: [String: String]]? {
        guard let directories = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var edited: [String: [String: String]] = [:]
        for directory in directories where directory.pathExtension == "lproj" {
            let language = directory.deletingPathExtension().lastPathComponent
            let url = directory.appendingPathComponent("Localizable.strings")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if language == "en" {
                guard let changes = reloadEnglishCatalog(from: url) else { return nil }
                if !changes.isEmpty { edited[language] = changes }
                continue
            }
            let changes: [String: String]? = autoreleasepool {
                guard let table = try? LoomDirectoryHost.loadCheckoutStrings(url) else { return nil }
                let baseline = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language)
                    .map(LoomDirectoryHost.loadStrings) ?? [:]
                return table.filter { baseline[$0.key] != $0.value }
            }
            guard let changes else { continue }
            if !changes.isEmpty { edited[language] = changes }
        }
        return edited
    }

    static func checkoutLocalization(_ key: String) -> String? {
        guard let registry = LoomLiveRegistry.shared else { return nil }
        let language = appCurrentLanguage
        if let edited = registry.localized(key, language: language.primaryLanguage.languageCode) { return edited }
        if let secondary = language.secondaryLanguage, let edited = registry.localized(key, language: secondary.languageCode) { return edited }
        return nil
    }

    static func install() {
        LoomDemoBrowser.extendConfiguration = { config in
            config.demoTools?.agent = { agentTools }
        }
        LoomDemoBrowser.checkoutSource = { LoomLiveRegistry.shared?.checkoutSource(for: $0) }
        LoomEditorView.openAssistant = { editor in
            if let target = editor.assistantDefaultContextTarget() {
                openFloatingAssistant(for: editor, target: target, workbench: activeWorkbenches.object(forKey: editor))
            } else {
                openAssistant()
            }
        }
        LoomEditorView.openAssistantWithContext = { editor, target in
            openFloatingAssistant(for: editor, target: target, workbench: activeWorkbenches.object(forKey: editor))
        }
        StudioWorkbench.openAppBubble = { workbench, editor, target in
            activeWorkbenches.setObject(workbench, forKey: editor)
            return openFloatingAssistant(for: editor, target: target, workbench: workbench)
        }
        AIFloatingAssistant.contextTargetAdapter = { _, dropTarget in
            guard let window = dropTarget.window,
                  let editor = editorView(in: window) else {
                return nil
            }
            let workbench = activeWorkbenches.object(forKey: editor)
            let hostView = dropTarget.view ?? editor
            let rect = dropTarget.highlightRectInWindow.isEmpty ? hostView.convert(hostView.bounds, to: nil) : dropTarget.highlightRectInWindow
            return AIFloatingWindowTarget(
                key: dropTarget.id,
                peer: nil,
                title: dropTarget.title,
                place: dropTarget.zone.placeTitle,
                rect: rect,
                view: hostView,
                cornerRadius: dropTarget.cornerRadius,
                conversationKey: dropTarget.conversationKey ?? dropTarget.id,
                contextTarget: dropTarget,
                attach: { contents in
                    contents.attachment = makeDeveloperAttachment(target: dropTarget, editor: editor, workbench: workbench, contents: contents)
                    editor.isAssistantBubbleActive = true
                }
            )
        }
        DeveloperLoomTools.resetOverrides = { resetOverrides() }
        if let overrides = telegramLoomUI.resolver.directory {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exportTheme(to: overrides.appendingPathComponent("theme")) }
        }
        guard monitor == nil else { return }
        monitor = Platform.current.input.monitorLocal(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "l" || event.keyCode == 37 else { return event }
            openFront()
            return nil
        }
    }

    static func openFront() {
        guard let account = appDelegate?.activeContext(for: nil) else { return }
        let id = LoomScreenController.front?.screenId
        LoomDeveloperWindow.openScreen(context: account, id: id == "developer.workspace" ? nil : id)
    }

    static func openAssistant(projectID: String? = nil) {
        guard let account = appDelegate?.activeContext(for: nil) else { return }
        TelegramLoomPlugins.loadStudio(for: account) { studio in
            guard let studio else { return }
            openAssistant(studio: studio, projectID: projectID)
        }
    }

    private static func openAssistant(studio: AssistantStudio, projectID: String?) {
        let items = StudioWorkbench.browserItems(studio: studio) { id in
            let workbench = StudioWorkbench(studio: studio, model: makeAssistantModel(), projectID: id)
            DispatchQueue.main.async {
                if let editor = workbench.editor { activeWorkbenches.setObject(workbench, forKey: editor) }
            }
            return workbench
        }
        let window = LoomEditorBrowserWindow.present(title: "Developer", items: items, selected: StudioWorkbench.selectedItem(in: items, projectID: projectID),
                                                     autosaveName: "LoomAssistantWorkbench", warmCapacity: 2)
        DispatchQueue.main.async {
            if let editor = editorView(in: window), let target = editor.assistantDefaultContextTarget() {
                _ = openFloatingAssistant(for: editor, target: target, workbench: activeWorkbenches.object(forKey: editor))
            }
        }
    }

    @discardableResult
    private static func openFloatingAssistant(for editor: LoomEditorView, target: AssistantDropTarget, workbench: StudioWorkbench?) -> Bool {
        guard let account = appDelegate?.activeContext(for: nil) else { return false }
        let attachment = makeDeveloperAttachment(target: target, editor: editor, workbench: workbench, contents: nil)
        let opened = AIFloatingAssistant.open(for: account, with: target, attachment: attachment)
        if opened {
            editor.isAssistantBubbleActive = true
        }
        return opened
    }

    private static func makeDeveloperAttachment(target: AssistantDropTarget, editor: LoomEditorView, workbench: StudioWorkbench?, contents: AIAssistantChatContents?) -> AIAssistantAttachment {
        var commands: [AIAssistantAttachment.Command] = []
        if let workbench {
            commands.append(AIAssistantAttachment.Command(text: "tests", description: "Run Loom plugin tests", run: { [weak editor, weak workbench] in
                editor?.setBottomPanelVisible(true, animated: false)
                editor?.selectBottomTab("tests", revealPanel: true)
                workbench?.session.runTests()
            }))
            commands.append(AIAssistantAttachment.Command(text: "build", description: "Build and validate plugin", run: { [weak editor, weak workbench] in
                editor?.openPluginPanel()
                workbench?.pluginPanel.trigger("button", [.string("build")])
            }))
            commands.append(AIAssistantAttachment.Command(text: "export", description: "Export .loomplugin package", run: { [weak workbench] in
                workbench?.pluginPanel.export()
            }))
            if workbench.studio.environment.allowsDraftInstallation {
                commands.append(AIAssistantAttachment.Command(text: "install", description: "Install plugin (consent sheet)", run: { [weak workbench] in
                    workbench?.session.install()
                }))
            }
        }
        commands.append(AIAssistantAttachment.Command(text: "detach", description: "Detach from \(target.chipLabel)", run: { [weak contents, weak editor, weak workbench] in
            contents?.detach(key: target.id, note: nil)
            workbench?.session.detachContext()
            editor?.isAssistantBubbleActive = false
        }))

        let turnHandler: AIAssistantAttachment.TurnHandler? = workbench.map { workbench in
            AIAssistantAttachment.TurnHandler { prompt, onProgress, onDelta, completion in
                let session = workbench.session
                var finished = false
                session.attachContext(target)
                session.onBubbleEvent = { event in
                    switch event {
                    case let .delta(text):
                        onDelta(text)
                    case let .progress(title, detail, running):
                        onProgress(["type": "tool", "title": title, "detail": detail, "status": running ? "running" : "done"])
                    case let .finished(summary):
                        guard !finished else { return }
                        finished = true
                        completion(.success(summary ?? ""))
                    case let .failed(message):
                        guard !finished else { return }
                        finished = true
                        completion(.failure(AIAssistantAttachment.TurnError(message)))
                    }
                }
                session.send(prompt)
                return { [weak session] in
                    guard !finished else { return }
                    finished = true
                    session?.stop()
                }
            }
        }

        return AIAssistantAttachment(
            key: target.id,
            title: target.title,
            chipLabel: target.chipLabel,
            symbol: target.symbol,
            zone: target.zone,
            context: target.contextSummary,
            commands: commands,
            onDetach: { [weak editor, weak workbench] in
                workbench?.session.detachContext()
                editor?.isAssistantBubbleActive = false
            },
            turnHandler: turnHandler
        )
    }

    private static func editorView(in window: NSWindow) -> LoomEditorView? {
        if let browser = window.contentView as? LoomEditorBrowserView {
            return browser.editor
        }
        return window.contentView as? LoomEditorView
    }

    private static func makeAssistantModel() -> StudioModel {
        StudioHostedModel(label: localAgentModelLabel()) { prompt, isAuthorized in
            LocalAgentClient().completeLoomDraft(prompt, isAuthorized: isAuthorized)
                .mapError { StudioError($0.text, kind: "model") }
        }
    }

    private static func localAgentModelLabel() -> String {
        if let status = AIAssistantService.shared.currentConnection.status {
            let model = status.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !model.isEmpty { return model }
            let provider = status.providerTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !provider.isEmpty { return provider }
        }
        return "AI Assistant"
    }

    static func resetOverrides() {
        guard let directory = telegramLoomUI.resolver.directory else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent != "theme" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static var bundledScreens: [String: URL] {
        Dictionary(LoomScreenCatalog.bundledScreens().map { ($0.id, $0.url) }, uniquingKeysWith: { a, _ in a })
    }

    static func open(source: String, fileName: String) {
        LoomEditorWindow.present(LoomEditorConfiguration.chatFile(name: fileName, source: source, bundledScreens: bundledScreens, resolver: telegramLoomUI.resolver, context: telegramLoomUI.refresh(), completion: LoomEditorTools.completion, themes: LoomEditorTools.themes))
    }

    static let agentTools: LoomAgentTools? = {
        guard let overrides = telegramLoomUI.resolver.directory else { return nil }
        let host = LoomDirectoryHost(
            bundled: { bundledScreens },
            overrides: overrides,
            renderDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("loom-renders"),
            prelude: LoomPrelude.telegram,
            vocabulary: LoomDocs.HostVocabulary(colors: telegramLoomUI.context.theme.colors.keys.sorted(), fonts: telegramLoomUI.context.theme.fontSizes.keys.sorted(), images: LoomEditorTools.imageNames),
            context: { telegramLoomUI.refresh() },
            themes: { LoomEditorTools.themes },
            strings: { LoomEditorTools.englishStrings },
            signer: telegramLoomUI.resolver.signer,
            requireSignatures: telegramLoomUI.resolver.requireSignatures
        )
        host.onDemo = { source, title, id in
            if let id = id, let bundled = LoomScreenCatalog.bundledScreens().first(where: { $0.id == id }),
               var config = LoomScreenCatalog.editorConfiguration(id: id, bundledURL: bundled.url, environment: telegramLoomUI, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes) {
                config.source = source
                config.title = title
                LoomEditorWindow.present(config)
            } else {
                let page = LoomGalleryPage(id: id ?? title, section: "", title: title, summary: "", source: source)
                if page.isMessageFinder {
                    LoomEditorWindow.present(LoomGallery.configuration(page, context: telegramLoomUI.refresh(), prelude: telegramLoomUI.resolver.effectivePrelude, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes))
                } else {
                    LoomEditorWindow.present(LoomEditorConfiguration(title: title, source: source, context: telegramLoomUI.refresh(), prelude: telegramLoomUI.resolver.effectivePrelude, completion: LoomEditorTools.completion, themes: LoomEditorTools.themes))
                }
            }
        }
        return LoomAgentTools(host: host)
    }()
}

#endif
