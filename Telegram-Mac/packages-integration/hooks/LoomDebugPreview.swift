#if DEBUG
import AIAssistantUI
import AppWiring
import Cocoa
import PlatformServices; import Colors
import LocalAgent
import LoomUI
import LoomCore
import LoomTelegram
import LoomTools
import LoomTelegramAPI
import Postbox; import TelegramContext
import SwiftSignalKit
import TelegramCore
import SettingsUI
import InputDataUI

enum LoomDebugPreview {
    private static let disposable = MetaDisposable()

    static func open(context: any AccountContextProtocol, media: Media) -> Bool {
        guard let file = media as? TelegramMediaFile, let name = file.fileName, LoomFile.canOpen(fileName: name) else { return false }
        disposable.set((context.account.postbox.mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> deliverOnMainQueue).start(next: { data in
            guard let bytes = MediaBoxContent.read(path: data.storagePath), let source = try? LoomFile.source(bytes, fileName: name) else { return }
            LoomDebugEditor.open(source: source, fileName: name)
        }))
        return true
    }
}

enum LoomDebugEditor {
    private static var monitor: PlatformObservation?

    private static let themeExport = DispatchQueue(label: "loom-theme-export", qos: .utility)

    static func exportTheme(to directory: URL) {
        telegramLoomUI.refresh()
        let themes = LoomEditorTools.themes.map { entry -> (name: String, theme: LoomTheme) in
            var theme = entry.theme
            theme.images = theme.images.map { images in { name in Thread.isMainThread ? images(name) : DispatchQueue.main.sync { images(name) } } }
            return (entry.name, theme)
        }
        let imageNames = LoomEditorTools.imageNames
        themeExport.async {
            LoomTheme.exportThemes(themes, to: directory, imageNames: imageNames)
        }
    }

    static func installLiveReload() {
        guard let registry = LiveLoom.install(resolver: { telegramLoomUI.resolver }, strings: checkoutStrings) else { return }
        TelegramSkins.shared.observeCheckout(registry.root.appendingPathComponent("skins/OfficialSkins", isDirectory: true))
        LoomLiveStubs.shared = LoomLiveStubs(registry: registry, screenID: { call in
            (call.origin as? NSView).flatMap(LoomScreenController.owner(of:))?.screenId
        }, report: { event, call in
            showStub(event, origin: call?.origin as? NSView)
        })
    }

    private static var lastStubToast: CFTimeInterval = 0

    private static func showStub(_ event: LoomLiveStubs.Event, origin: NSView?) {
        NSLog("%@", event.line)
        guard event.kind == .action || event.warning != nil else { return }
        DispatchQueue.main.async {
            let now = CACurrentMediaTime()
            guard now - lastStubToast > 1.5, let window = origin?.window ?? NSApp.keyWindow ?? NSApp.mainWindow else { return }
            lastStubToast = now
            LoomAppUI.toast(event.line, for: window)
        }
    }

    private static func checkoutStrings(_ root: URL) -> [String: [String: String]]? {
        guard let directories = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var edited: [String: [String: String]] = [:]
        for directory in directories where directory.pathExtension == "lproj" {
            let language = directory.deletingPathExtension().lastPathComponent, url = directory.appendingPathComponent("Localizable.strings")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if language == "en" {
                guard let changes = reloadEnglishCatalog(from: url) else { return nil }
                edited[language] = changes.isEmpty ? nil : changes
                continue
            }
            autoreleasepool {
                guard let table = try? LoomDirectoryHost.loadCheckoutStrings(url) else { return }
                let baseline = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language).map(LoomDirectoryHost.loadStrings) ?? [:]
                let changes = table.filter { baseline[$0.key] != $0.value }
                edited[language] = changes.isEmpty ? nil : changes
            }
        }
        return edited
    }

    static func checkoutLocalization(_ key: String) -> String? {
        guard let registry = LoomLiveRegistry.shared else { return nil }
        let language = appCurrentLanguage
        return registry.localized(key, language: language.primaryLanguage.languageCode) ?? language.secondaryLanguage.flatMap { registry.localized(key, language: $0.languageCode) }
    }

    static func install() {
        LoomDemoBrowser.extendConfiguration = { $0.demoTools?.agent = { agentTools } }
        LoomDemoBrowser.checkoutSource = { LoomLiveRegistry.shared?.checkoutSource(for: $0) }
        LoomEditorView.openAssistantWithContext = openFloatingAssistant
        AIFloatingAssistant.contextTargetAdapter = { _, dropTarget in
            guard let window = dropTarget.window,
                  let editor = editorView(in: window) else {
                return nil
            }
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
                    contents.attachment = makeDeveloperAttachment(target: dropTarget, editor: editor, contents: contents)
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

    private static func openFloatingAssistant(for editor: LoomEditorView, target: AssistantDropTarget) {
        guard let account = appDelegate?.activeContext(for: nil) else { return }
        let attachment = makeDeveloperAttachment(target: target, editor: editor, contents: nil)
        if AIFloatingAssistant.open(for: account, with: target, attachment: attachment) {
            editor.isAssistantBubbleActive = true
        }
    }

    private static func makeDeveloperAttachment(target: AssistantDropTarget, editor: LoomEditorView, contents: AIAssistantChatContents?) -> AIAssistantAttachment {
        AIAssistantAttachment(
            key: target.id,
            title: target.title,
            chipLabel: target.chipLabel,
            symbol: target.symbol,
            zone: target.zone,
            context: target.contextSummary,
            commands: [AIAssistantAttachment.Command(text: "detach", description: "Detach from \(target.chipLabel)", run: { [weak contents, weak editor] in
                contents?.detach(key: target.id, note: nil)
                editor?.isAssistantBubbleActive = false
            })],
            onDetach: { [weak editor] in editor?.isAssistantBubbleActive = false }
        )
    }

    private static func editorView(in window: NSWindow) -> LoomEditorView? {
        window.contentView as? LoomEditorView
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
                let context = telegramLoomUI.refresh(), prelude = telegramLoomUI.resolver.effectivePrelude, completion = LoomEditorTools.completion, themes = LoomEditorTools.themes
                LoomEditorWindow.present(page.isMessageFinder ? LoomGallery.configuration(page, context: context, prelude: prelude, completion: completion, themes: themes)
                    : LoomEditorConfiguration(title: title, source: source, context: context, prelude: prelude, completion: completion, themes: themes))
            }
        }
        return LoomAgentTools(host: host)
    }()
}

#endif
