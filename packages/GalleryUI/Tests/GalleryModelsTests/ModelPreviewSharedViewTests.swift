import ColorPalette
import Colors
import Foundation
import InAppSettings
import LoomApp
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings
import XCTest
@testable import GalleryModels
@testable import ModelPreviewCore
@testable import ModelPreviewServer

final class ModelPreviewSharedViewTests: XCTestCase {
    private static let preview = LoomModelPreview()
    private static let helpers: HeadlessIsolatedHelpers = {
        let helpers = HeadlessIsolatedHelpers()
        let payload = modelBytes([0, 0, 0, 1, 0, 0, 0, 1, 0], indices: [0, 1, 2])
        helpers.handleChannels(ModelPreviewRequest.helper.name) { ModelPreviewGLTF.host { _, _, _ in payload } }
        return helpers
    }()

    private static let theme: Void = {
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-preview-\(UUID().uuidString)")
    private let store = ModelPreviewStore(remote: ModelPreviewRemote(service: { Platform.current.isolatedService(ModelPreviewRequest.helper) }))
    private let window = PortableWindow(size: CGSize(width: 200, height: 100))

    override func setUpWithError() throws {
        Self.theme
        Platform.install(Platform.headless(isolatedHelpers: Self.helpers, modelPreview: Self.preview))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        Platform.install(Platform.headless())
        try FileManager.default.removeItem(at: directory)
    }

    private func settle(until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
    }

    private func flush() {
        var drained = false
        DispatchQueue.main.async { DispatchQueue.main.async { drained = true } }
        settle { drained }
        XCTAssertTrue(drained)
    }

    private func bubble(_ index: Int) throws -> ModelPreviewBubbleView {
        let url = directory.appendingPathComponent("\(index).obj")
        try Data("v \(index) 0 0".utf8).write(to: url)
        let bubble = ModelPreviewBubbleView(store: store)
        bubble.view.frame = CGRect(x: index * 100, y: 0, width: 100, height: 100)
        window.root.addSubview(bubble.view)
        bubble.update(path: url.path, fileName: url.lastPathComponent, mimeType: nil, backgroundColor: .white, foregroundColor: .black, isDark: false)
        settle { value("model", in: bubble) != .null }
        XCTAssertNotEqual(value("model", in: bubble), .null)
        flush()
        return bubble
    }

    private func value(_ name: String, in bubble: ModelPreviewBubbleView) -> Value? { bubble.view.runtime.value(of: name) }

    private func drag(_ bubble: ModelPreviewBubbleView, _ x: Int, began: Value = false, ended: Value = false) {
        bubble.view.handle("dragged", [.int(x), 0, began, ended, []])
    }

    private func tap(_ bubble: ModelPreviewBubbleView) throws {
        let page = bubble.view.runtime
        page.perform(action: try XCTUnwrap(page.root.style.onTap), on: page.root)
    }

    private func scroll(_ bubble: ModelPreviewBubbleView, _ modifiers: DesktopKeyModifiers = []) {
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, hostWindow: window, scrollingDeltaY: 20, hasPreciseScrollingDeltas: true, modifiers: modifiers,
                                           location: CGPoint(x: bubble.view.frame.midX, y: bubble.view.frame.midY)))
    }

    private func assertShown(in bubble: ModelPreviewBubbleView, _ other: ModelPreviewBubbleView, line: UInt = #line) {
        for (view, isLive) in [(bubble, true), (other, false)] {
            XCTAssertEqual(value("inside", in: view) == true || value("held", in: view) == true, isLive, line: line)
            view.view.updateNow()
            XCTAssertEqual(value("shown", in: view), .bool(isLive), line: line)
        }
    }

    func testADragMovesTheLiveModelToTheOtherBubbleAndItStaysThere() throws {
        let first = try bubble(0), second = try bubble(1)
        drag(first, 10, began: true)
        assertShown(in: first, second)
        drag(first, 10, ended: true)
        drag(second, 10, began: true)
        assertShown(in: second, first)
        flush()
        assertShown(in: second, first)
    }

    func testThePointerTakesTheLiveModelFromBubbleToBubble() throws {
        let first = try bubble(0), second = try bubble(1)
        first.view.handle("pointer", [true])
        assertShown(in: first, second)
        second.view.handle("pointer", [true])
        assertShown(in: second, first)
        second.view.handle("pointer", [false])
        flush()
        XCTAssertEqual(value("shown", in: second), false)
    }

    func testAPointerThatComesStraightBackFindsTheModelAgain() throws {
        let first = try bubble(0), second = try bubble(1)
        for isInside in [true, false, true] as [Value] { first.view.handle("pointer", [isInside]) }
        assertShown(in: first, second)
        flush()
        assertShown(in: first, second)
    }

    func testAClickOpensFetchesOrFallsBack() throws {
        let loaded = try bubble(0), empty = ModelPreviewBubbleView(store: store)
        var calls: [String] = []
        for bubble in [loaded, empty] {
            bubble.openHandler = { calls.append("open") }
            bubble.fetchHandler = { calls.append("fetch") }
            bubble.fallbackHandler = { calls.append("fallback") }
        }
        empty.view.frame = CGRect(x: 100, y: 0, width: 100, height: 100)
        window.root.addSubview(empty.view)
        for bubble in [loaded, empty] { try tap(bubble) }
        XCTAssertEqual(calls, ["open", "fetch"])
        empty.update(path: directory.appendingPathComponent("none").path, fileName: "none", mimeType: nil, backgroundColor: .white, foregroundColor: .black, isDark: false)
        settle { value("failed", in: empty) == true }
        try tap(empty)
        XCTAssertEqual(calls, ["open", "fetch", "fallback"])
    }

    func testTheWheelZoomsOnlyWithAKeyAndATurnedModelKeepsItsPicture() throws {
        let bubble = try bubble(0), still = value("snapshot", in: bubble), orbit = value("orbit", in: bubble)
        XCTAssertNotEqual(still, "")
        bubble.view.handle("pointer", [true])
        scroll(bubble)
        XCTAssertEqual(value("orbit", in: bubble), orbit)
        bubble.view.handle("pointer", [false])
        XCTAssertEqual(value("snapshot", in: bubble), still)
        bubble.view.handle("pointer", [true])
        scroll(bubble, .meta)
        let zoomed = value("orbit", in: bubble)
        XCTAssertNotEqual(zoomed, orbit)
        bubble.view.handle("pointer", [false])
        XCTAssertNotEqual(value("snapshot", in: bubble), still)
        XCTAssertEqual(value("orbit", in: bubble), zoomed)
    }

    func testRegisteredPreviewIsTheOneOfThePlatform() throws {
        let previous = Platform.modelPreview
        defer { Platform.modelPreview = previous }
        Platform.modelPreview = nil
        let platform = Platform.headless()
        XCTAssertNil(platform.modelPreview)
        ModelPreviewLoomScreens.register()
        XCTAssertTrue(Platform.modelPreview is LoomModelPreview)
        XCTAssertTrue(platform.modelPreview is LoomModelPreview)
    }
}
