import Foundation
import InputDataUI
import LoomApp
import LoomUI
import ModelPreviewScene
import PlatformServices
import XCTest
@testable import ModelPreviewUI

func modelBytes(_ positions: [Float], normals: [Float] = [], indices: [UInt32]) -> Data {
    let header: [UInt32] = [0x334D_4754, 1, 0, 0, 1, UInt32(positions.count / 3), UInt32(indices.count / 3), normals.isEmpty ? 0 : 1, .max]
    let words = header + (positions + normals).map(\.bitPattern) + indices
    return Data(words.flatMap { word in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: word >> $0) } })
}

final class LoomModelPreviewTests: XCTestCase {
    private final class Host: DesktopInputHost {
        let currentEvent: DesktopInputEvent? = nil
        let mouseLocation = CGPoint.zero
        let pressedMouseButtons = 0
        let keyboardLanguages: [String] = []
        let keyboardLanguage: String? = nil
        let keyboardSelectionDidChange = Notification.Name("LoomModelPreviewTests.keyboard")
        let idleTime: TimeInterval = 0
        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
    }

    private let input = DesktopInput(host: Host())
    private let platform = Platform.current
    private let radius = Float(14).squareRoot()
    private var orbit: PlatformModelCameraState { PlatformModelCameraState(radius: radius, aspect: 2) }

    override func setUp() { Platform.install(Platform.headless(input: input)) }
    override func tearDown() { Platform.install(platform) }

    private func cube(_ preview: LoomModelPreview) throws -> AnyObject {
        let positions: [Float] = [0,0,0, 2,0,0, 2,4,0, 0,4,0, 0,0,6, 2,0,6, 2,4,6, 0,4,6]
        let indices: [UInt32] = [0,2,1, 0,3,2, 4,5,6, 4,6,7, 0,1,5, 0,5,4, 3,6,2, 3,7,6, 0,4,7, 0,7,3, 1,2,6, 1,6,5]
        return try XCTUnwrap(preview.makeModel(modelBytes(positions, normals: positions.map { $0 == 0 ? -0.577 : 0.577 }, indices: indices)))
    }

    private func liveView(isViewer: Bool = true) throws -> (view: LoomModelPreviewView, model: AnyObject) {
        let preview = try XCTUnwrap(LoomModelPreview()), model = try cube(preview)
        let view = try XCTUnwrap(preview.makeInteractiveView() as? LoomModelPreviewView)
        view.host.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        view.isViewer = isViewer
        view.set(content: model, orbit: PlatformModelCameraState(radius: radius), lighting: .studio, isDark: false, onFirstRender: nil)
        return (view, model)
    }

    private func event(_ kind: PlatformEventKind, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1, _ modifiers: DesktopKeyModifiers = [], scroll: CGFloat = 0, in view: LoomModelPreviewView) -> DesktopInputEvent {
        DesktopInputEvent(typeMask: kind.mask, kind: kind, clickCount: clicks, scrollingDeltaY: scroll, hasPreciseScrollingDeltas: true, modifiers: modifiers,
                          location: view.view.convert(CGPoint(x: x, y: y), to: nil))
    }

    func testTheViewerFollowsTheToolsOfItsPage() throws {
        let preview = try XCTUnwrap(LoomModelPreview())
        Platform.install(Platform.headless(input: input, modelPreview: preview))
        let control = try XCTUnwrap(ModelViewerSceneControl(source: ModelPreviewSource(path: "/", fileName: nil, mimeType: nil), changed: { _ in }))
        let live = try XCTUnwrap(control.sceneView as? LoomModelPreviewView)
        let page = LoomView(document: try LoomScreenSource.bundled(id: "model.viewer", bundle: .module).bundledDocument(), context: LoomUIContext(theme: .light, localize: { $0 }), media: { _, _ in control }, trust: .app)
        page.frame = CGRect(x: 0, y: 0, width: 860, height: 640)
        func show(_ state: [(String, Value)]) {
            for (name, value) in state { page.publish(name, value) }
            page.updateNow()
        }
        show([("wireframe", true), ("lighting", "soft"), ("backdrop", "dark")])
        XCTAssertEqual([live.isWireframe, live.isAutoRotating, live.isDark], [true, false, true])
        XCTAssertEqual(live.lighting, .soft)
        show([("wireframe", false), ("rotate", true), ("lighting", "dramatic"), ("backdrop", "light")])
        XCTAssertEqual([live.isWireframe, live.isAutoRotating, live.isDark], [false, true, false])
        XCTAssertEqual(live.lighting, .dramatic)
        show([("lighting", "studio"), ("backdrop", "automatic")])
        XCTAssertEqual(live.lighting, .studio)
        live.set(content: try cube(preview), orbit: PlatformModelCameraState(radius: radius), lighting: .studio, isDark: false, onFirstRender: nil)
        let framed = live.orbit
        XCTAssertTrue(live.scroll(event(.scroll, 50, 50, scroll: 20, in: live)))
        XCTAssertNotEqual(live.orbit, framed)
        show([("resets", 1)])
        XCTAssertEqual(live.orbit, framed)
    }

