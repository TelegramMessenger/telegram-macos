import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import LoomPlugins

final class PluginPortableHostTests: XCTestCase {
    private let pluginID = "org.example.portable"
    private var now: TimeInterval = 100
    private let source = """
    state context = [:]
    state taps = 0
    ZStack(alignment: .topLeading) {
        Rectangle().frame(width: 100, height: 60).background("#ff8800").onTap { taps += 1 }.id("target")
    }.fillWidth().fillHeight()
    """

    private struct Harness {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let interface: LoomPluginInterface
        let windows: PluginMemoryWindows
        let parent: PluginMemoryWindow
        let placements: URL
    }

    private func harness(dock: @escaping LoomPluginPanels.Dock = { _, _ in false }) throws -> Harness {
        let package = try LoomPluginPackage(files: pluginFixtureFiles(
            id: pluginID, name: "Portable", source: source,
            permissions: pluginFixturePermissions(["ui.modal", "ui.overlay"], required: true), entries: [
                ["id": "modal", "point": "modal", "document": "main", "title": "Window"],
                ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"],
                ["id": "overlay", "point": "overlay", "document": "main", "title": "Overlay", "target": "window"]
            ]))
        let folder = try pluginTestDirectory(prefix: "loom-plugin-portable-")
        let registry = try LoomPluginRegistry(pluginTestRoot: folder.appendingPathComponent("registry"))
        try registry.install(registry.prepare(package), consent: ["ui.modal", "ui.overlay"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.uptime = { [unowned self] in self.now }
        let parent = PluginMemoryWindow(frame: CGRect(x: 100, y: 100, width: 900, height: 700))
        let placements = folder.appendingPathComponent("panels.json")
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: placements,
                                            theme: { .light }, localize: { $0 }, dock: dock)
        let windows = PluginMemoryWindows()
        interface.panels.makeWindow = windows.make
        addTeardownBlock { interface.dismiss(); interface.panels.closeAll() }
        return Harness(registry: registry, runtime: runtime, interface: interface, windows: windows, parent: parent, placements: placements)
    }

    private func item(_ h: Harness, _ point: LoomPluginPoint) throws -> LoomPluginContribution {
        try XCTUnwrap(h.runtime.contributions(point).first)
    }

    private func presentModal(_ h: Harness) throws -> PluginMemoryWindow {
        now += 2
        h.interface.present(try item(h, .modal), context: .modal(nil))
        return try XCTUnwrap(h.windows.all.last)
    }

    #if canImport(AppKit)
    func testModalLifecycleKeepsTheSurfaceInsideItsOwnWindow() throws {
        let h = try harness()
        let window = try presentModal(h)
        let modal = try XCTUnwrap(h.interface.modal)
        XCTAssertTrue(modal.window === window)
        XCTAssertEqual(window.kind, .dialog)
        XCTAssertEqual(window.title, "Portable")
        XCTAssertTrue(window.owner === h.parent)
        XCTAssertTrue(window.content === modal.surface.root)
        XCTAssertTrue(window.isVisible && window.isKeyWindow)
        XCTAssertEqual(window.frame.midX, h.parent.frame.midX)
        XCTAssertEqual(window.frame.midY, h.parent.frame.midY)
        XCTAssertEqual(window.minimumContentSize, LoomPluginModal.size(within: h.parent.frame))
        XCTAssertEqual(window.maximumContentSize, LoomPluginModal.maximum)
        XCTAssertTrue(modal.surface.root.bounds.contains(modal.surface.content.frame) && !modal.surface.content.frame.isEmpty)
        XCTAssertEqual(modal.surface.content.layer?.masksToBounds, true)
        XCTAssertEqual(modal.surface.pluginView.frame, modal.surface.content.bounds)

        try XCTUnwrap(window.onEscape)()
        XCTAssertNil(h.interface.modal)
        XCTAssertTrue(window.closed && !window.isVisible)
        XCTAssertTrue(window.owner == nil && window.content == nil && window.onEscape == nil && window.onClose == nil)
        XCTAssertTrue(h.runtime.sessions(plugin: pluginID).isEmpty)

        let second = try presentModal(h)
        try XCTUnwrap(second.onClose)()
        XCTAssertNil(h.interface.modal)
        XCTAssertTrue(second.closed)

        let third = try presentModal(h)
        try h.registry.revoke("ui.modal", plugin: pluginID)
        XCTAssertNil(h.interface.modal)
        XCTAssertTrue(third.closed && third.content == nil)
    }
    #endif

    func testMissingWindowsRefuseSurfacesAndLeaveNoSession() throws {
        let h = try harness()
        h.windows.available = false
        now += 2
        XCTAssertFalse(h.interface.presentSurface(try item(h, .modal), context: .modal(nil), gesture: h.runtime.userGesture(plugin: pluginID)))
        XCTAssertNil(h.interface.modal)
        XCTAssertTrue(h.runtime.sessions(plugin: pluginID).isEmpty)
        let panel = try item(h, .floatingPanel)
        XCTAssertThrowsError(try h.interface.panels.open(panel, session: h.runtime.open(panel, context: .floatingPanel(nil))))
        h.interface.show()
        XCTAssertTrue(h.windows.all.isEmpty)
    }

    func testModalNeedsAFreshUnusedGestureOfTheSamePlugin() throws {
        let h = try harness()
        let modal = try item(h, .modal)
        let used = h.runtime.userGesture(plugin: pluginID)
        XCTAssertFalse(h.interface.presentSurface(modal, context: .modal(nil), gesture: h.runtime.userGesture(plugin: "org.example.other")))
        let expired = h.runtime.userGesture(plugin: pluginID)
        now += 1.5
        XCTAssertFalse(h.interface.presentSurface(modal, context: .modal(nil), gesture: expired))
        XCTAssertFalse(h.interface.presentSurface(modal, context: .modal(nil), gesture: used))
        XCTAssertTrue(h.windows.all.isEmpty)
        let gesture = h.runtime.userGesture(plugin: pluginID)
        XCTAssertTrue(h.interface.presentSurface(modal, context: .modal(nil), gesture: gesture))
        h.interface.modal?.surface.session.cancel()
        now += 1.1
        XCTAssertFalse(h.interface.presentSurface(modal, context: .modal(nil), gesture: gesture))
        XCTAssertEqual(h.windows.all.count, 1)
    }

    #if canImport(AppKit)
    func testPanelsDockPinCollapseAndClose() throws {
        var docked: LoomView?
        let h = try harness { content, _ in docked = content; return true }
        let panel = try item(h, .floatingPanel)
        let id = try h.interface.panels.open(panel, session: h.runtime.open(panel, context: .floatingPanel(nil)))
        let window = try XCTUnwrap(h.windows.all.first)
        XCTAssertEqual(window.kind, .panel)
        XCTAssertTrue(window.owner === h.parent && window.isVisible && !window.isKeyWindow && !window.isFloating)
        XCTAssertEqual(window.maximumContentSize, CGSize(width: 1000, height: 880))
        let root = try XCTUnwrap(window.content as? LoomView)

        root.onEmit?("pin", [])
        XCTAssertTrue(window.isFloating && window.owner == nil)
        root.onEmit?("pin", [])
        XCTAssertTrue(!window.isFloating && window.owner === h.parent)

        let open = window.frame
        root.onEmit?("collapse", [])
        XCTAssertEqual(window.frame.height, 70)
        XCTAssertEqual(window.frame.maxY, open.maxY)
        XCTAssertEqual(window.minimumContentSize.height, 50)
        root.onEmit?("collapse", [])
        XCTAssertEqual(window.frame, open)

        XCTAssertTrue(h.interface.panels.setDocked(id, true))
        XCTAssertTrue(docked === root)
        XCTAssertTrue(window.content == nil && window.owner == nil && !window.isVisible)
        XCTAssertTrue(h.interface.panels.setDocked(id, false))
        XCTAssertNil(docked)
        XCTAssertTrue(window.content === root && window.isVisible)

        window.setFrame(open.offsetBy(dx: -30, dy: 0))
        try XCTUnwrap(window.onResizeEnd)()
        XCTAssertEqual(try LoomPluginPanels.preparePlacements(at: h.placements).values.first?.frame, open.offsetBy(dx: -30, dy: 0))
        try XCTUnwrap(window.onClose)()
        XCTAssertTrue(window.closed && window.onFrameChange == nil && window.content == nil)
        XCTAssertTrue(h.runtime.sessions(plugin: pluginID).isEmpty)
    }
    #endif

    func testConfirmationAcceptsOnlyAHardwareClickOrKeyDuringDirectInput() throws {
        let h = try harness()
        var closes = 0
        h.interface.presentModal = { request, event, _ in
            let view = LoomPluginInterface.view(request.id, theme: .light, state: request.state)
            view.onEmit = event
            return LoomPluginModalPresentation(view: view) { closes += 1 }
        }
        for kind in [PlatformEventKind.mouseUp, .keyDown] {
            var answers: [Bool] = []
            h.interface.confirmAction(heading: "Remove?", detail: "", primary: "Remove") { answers.append($0) }
            let view = try XCTUnwrap(h.interface.interaction?.view)
            h.interface.currentEvent = { nil }
            view.handle("primary", directInput: true)
            for refused in [PlatformEventKind.mouseDown, .mouseDragged, .rightMouseUp, .keyUp, .scroll, .other] {
                h.interface.currentEvent = { PluginTestEvent(refused, isFromHardware: true) }
                view.handle("primary", directInput: true)
            }
            h.interface.currentEvent = { PluginTestEvent(kind) }
            view.handle("primary", directInput: true)
            h.interface.currentEvent = { PluginTestEvent(kind, isFromHardware: true) }
            view.handle("primary", directInput: false)
            XCTAssertTrue(answers.isEmpty)
            XCTAssertNotNil(h.interface.interaction)
            view.handle("primary", directInput: true)
            XCTAssertEqual(answers, [true])
            XCTAssertNil(h.interface.interaction)
        }
        XCTAssertEqual(closes, 2)
    }

    func testComposerFocusNeedsAClickOrControlJInTheSameWindow() {
        let window = PluginMemoryWindow(frame: .zero), other = PluginMemoryWindow(frame: .zero)
        func accepts(_ event: PluginTestEvent?) -> Bool { LoomPluginRuntime.isComposerFocusGesture(event, window: window) }
        XCTAssertTrue(accepts(PluginTestEvent(.mouseDown, window: window)))
        XCTAssertTrue(accepts(PluginTestEvent(.mouseUp, window: window)))
        XCTAssertTrue(accepts(PluginTestEvent(.keyDown, window: window, characters: "J", modifiers: [.control, .capsLock, .function, .numericPad])))
        for refused in [
            PluginTestEvent(.mouseUp, window: other), PluginTestEvent(.mouseUp), PluginTestEvent(.rightMouseUp, window: window),
            PluginTestEvent(.mouseMoved, window: window), PluginTestEvent(.keyDown, window: window, characters: "j"),
            PluginTestEvent(.keyDown, window: window, characters: "j", modifiers: [.control, .shift]),
            PluginTestEvent(.keyDown, window: window, characters: "j", modifiers: .command),
            PluginTestEvent(.keyDown, window: window, characters: "k", modifiers: .control),
            PluginTestEvent(.keyDown, window: window, characters: "j", modifiers: .control, isARepeat: true),
            PluginTestEvent(.keyDown, window: other, characters: "j", modifiers: .control), nil
        ] { XCTAssertFalse(accepts(refused)) }
        XCTAssertFalse(LoomPluginRuntime.isComposerFocusGesture(PluginTestEvent(.mouseUp), window: nil))
    }

    func testConfirmationPhraseStaysLockedWithoutATypedField() {
        XCTAssertNil(LoomPluginConfirmationControl(label: "Type", application: Platform.headless().application) { _ in XCTFail("typed") })
    }

    #if canImport(AppKit)
    private func overlay(_ h: Harness, in container: LoomView, compositor: PluginTestCompositor) throws -> LoomPluginOverlayView {
        h.interface.overlays.configure = {
            $0.windowVisible = { _ in true }
            $0.reducesMotion = { false }
            $0.compositor = compositor
        }
        return try XCTUnwrap(h.interface.overlays.attach(.window, to: container))
    }

    func testOverlayStaysInsideItsContainerAndOffProtectedAreas() throws {
        let h = try harness(), compositor = PluginTestCompositor()
        let container = LoomPluginInterface.overlay(theme: .light)
        container.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let overlay = try overlay(h, in: container, compositor: compositor)
        XCTAssertEqual(overlay.host.frame, container.bounds)
        XCTAssertEqual(overlay.items.first?.view.frame, overlay.host.bounds)
        XCTAssertFalse(overlay.host.acceptsFirstResponder)
        XCTAssertFalse(overlay.host.isAccessibilityElement())
        XCTAssertEqual(overlay.host.accessibilityChildren()?.count, 0)

        overlay.exclude([CGRect(x: -20, y: -20, width: 60, height: 50), CGRect(x: 390, y: 290, width: 100, height: 100),
                         CGRect(x: 900, y: 900, width: 10, height: 10)])
        XCTAssertEqual(overlay.exclusions, [CGRect(x: 0, y: 0, width: 40, height: 30), CGRect(x: 390, y: 290, width: 10, height: 10)])
        XCTAssertEqual(compositor.excluded.last, overlay.exclusions)
        XCTAssertFalse(overlay.host.isHidden)

        container.setFrameSize(CGSize(width: 320, height: 200))
        XCTAssertEqual(overlay.host.frame, container.bounds)
        h.interface.overlays.detach(from: container)
        XCTAssertFalse(overlay.isMounted)
        XCTAssertTrue(h.runtime.sessions(plugin: pluginID).isEmpty)
    }

    func testOverlayHidesWhereProtectedAreasCannotBeMasked() throws {
        let h = try harness(), compositor = PluginTestCompositor()
        compositor.supportsExclusion = false
        let container = LoomPluginInterface.overlay(theme: .light)
        container.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let overlay = try overlay(h, in: container, compositor: compositor)
        XCTAssertFalse(overlay.host.isHidden)
        overlay.exclude([CGRect(x: 0, y: 0, width: 40, height: 30)])
        XCTAssertTrue(overlay.host.isHidden)
        overlay.updateActivity()
        XCTAssertTrue(overlay.host.isHidden)
        overlay.exclude([])
        XCTAssertFalse(overlay.host.isHidden)
        XCTAssertFalse(Platform.headless().compositor.exclude([CGRect(x: 0, y: 0, width: 1, height: 1)], from: container))
    }
    #endif

    func testOverlayAdmitsOnlyPaintedStillAndOpaqueSurfaces() {
        let threshold = LoomPluginLimits.overlayInteractiveOpacity
        func admits(_ change: (_ root: PluginTestSurface, _ parent: PluginTestSurface, _ leaf: PluginTestSurface) -> Void) -> Bool {
            let root = PluginTestSurface(), parent = root.add(PluginTestSurface()), leaf = parent.add(PluginTestSurface())
            leaf.fillAlpha = 1
            change(root, parent, leaf)
            return LoomPluginOverlayView.admits(leaf, within: root)
        }
        XCTAssertTrue(admits { _, _, _ in })
        XCTAssertTrue(admits { _, _, leaf in leaf.fillAlpha = 0; leaf.hasContents = true })
        XCTAssertTrue(admits { _, _, leaf in leaf.fillAlpha = 0; leaf.add(PluginTestSurface()).hasContents = true })
        XCTAssertTrue(admits { _, parent, _ in parent.shownOpacity = threshold })
        XCTAssertTrue(admits { root, _, _ in root.shownOpacity = 0 }, "the walk stops at the plugin's own root")
        XCTAssertFalse(admits { _, _, leaf in leaf.fillAlpha = 0 })
        XCTAssertFalse(admits { _, _, leaf in leaf.fillAlpha = CGFloat(threshold) - 0.01 })
        XCTAssertFalse(admits { _, _, leaf in leaf.isShown = false })
        XCTAssertFalse(admits { _, parent, _ in parent.isShown = false })
        XCTAssertFalse(admits { _, parent, _ in parent.isMoving = true })
        XCTAssertFalse(admits { _, _, leaf in leaf.isMoving = true })
        XCTAssertFalse(admits { _, parent, leaf in parent.shownOpacity = threshold.squareRoot() - 0.01; leaf.shownOpacity = threshold.squareRoot() - 0.01 })
        XCTAssertFalse(admits { _, _, leaf in leaf.fillAlpha = 0; let child = leaf.add(PluginTestSurface()); child.hasContents = true; child.shownOpacity = 0.04 })
        XCTAssertFalse(admits { _, _, leaf in
            leaf.fillAlpha = 0
            for _ in 0 ..< 63 { leaf.add(PluginTestSurface()) }
            leaf.add(PluginTestSurface()).hasContents = true
        }, "the search for paint is bounded")
    }

    func testFixtureImagesAndDownscalingStayInsideTheirPixelBudgets() throws {
        func fixture(_ handle: LoomPluginImageHandle, marked: Bool = false, size: Int) throws -> PlatformPixels {
            var image: PlatformPixels?
            _ = LoomPluginFixtureImages(marked: marked).loadHostImage(handle, maxPixelSize: size) { found in
                image = found.flatMap { PlatformImage($0).pixels }
                XCTAssertEqual(found?.width, min(128, max(32, size)))
            }
            return try XCTUnwrap(image)
        }
        let avatar = try XCTUnwrap(LoomPluginImageHandle("peer:2:42")), sticker = LoomPluginImageHandle.giftSticker(7)
        let round = [UInt8](try fixture(avatar, size: 4096).premultipliedRGBA)
        XCTAssertEqual(round.count, 128 * 128 * 4)
        XCTAssertEqual(Array(round[0 ..< 4]), [0, 0, 0, 0])
        XCTAssertEqual(round[(64 * 128 + 64) * 4 + 3], 255)
        let square = [UInt8](try fixture(sticker, size: 1).premultipliedRGBA)
        XCTAssertEqual(square.count, 32 * 32 * 4)
        XCTAssertTrue(stride(from: 3, to: square.count, by: 4).allSatisfy { square[$0] == 255 })
        let marked = [UInt8](try fixture(sticker, marked: true, size: 1).premultipliedRGBA)
        XCTAssertEqual(Array(marked[0 ..< 4]), Array(square[0 ..< 4]))
        XCTAssertGreaterThan(marked[(16 * 32 + 16) * 4], square[(16 * 32 + 16) * 4])

        let wide = try XCTUnwrap(PlatformImage(width: 300, height: 100, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 120_000)))?.cgImage)
        let scaled = try XCTUnwrap(LoomPluginImages.downscale(wide, maxDimension: 64))
        XCTAssertEqual([scaled.width, scaled.height], [64, 21])
        XCTAssertTrue(LoomPluginImages.downscale(wide, maxDimension: 300) === wide)
    }
}
