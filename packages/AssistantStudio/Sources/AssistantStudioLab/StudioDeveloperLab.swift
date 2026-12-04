import AppKit
import AssistantStudio
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
@_spi(LoomPluginTools) import LoomPlugins
import LoomStore
import LoomTelegramAPI
import LoomTools
@_spi(LoomTools) import LoomUI

public final class StudioLabPresenter: AssistantStudioPresenter {
    public let runtime: LoomPluginRuntime
    public private(set) var sheets: [(heading: String, permissions: [String])] = []

    public init(runtime: LoomPluginRuntime) {
        self.runtime = runtime
    }

    public func install(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void) {
        do {
            let package = plan.package
            let heading = (plan.previous == nil ? "Install " : "Update ") + package.manifest.name + "?"
            sheets.append((heading, plan.added.sorted()))
            try runtime.registry.install(plan, consent: plan.added)
            completion(.success(plan.added))
        } catch {
            completion(.failure(error))
        }
    }

    public func requestGrant(plugin id: String, grant: String, completion: @escaping (Bool) -> Void) {
        runtime.requestGrant(id, grant: grant, completion: completion)
    }

    public func confirm(title: String, text: String, action: String, completion: @escaping (Bool) -> Void) {
        completion(true)
    }

    public func studioDidChange() {}
}

public final class StudioLabEnvironment {
    public let root: URL
    public let store: LoomStore
    public let registry: LoomPluginRegistry
    public let runtime: LoomPluginRuntime
    public let presenter: StudioLabPresenter
    public let studio: AssistantStudio

    public static func installFixtureMetadata() {
        LoomPluginMetadata.installDeveloperFixtureParser { data in
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LoomPluginError.invalid("Expected a fixture manifest") }
            return object
        }
    }

    public init(root: URL) throws {
        Self.installFixtureMetadata()
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        self.store = store
        registry = try LoomPluginRegistry(root: root.appendingPathComponent("plugins", isDirectory: true), store: { store })
        let backend = StudioFixtureBackend()
        let writeEngine = TelegramMockEngine(preset: .standard)
        runtime = LoomPluginRuntime(registry: registry, backend: { backend }, writeBackend: { writeEngine }, isPeerVisible: { _ in true })
        presenter = StudioLabPresenter(runtime: runtime)
        studio = AssistantStudio(environment: AssistantStudioEnvironment(
            root: root.appendingPathComponent("studio", isDirectory: true),
            renderDirectory: root.appendingPathComponent("renders", isDirectory: true),
            registry: { [weak registry] in registry },
            runtime: { [weak runtime] in runtime },
            compile: LoomPluginPackage.compileInProcess,
            presenter: presenter
        ))
    }
}

public struct StudioLabCaptureResult {
    public let files: [String]
    public let exportedPackage: URL
    public let consentSheets: [String]
    public let attempts: [String]
    public let testCount: Int
}

public enum StudioDeveloperLab {
    private static var retainedEnvironment: StudioLabEnvironment?

