import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import LoomTools
import LoomTelegram
import LoomTelegramAPI

func demoDirectory() -> URL {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<3 { url.deleteLastPathComponent() }
    return url.appendingPathComponent("demos")
}

func demoFiles() -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: demoDirectory(), includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "loom" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

func demoURL(_ name: String) -> URL {
    name.contains(".") ? URL(fileURLWithPath: name) : demoDirectory().appendingPathComponent(name + ".loom")
}

func labEditorConfiguration(_ url: URL) -> LoomEditorConfiguration {
    let source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    let theme = LoomTheme.light
    let root = demoDirectory().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let strings = LoomDirectoryHost.loadStrings(root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    var context = LoomUIContext(theme: theme, localize: { strings[$0] ?? $0 })
    let libraries = LoomTelegramLibraries.registry()
    libraries.declare(TelegramReadLibrary.declaration)
    context.libraries = libraries
    var config = LoomEditorConfiguration(
        title: url.lastPathComponent,
        source: source,
        context: context,
        prelude: LoomPrelude.telegram,
        completion: GalleryHost.completion,
        themes: [("Light", .light), ("Dark", .dark)],
        save: { try? $0.write(to: url, atomically: true, encoding: .utf8) },
        revertSource: { try? String(contentsOf: url, encoding: .utf8) }
    )
    config.trust = .app
    config.moduleResolver = LoomModules.fileResolver(root: url.deletingLastPathComponent())
    config.sourceID = url.standardizedFileURL.resolvingSymlinksInPath().path
    config.scenarioFile = try? LoomScenarioFile.loadIfPresent(beside: url)
    return config
}

final class LabController: NSObject {
    let window: NSWindow
    let browser: LoomEditorBrowserView

    override init() {
        let scriptPath = CommandLine.arguments.firstIndex(of: "--assistant-script").flatMap { i in
            i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
        }
        let assistant = AssistantLab.items(scriptPath: scriptPath)
        let files = demoFiles()
        let base = GalleryHost.items() + files.map { url in
            LoomEditorBrowserItem(title: url.deletingPathExtension().lastPathComponent, subtitle: "tools/loom-lab/demos", section: "Demos") { labEditorConfiguration(url) }
        }
        let items = base + assistant
        let assistantIndex = base.count
        browser = LoomEditorBrowserView(items: items)
        window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1440, height: 860), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Loom Lab"
        window.colorSpace = .sRGB
        super.init()
        browser.frame = window.contentView!.bounds
        browser.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(browser)
        LoomEditorView.openDemo = { [weak self] in self?.browser.select(0) }
        LoomEditorView.openAssistant = { [weak self] _ in self?.browser.select(assistantIndex) }
    }
}
