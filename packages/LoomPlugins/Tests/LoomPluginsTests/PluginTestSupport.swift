import AppKit
import LoomAssetServer
import LoomStore
import LoomUI
import PlatformMac
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

class PluginArchiveTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }
}

extension XCTestCase {
    func pluginTestDirectory(prefix: String = "") throws -> URL {
        let temporary = FileManager.default.temporaryDirectory
        let directory = prefix.isEmpty
            ? temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
            : temporary.appendingPathComponent(prefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func pluginTestRegistry(directoryPrefix: String) throws -> LoomPluginRegistry {
        _ = NSApplication.shared
        return try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: directoryPrefix))
    }

    func pluginTestRuntime(directoryPrefix: String, files: [String: Data], consent: Set<String>) throws -> LoomPluginRuntime {
        let registry = try pluginTestRegistry(directoryPrefix: directoryPrefix)
        try registry.install(registry.prepare(LoomPluginPackage(files: files)), consent: consent)
        return LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
    }

    func pluginTestInterface(_ runtime: LoomPluginRuntime, directoryPrefix: String, theme: LoomTheme = .light,
                             size: CGSize = CGSize(width: 700, height: 500)) throws -> (interface: LoomPluginInterface, window: NSWindow) {
        _ = NSApplication.shared
        let window = pluginTestWindow(CGRect(origin: CGPoint(x: 40, y: 40), size: size))
        addTeardownBlock { window.close() }
        let directory = try pluginTestDirectory(prefix: directoryPrefix)
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: directory.appendingPathComponent("panels.json"),
                                            theme: { theme }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        interface.panels.makeWindow = PluginMemoryWindows().make
        return (interface, window)
    }

    func openPluginTestPage(_ runtime: LoomPluginRuntime, directoryPrefix: String, theme: LoomTheme,
                            size: CGSize = CGSize(width: 700, height: 500),
                            context: LoomPluginContext = .page(nil)) throws -> (LoomPluginInterface, LoomPluginPage, NSWindow) {
        let (interface, window) = try pluginTestInterface(runtime, directoryPrefix: directoryPrefix, theme: theme, size: size)
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.present(try XCTUnwrap(runtime.contributions(context.point).first), context: context)
        let page = try XCTUnwrap(pushed)
        page.view.frame = CGRect(origin: .zero, size: size)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        return (interface, page, window)
    }
}

extension LoomPluginRegistry {
    convenience init(pluginTestRoot: URL, verifier: LoomPluginPackage.VerifySignature? = nil,
                     requireTrustedInstall: Bool = false, compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated,
                     importModel: LoomPluginPackage.ImportModel? = nil, prepared: Prepared? = nil, previousRunCrashed: Bool = true) throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        try self.init(root: pluginTestRoot, store: { store }, verifier: verifier, requireTrustedInstall: requireTrustedInstall,
                      compile: compile, importModel: importModel, prepared: prepared, previousRunCrashed: previousRunCrashed)
    }
}

func pluginTestWindow(_ frame: CGRect, style: NSWindow.StyleMask = .titled) -> NSWindow {
    let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    return window
}

func pluginSamplesDirectory() -> URL {
    if let override = ProcessInfo.processInfo.environment["LOOM_PLUGINS_DIR"], !override.isEmpty {
        return URL(fileURLWithPath: override, isDirectory: true)
    }
    return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tools/loom-plugins", isDirectory: true)
}

typealias PluginFixtureJSON = [String: Any]

func pluginFixtureFiles(id: String, name: String, source: String, version: String = "1.0.0",
                        engine: String = "1.0.0", author: String = "Tests", permissions: [PluginFixtureJSON] = [],
                        entries: [PluginFixtureJSON]? = nil, bot: PluginFixtureJSON? = nil,
                        change: (inout PluginFixtureJSON) -> Void = { _ in }) throws -> [String: Data] {
    var manifest: PluginFixtureJSON = [
        "format": 1, "id": id, "name": name, "version": version, "author": author,
        "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
        "permissions": permissions,
        "extensions": entries ?? [["id": "settings", "point": "settings", "document": "main", "title": name]]
    ]
    manifest["bot"] = bot
    change(&manifest)
    return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
            "documents/main.loom": Data(source.utf8)]
}

func pluginFixturePermissions(_ ids: [String], required: Bool = false, reason: String = "Needed for the test") -> [PluginFixtureJSON] {
    ids.map { ["id": $0, "required": required, "reason": reason] }
}

func pluginFixturePermissions(_ grants: [String: Bool]) -> [PluginFixtureJSON] {
    grants.sorted { $0.key < $1.key }.map { ["id": $0.key, "required": $0.value, "reason": "Needed for the test"] }
}