    public static func defaultScript() -> StudioScriptedModel {
        StudioScriptedModel(turns: [
            [
                .plan(["Start from the panel starter", "Make the title blue", "Check, test and capture day/night"]),
                .say("Starting an unread chats panel with a blue title. "),
                .call("addon_new", ["kind": "panel", "name": "Unread"]),
                .write("documents/main.loom") {
                    $0.replacingOccurrences(of: #".id("title")"#, with: #".color(.blue).id("title")"#)
                },
                .say("Готово: панель создана, заголовок синий.")
            ],
            [
                .plan(["Add a chart above the chat list", "Verify compilation and tests"]),
                .say("Добавляю график. "),
                .write("documents/main.loom") {
                    $0.replacingOccurrences(of: "    SectionGap()\n", with: "    Chartt(type: .bars)\n    SectionGap()\n")
                }
            ],
            [
                .say("Исправляю опечатку в графике на PieChart. "),
                .write("documents/main.loom") {
                    $0.replacingOccurrences(of: "Chartt(type: .bars)\n    ",
                                            with: "PieChart([[\"id\": \"work\", \"count\": 5, \"color\": \"blue\"], [\"id\": \"team\", \"count\": 3, \"color\": \"green\"]]).frame(height: 110).id(\"chart\")\n    ")
                }
            ]
        ], label: "Scripted model (offline)", tick: 0.008)
    }

    public static func browserItems(scriptPath: String? = nil) -> [LoomEditorBrowserItem] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AssistantStudioLab-" + UUID().uuidString, isDirectory: true)
        guard let env = try? StudioLabEnvironment(root: root) else { return [] }
        retainedEnvironment = env
        return StudioWorkbench.browserItems(studio: env.studio) { id in
            let model: StudioModel
            if let scriptPath, let data = try? Data(contentsOf: URL(fileURLWithPath: scriptPath)),
               let scripted = try? StudioScriptedModel(json: data) {
                model = scripted
            } else {
                model = defaultScript()
            }
            return StudioWorkbench(studio: env.studio, model: model, projectID: id)
        }
    }

    public static func runInteractive(scriptPath: String? = nil) -> NSWindow? {
        LoomCompilation.useInProcessCompiler()
        let items = browserItems(scriptPath: scriptPath)
        guard !items.isEmpty else { return nil }
        return LoomEditorBrowserWindow.present(title: "Developer", items: items, autosaveName: "LoomAssistantLab", warmCapacity: 2)
    }