    private func finishMainQueue() {
        let finished = expectation(description: "main queue")
        DispatchQueue.main.async { finished.fulfill() }
        wait(for: [finished], timeout: 5)
    }

    private func value(_ name: String, in view: LoomModelPreviewView) -> Value? { view.view.runtime.value(of: name) }

    func testViewShowsTheModelWithItsCameraAndLights() throws {
        let (view, model) = try liveView(), scene = try XCTUnwrap(model as? ModelPreviewScene)
        XCTAssertEqual(view.orbit, orbit)
        let image = try XCTUnwrap(view.currentImage()) as! LoomPixelImage, preview = try XCTUnwrap(LoomModelPreview())
        XCTAssertEqual([image.width, image.height], [200, 100])
        let snapshot = try XCTUnwrap(preview.renderSnapshot(model: model, orbit: orbit, size: CGSize(width: 40, height: 20), scale: 2, isDark: false))
        XCTAssertEqual([snapshot.pixelsWide, snapshot.pixelsHigh], [80, 40])
        let solid = value("model", in: view)
        XCTAssertNotEqual(solid, .null)
        XCTAssertEqual(value("camera", in: view), scene.camera(orbit))
        view.isWireframe = true
        XCTAssertNotEqual(value("model", in: view), .null)
        XCTAssertNotEqual(value("model", in: view), solid)
        view.isAutoRotating = true
        XCTAssertEqual(value("turning", in: view), true)
        view.update(lighting: .soft, isDark: true)
        XCTAssertEqual([value("look", in: view), value("dark", in: view)], ["soft", true])
        XCTAssertEqual(view.lighting, .soft)
        XCTAssertTrue(view.isDark)
        let tint = PlatformColor(red: 0.94, green: 0.94, blue: 0.94)
        view.backgroundTint = tint
        XCTAssertEqual(view.backgroundTint, tint)
        XCTAssertEqual(value("backdrop", in: view), .string(tint.loomSRGBHex))
        view.previewOpacity = 0.5
        XCTAssertEqual(view.previewOpacity, 0.5)
        view.host.frame = CGRect(x: 0, y: 0, width: 100, height: 200)
        XCTAssertEqual(view.orbit, PlatformModelCameraState(radius: radius, aspect: 0.5))
        for content in [nil, NSObject()] {
            view.set(content: content, orbit: orbit, lighting: .studio, isDark: false, onFirstRender: nil)
            XCTAssertNil(view.orbit)
            XCTAssertNil(view.currentImage())
            XCTAssertEqual(value("model", in: view), .null)
        }
    }

    func testWhatIsBehindTheViewShowsAroundTheModel() throws {
        let (view, _) = try liveView(isViewer: false)
        XCTAssertEqual(view.view.backgroundToken, "clear")
        XCTAssertEqual(value("backdrop", in: view), "#00000000")
    }

