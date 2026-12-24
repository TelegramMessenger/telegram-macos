#if canImport(AppKit)
import AppKit
import PlatformMac
#endif
import Foundation
import LoomCore
@_exported import LoomPluginsTestSupport
import LoomStore
import LoomUI
import PlatformServices
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

extension XCTestCase {
    func pluginTestRegistry(directoryPrefix: String) throws -> LoomPluginRegistry {
        startPluginTestApplication()
        return try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: directoryPrefix))
    }

    func pluginTestRuntime(directoryPrefix: String, files: [String: Data], consent: Set<String>) throws -> LoomPluginRuntime {
        let registry = try pluginTestRegistry(directoryPrefix: directoryPrefix)
        try registry.install(registry.prepare(LoomPluginPackage(files: files)), consent: consent)
        return LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
    }

    func pluginTestInterface(_ runtime: LoomPluginRuntime, directoryPrefix: String, theme: LoomTheme = .light,
                             size: CGSize = CGSize(width: 700, height: 500)) throws -> (interface: LoomPluginInterface, window: PluginTestWindow) {
        startPluginTestApplication()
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
                            context: LoomPluginContext = .page(nil)) throws -> (LoomPluginInterface, LoomPluginPage, PluginTestWindow) {
        let (interface, window) = try pluginTestInterface(runtime, directoryPrefix: directoryPrefix, theme: theme, size: size)
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.present(try XCTUnwrap(runtime.contributions(context.point).first), context: context)
        let page = try XCTUnwrap(pushed)
        page.view.frame = CGRect(origin: .zero, size: size)
        showPluginTestContent(page.view, in: window)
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

#if canImport(AppKit)
typealias PluginTestWindow = NSWindow

func startPluginTestApplication() { _ = NSApplication.shared }

extension XCTestCase {
    func drawPluginTestPages() {}
}

func pluginTestWindow(_ frame: CGRect, style: NSWindow.StyleMask = .titled) -> NSWindow {
    let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    return window
}

func showPluginTestContent(_ view: LoomView, in window: NSWindow) { window.contentView = view }
#else
final class PluginTestWindow: LoomPlatformWindow, PlatformWindow {
    let canBecomeKey = true
    let visibleScreenFrame: CGRect? = nil
    let contentHost: PlatformHost? = nil
    let pointerLocation = CGPoint.zero
    let isExposed = true
    let hasSheet = false

    func hasFocus(in host: PlatformHost) -> Bool { false }
    func orderFrontRegardless() { isVisible = true }
    func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: origin.x, dy: origin.y) }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
    func host(at point: CGPoint) -> PlatformHost? { nil }
    func replaceEditedText(of field: AnyObject, with text: String) {}
    func setContentSize(_ size: CGSize) { frame = CGRect(origin: origin, size: size) }
    func close() { isVisible = false }
}

func startPluginTestApplication() {}

private final class PluginDrawnSurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    let session: LoomLayoutSession
    var inputCaptureHint: String?
    private var theme: LoomTheme

    init(_ request: LoomViewSurfaceRequest) {
        theme = request.context.theme
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust)
    }

    func wear(_ theme: LoomTheme) { self.theme = theme }

    func snapshot(scale: CGFloat) -> LoomPixelImage? {
        guard let page = session.runtime.root else { return nil }
        var drawing = LoomPictureDrawing(size: page.frame.size, scale: scale)
        drawing.mirror(vertically: true)
        func draw(_ element: Element, from origin: CGPoint) {
            let frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if let color = theme.colorOrNil(element.style.background) { drawing.fill(frame, color) }
            for child in element.children { draw(child, from: frame.origin) }
        }
        draw(page, from: .zero)
        return drawing.image()
    }
}

extension XCTestCase {
    func drawPluginTestPages() {
        LoomView.makeSurface = { PluginDrawnSurface($0) }
        addTeardownBlock { LoomView.makeSurface = nil }
    }
}

func pluginTestWindow(_ frame: CGRect) -> PluginTestWindow {
    let window = PluginTestWindow(size: frame.size)
    window.origin = frame.origin
    return window
}

func showPluginTestContent(_ view: LoomView, in window: PluginTestWindow) { window.root.addSubview(view) }

extension LoomView {
    func automationTap(_ element: Element) -> Bool {
        guard !element.style.disabled, let action = element.style.onTap else { return element.style.disabled }
        runtime.perform(action: action, on: element)
        updateNow()
        return true
    }
}
#endif

func pluginSamplesDirectory() -> URL {
    if let override = ProcessInfo.processInfo.environment["LOOM_PLUGINS_DIR"], !override.isEmpty {
        return URL(fileURLWithPath: override, isDirectory: true)
    }
    return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tools/loom-plugins", isDirectory: true)
}
