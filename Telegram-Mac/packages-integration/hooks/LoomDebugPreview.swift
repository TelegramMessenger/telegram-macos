#if DEBUG
import LoomTelegramAPI
import AppWiring
import Cocoa
import PlatformServices; import Colors
import LoomUI
import LoomTelegram
import LoomTools
import SettingsUI
import InputDataUI

enum LoomDebugEditor {
    private(set) static var installed = false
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
        installed = true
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

    static func resetOverrides() {
        guard let directory = telegramLoomUI.resolver.directory else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent != "theme" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func open(source: String, fileName: String) {
        guard let account = appDelegate?.activeContext(for: nil) else { return }
        LoomDeveloperWindow.openFile(context: account, name: fileName, source: source)
    }
}

#endif