    public static func capture(outDir: String, actions: [String] = []) throws -> StudioLabCaptureResult {
        LoomCompilation.useInProcessCompiler()
        _ = NSApplication.shared
        let outURL = URL(fileURLWithPath: outDir, isDirectory: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("AssistantStudioLabShot-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let env = try StudioLabEnvironment(root: scratch)
        let model = defaultScript()
        model.tick = 0.003
        model.charactersPerTick = 32
        let workbench = StudioWorkbench(studio: env.studio, model: model)
        workbench.session.streamer.charactersPerTick = 12
        workbench.session.streamer.tick = 0.006
        workbench.session.streamer.removalPause = 0.02
        workbench.session.syncDelay = 0.01

        let size = CGSize(width: 1440, height: 860)
        LoomView.framesIgnoreOcclusion = true
        let origin = actions.contains("onscreen") ? CGPoint(x: 40, y: 40) : CGPoint(x: -14000, y: 40)
        let window = UnfocusedLabWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        LoomEditorWindowStyle.configure(window)
        window.isReleasedWhenClosed = false
        window.title = "Loom · Developer"
        window.appearance = NSAppearance(named: .aqua)
        var config = workbench.configuration()
        let isolatedDefaults = UserDefaults(suiteName: "AssistantStudioLabShot.\(UUID().uuidString)") ?? .standard
        config.layoutStore = LoomEditorLayoutStore(defaults: isolatedDefaults, prefix: "lab.")
        let editor = LoomEditorView(config, frame: NSRect(origin: .zero, size: size))
        window.contentView = editor
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        defer { window.close() }
        pump(0.15)

        func waitFor(_ timeout: TimeInterval, _ predicate: () -> Bool) -> Bool {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while !predicate(), Date() < deadline { pump(0.01) }
            return predicate()
        }

        func waitIdle(_ timeout: TimeInterval = 25) -> Bool {
            let done = waitFor(timeout) {
                !workbench.session.isBusy && !workbench.session.streamer.isStreaming && !workbench.session.entries.contains { $0.status == "running" }
            }
            pump(0.15)
            return done
        }

        var files: [String] = []
        func save(_ targetWindow: NSWindow, _ name: String) throws {
            let fileURL = outURL.appendingPathComponent(name)
            guard captureWindow(targetWindow, out: fileURL.path) else {
                throw StudioError("failed to capture \(name)")
            }
            files.append(name)
            let bytes = (try? Data(contentsOf: fileURL))?.count ?? 0
            print("shot: \(name) (\(bytes) bytes)")
        }

        editor.invokeAssistant()
        workbench.bubble.send("Сделай панель с непрочитанными чатами, заголовок синим")
        _ = waitFor(6) { workbench.session.streamer.isStreaming && workbench.session.streamer.writtenCharacters > 120 && editor.assistantMarks.caretVisible }
        workbench.bubble.refresh()
        try save(window, "assistant-streaming-day.png")

        workbench.session.streamer.charactersPerTick = 48
        workbench.session.streamer.tick = 0.002
        guard waitIdle() else { throw StudioError("timed out waiting for turn 1") }
        _ = waitFor(5) { editor.compiledCurrentSource }

        if let refreshedTarget = editor.assistantDefaultContextTarget() {
            workbench.session.attachContext(refreshedTarget)
        }
        workbench.bubble.send("добавь график")
        guard waitIdle() else { throw StudioError("timed out waiting for self-repair") }
        _ = waitFor(5) { editor.compiledCurrentSource && !editor.assistantMarks.caretVisible }
        workbench.bubble.refresh()
        pump(0.15)
        try save(window, "assistant-repaired-day.png")

        window.appearance = NSAppearance(named: .darkAqua)
        editor.selectTheme(1)
        workbench.bubble.setTheme(dark: true)
        workbench.pluginPanel.setTheme(dark: true)
        pump(0.2)
        try save(window, "assistant-repaired-night.png")

        window.appearance = NSAppearance(named: .aqua)
        editor.selectTheme(0)
        workbench.bubble.close()
        workbench.pluginPanel.setTheme(dark: false)
        editor.openPluginPanel()
        workbench.pluginPanel.trigger("button", [.string("addL10n")])
        let iconImage = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
            return true
        }
        if let tiff = iconImage.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            workbench.pluginPanel.importAssetSource = { ("icon.png", png) }
            workbench.pluginPanel.trigger("button", [.string("importAsset")])
        }
        workbench.pluginPanel.view.runtime.set("entryTitle", .string("Unread"))
        workbench.pluginPanel.trigger("addEntry", [.string("chatListBadge")])
        workbench.session.open(file: "documents/main.loom")
        _ = waitFor(5) { editor.compiledCurrentSource }
        workbench.pluginPanel.exportDirectory = outURL
        workbench.pluginPanel.trigger("button", [.string("build")])
        workbench.pluginPanel.trigger("button", [.string("export")])
        workbench.pluginPanel.trigger("button", [.string("install")])
        guard waitIdle() else { throw StudioError("timed out waiting for install") }
        workbench.pluginPanel.refresh()
        pump(0.15)
        try save(window, "assistant-plugin-form.png")

        editor.selectBottomTab("tests", revealPanel: true)
        workbench.session.runTests()
        guard waitIdle() else { throw StudioError("timed out waiting for tests") }
        pump(0.15)
        try save(window, "assistant-tests-tab.png")

        if let id = workbench.session.projectID {
            let package = try env.studio.compilePackage(id)
            for (entry, name) in [("chatlistbadge", "assistant-stage-badge.png"), ("panel", "assistant-stage-panel.png")] {
                let stage = try StudioStage(package: package)
                try stage.open(entry: entry, dark: false)
                if actions.contains("onscreen") {
                    let host = StudioStageWindow.present(stage)
                    defer { host.close() }
                    host.window.appearance = NSAppearance(named: .aqua)
                    pump(0.2)
                    try save(host.window, name)
                } else {
                    guard let png = stage.snapshotPNG() else { throw StudioError("failed to capture \(name)") }
                    try png.write(to: outURL.appendingPathComponent(name), options: .atomic)
                    files.append(name)
                    print("shot: \(name) (\(png.count) bytes)")
                }
            }
        }

        let exportedFile = outURL.appendingPathComponent("unread.loomplugin")
        let attempts = workbench.session.entries.filter { $0.kind == .attempt }.map(\.title)
        return StudioLabCaptureResult(files: files, exportedPackage: exportedFile, consentSheets: env.presenter.sheets.map(\.heading), attempts: attempts, testCount: workbench.session.lastTests.count)
    }

