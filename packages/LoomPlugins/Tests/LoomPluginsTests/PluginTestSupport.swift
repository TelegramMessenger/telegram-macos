import AppKit
@_exported import LoomPluginsTestSupport
import LoomStore
import LoomUI
import PlatformMac
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

extension XCTestCase {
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