    func testFirstRenderIsReportedOnceAndOnlyForTheShownModel() throws {
        let (view, model) = try liveView()
        var reports: [Int] = []
        view.set(content: model, orbit: orbit, lighting: .studio, isDark: false) { reports.append(1) }
        view.set(content: nil, orbit: nil, lighting: .studio, isDark: false, onFirstRender: nil)
        finishMainQueue()
        XCTAssertEqual(reports, [])
        view.set(content: model, orbit: orbit, lighting: .studio, isDark: false) { reports.append(2) }
        finishMainQueue()
        XCTAssertEqual(reports, [2])
    }

    func testPointerRotatesPansZoomsAndClicks() throws {
        let (view, _) = try liveView()
        var clicks = 0, interactions: [Bool] = []
        view.onClick = { clicks += 1 }
        view.onInteraction = { interactions.append($0) }
        XCTAssertTrue(view.press(event(.mouseDown, 50, 50, in: view)))
        XCTAssertTrue(view.isInteracting)
        XCTAssertNil(input.dispatchLocal(event(.mouseDragged, 51, 51, in: view)))
        XCTAssertEqual(view.orbit, orbit)
        XCTAssertNil(input.dispatchLocal(event(.mouseUp, 51, 51, in: view)))
        XCTAssertEqual([clicks, interactions.count], [1, 2])
        XCTAssertNotNil(input.dispatchLocal(event(.mouseDragged, 80, 80, in: view)))

        var expected = orbit
        XCTAssertTrue(view.press(event(.mouseDown, 50, 50, in: view)))
        XCTAssertNil(input.dispatchLocal(event(.mouseDragged, 70, 60, in: view)))
        XCTAssertNil(input.dispatchLocal(event(.mouseUp, 70, 60, in: view)))
        expected.rotate(dx: 20, dy: 10)
        XCTAssertEqual(view.orbit, expected)
        XCTAssertEqual(clicks, 1)

        XCTAssertTrue(view.press(event(.mouseDown, 50, 50, .shift, in: view)))
        XCTAssertNil(input.dispatchLocal(event(.mouseDragged, 60, 45, in: view)))
        expected.pan(dx: 10, dy: 5, viewHeight: 100)
        XCTAssertEqual(view.orbit, expected)
        view.set(content: nil, orbit: nil, lighting: .studio, isDark: false, onFirstRender: nil)
        XCTAssertEqual(interactions, [true, false, true, false, true, false])
        XCTAssertNotNil(input.dispatchLocal(event(.mouseDragged, 80, 80, in: view)))
        XCTAssertFalse(view.press(event(.mouseDown, 50, 50, in: view)))
    }

    func testAClickCountsWhenTheEndOfThePressGivesTheViewBack() throws {
        let view = try liveView(isViewer: false).view
        var clicks = 0
        view.onClick = { clicks += 1 }
        view.onInteraction = { [weak view] in if !$0 { view?.onClick = nil } }
        XCTAssertTrue(view.press(event(.mouseDown, 50, 50, in: view)))
        XCTAssertNil(input.dispatchLocal(event(.mouseUp, 50, 50, in: view)))
        XCTAssertEqual(clicks, 1)
    }

    func testTheViewerZoomsAndResetsAndABubbleLeavesTheWheelToTheChat() throws {
        let (view, _) = try liveView()
        XCTAssertTrue(view.scroll(event(.scroll, 50, 50, scroll: 20, in: view)))
        var expected = orbit
        expected.zoom(scale: exp(0.2))
        XCTAssertEqual(try XCTUnwrap(view.orbit).distance, expected.distance, accuracy: 0.001)
        XCTAssertTrue(view.press(event(.mouseDown, 50, 50, clicks: 2, in: view)))
        XCTAssertFalse(view.isInteracting)
        XCTAssertEqual(view.orbit, orbit)
        let bubble = try liveView(isViewer: false).view
        XCTAssertFalse(bubble.scroll(event(.scroll, 50, 50, scroll: 20, in: bubble)))
        XCTAssertTrue(bubble.scroll(event(.scroll, 50, 50, .meta, scroll: 20, in: bubble)))
        XCTAssertNotEqual(bubble.orbit, orbit)
        view.isWireframe = true
        let wire = value("model", in: view)
        XCTAssertTrue(view.scroll(event(.scroll, 50, 50, scroll: 140, in: view)))
        XCTAssertNotEqual(value("model", in: view), wire)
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
