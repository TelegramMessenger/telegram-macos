import ColorPalette
import Colors
import Foundation
import InAppSettings
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings
import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewUI

final class ModelPreviewSharedViewTests: XCTestCase {
    private final class Live: PlatformModelPreviewView {
        let view = LoomHostView(frame: .zero)
        var firstRender: (() -> Void)?, holdsFirstRender = false
        var host: PlatformHost { view }
        var onClick: (() -> Void)?, onInteraction: ((Bool) -> Void)?
        private(set) var orbit: PlatformModelCameraState?
        private(set) var lighting = PlatformModelLighting.studio
        private(set) var isDark = false
        let isInteracting = false
        var isWireframe = false, isAutoRotating = false, isViewer = false
        var backgroundTint: PlatformColor?
        var previewOpacity: Float {
            get { Float(view.alphaValue) }
            set { view.alphaValue = CGFloat(newValue) }
        }

        func currentImage() -> AnyObject? { nil }
        func set(content: AnyObject?, orbit: PlatformModelCameraState?, lighting: PlatformModelLighting, isDark: Bool, onFirstRender: (() -> Void)?) {
            self.orbit = orbit
            firstRender = onFirstRender
            if !holdsFirstRender { onFirstRender?() }
        }
        func update(lighting: PlatformModelLighting, isDark: Bool) { (self.lighting, self.isDark) = (lighting, isDark) }
        func resetCamera() {}
    }

    private final class Previews: PlatformModelPreview {
        let live = Live()
        func makeModel(_ data: PlatformModelSceneData) -> AnyObject { NSObject() }
        func makeInteractiveView() -> PlatformModelPreviewView { live }
        func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
            LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [255, 255, 255, 255]).map { PlatformModelSnapshot(image: $0, size: size) }
        }
    }

    private final class Press: LoomInputEvent {
        let eventKind: LoomEventKind, eventWindow: LoomHostWindow?, locationInWindow: CGPoint
        let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
        let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        let timestamp: TimeInterval = 0, eventNumber = 1, clickCount = 1
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = false, isDirectionInvertedFromDevice = false, isARepeat = false
        let magnification: CGFloat = 0, rotation: Float = 0, keyCode: UInt16 = 0
        let characters: String? = nil, charactersIgnoringModifiers: String? = nil

        init(_ kind: LoomEventKind, in window: PortableWindow, at point: CGPoint) { (eventKind, eventWindow, locationInWindow) = (kind, window, point) }
    }

    private static let previews = Previews()
    private static let helpers: HeadlessIsolatedHelpers = {
        let helpers = HeadlessIsolatedHelpers()
        let mesh = ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)
        let payload = ModelPreviewPayload(meshes: [mesh], materials: [], textures: []).encoded()
        helpers.handle(IsolatedHelper.modelPreview.name) { _, answer in answer(.reply(payload)) }
        return helpers
    }()

    private static let theme: Void = {
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in },
            liteMode: { .standart }, darkAppearance: { TelegramTheme.theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-preview-\(UUID().uuidString)")
    private let store = ModelPreviewStore(remote: ModelPreviewRemote(service: { Platform.current.isolatedService(.modelPreview) }))
    private let window = PortableWindow(size: CGSize(width: 200, height: 100))
    private var live: Live { Self.previews.live }

    override func setUpWithError() throws {
        Self.theme
        Platform.install(Platform.headless(isolatedHelpers: Self.helpers, modelPreview: Self.previews))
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
        settle { bubble.view.runtime.value(of: "loaded") == .bool(true) }
        XCTAssertEqual(bubble.view.runtime.value(of: "loaded"), .bool(true))
        flush()
        return bubble
    }

    private func press(_ bubble: ModelPreviewBubbleView) {
        _ = window.send(Press(.primaryDown, in: window, at: CGPoint(x: bubble.view.frame.midX, y: bubble.view.frame.midY)))
    }

    private func assertShown(in bubble: ModelPreviewBubbleView, _ other: ModelPreviewBubbleView, line: UInt = #line) {
        XCTAssertTrue(live.view.superview === bubble.view, line: line)
        XCTAssertEqual(live.view.frame, bubble.view.bounds, line: line)
        XCTAssertNotNil(live.orbit, line: line)
        XCTAssertEqual(bubble.view.runtime.value(of: "live"), .bool(true), line: line)
        XCTAssertEqual(other.view.runtime.value(of: "live"), .bool(false), line: line)
    }

    func testAPressMovesTheSharedViewToTheOtherBubbleAndItStaysThere() throws {
        let first = try bubble(0), second = try bubble(1)
        press(first)
        assertShown(in: first, second)
        press(second)
        assertShown(in: second, first)
        flush()
        assertShown(in: second, first)
        press(first)
        flush()
        assertShown(in: first, second)
    }

    func testAPressOnAViewThatIsStillInvisibleEnds() throws {
        let first = try bubble(0), second = try bubble(1)
        live.holdsFirstRender = true
        defer { live.holdsFirstRender = false }
        press(first)
        assertShown(in: first, second)
        XCTAssertEqual(live.previewOpacity, 0)
        live.firstRender?()
        XCTAssertEqual(live.previewOpacity, 1)
        XCTAssertEqual(first.view.runtime.value(of: "shown"), .bool(true))
    }

    func testThePointerTakesTheSharedViewFromBubbleToBubble() throws {
        let first = try bubble(0), second = try bubble(1)
        first.view.onEmit?("hover", [.bool(true)])
        assertShown(in: first, second)
        first.view.onEmit?("hover", [.bool(false)])
        second.view.onEmit?("hover", [.bool(true)])
        assertShown(in: second, first)
        flush()
        assertShown(in: second, first)
        second.view.onEmit?("hover", [.bool(false)])
        flush()
        XCTAssertNil(live.view.superview)
        XCTAssertNil(live.orbit)
    }

    func testAPointerThatComesStraightBackFindsTheViewAgain() throws {
        let first = try bubble(0), second = try bubble(1)
        first.view.onEmit?("hover", [.bool(true)])
        first.view.onEmit?("hover", [.bool(false)])
        first.view.onEmit?("hover", [.bool(true)])
        assertShown(in: first, second)
        flush()
        assertShown(in: first, second)
    }
}