    public static func captureWindow(_ window: NSWindow, out: String) -> Bool {
        let bytes = windowImage(window).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            ?? softwareImage(window)
        guard let bytes else { return false }
        do {
            try bytes.write(to: URL(fileURLWithPath: out), options: .atomic)
            return true
        } catch {
            print(error)
            return false
        }
    }

    private static func pump(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private static func windowImage(_ window: NSWindow) -> CGImage? {
        guard let screenHeight = NSScreen.screens.first?.frame.height, window.windowNumber > 0 else { return nil }
        var rect = window.frame
        var ids = [CGWindowID(window.windowNumber)]
        for child in window.childWindows ?? [] where child.isVisible {
            rect = rect.union(child.frame)
            ids.insert(CGWindowID(child.windowNumber), at: 0)
        }
        let cgRect = CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
        let pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = pointers.withUnsafeBufferPointer({ CFArrayCreate(kCFAllocatorDefault, UnsafeMutablePointer(mutating: $0.baseAddress), ids.count, nil) }) else { return nil }
        return CGImage(windowListFromArrayScreenBounds: cgRect, windowArray: array, imageOption: [.bestResolution])
    }

    private static func softwareImage(_ window: NSWindow) -> Data? {
        guard let root = window.contentView, !root.bounds.isEmpty else { return nil }
        root.layoutSubtreeIfNeeded()
        let bitmap = root.bitmapImageRepForCachingDisplay(in: root.bounds)
        func loomViews(in view: NSView) -> [LoomView] {
            guard !view.isHidden else { return [] }
            if let loom = view as? LoomView { return view === root ? [loom] + loom.subviews.flatMap(loomViews) : [loom] }
            return view.subviews.flatMap(loomViews)
        }
        func textFields(in view: NSView) -> [NSTextField] {
            guard !view.isHidden else { return [] }
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap(textFields)
        }
        if let bitmap { root.cacheDisplay(in: root.bounds, to: bitmap) }
        let scale = max(1, Int(window.backingScaleFactor.rounded()))
        let pixelWidth = max(bitmap?.pixelsWide ?? 0, Int(root.bounds.width) * scale)
        let pixelHeight = max(bitmap?.pixelsHigh ?? 0, Int(root.bounds.height) * scale)
        guard let composed = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelHeight,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: composed) else { return nil }
        composed.size = root.bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let isDark = window.appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let background = isDark ? NSColor(srgbRed: 0.063, green: 0.094, blue: 0.125, alpha: 1)
            : NSColor(srgbRed: 0.957, green: 0.957, blue: 0.957, alpha: 1)
        background.setFill()
        root.bounds.fill()
        func draw(_ rep: NSBitmapImageRep, in frame: NSRect) {
            let image = NSImage(size: rep.size)
            image.addRepresentation(rep)
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
        }
        if let bitmap { draw(bitmap, in: root.bounds) }
        for loom in loomViews(in: root) {
            loom.updateNow()
            if let png = LoomView.withSoftwareSnapshot({ loom.snapshotPNG(scale: 2) }), let image = NSImage(data: png) {
                image.draw(in: loom.convert(loom.bounds, to: root))
                for field in textFields(in: loom) where !field.bounds.isEmpty {
                    if let overlay = field.bitmapImageRepForCachingDisplay(in: field.bounds) {
                        field.cacheDisplay(in: field.bounds, to: overlay)
                        draw(overlay, in: field.convert(field.bounds, to: root))
                    }
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return composed.representation(using: .png, properties: [:])
    }
}

private final class UnfocusedLabWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        screen == nil ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}
