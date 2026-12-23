import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ImageCanvasUI

final class VideoEditorConfigurationTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/unused-video-fixture.mp4")

    func testCropAndToolsDeliverNativeResults() throws {
        let pixels = [UInt8](repeating: 0, count: 40 * 24 * 4)
        let still = try XCTUnwrap(LoomBitmap.image(pixels, width: 40, height: 24, bytesPerRow: 160, space: LoomRasterSpace.sRGB))
        let crop = CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.5)
        let orientation = EditVideoOrientation(degrees: 90, mirrored: true)
        var result: (EditVideoOrientation, CGRect?)?
        let screen = EditVideoCropImages.preview(still, orientation: orientation, crop: crop) { result = ($0, $1) }
        XCTAssertEqual(screen.state["stillWidth"], .int(40))
        XCTAssertEqual(screen.state["selection"], ["x": 0.1, "y": 0.2, "w": 0.6, "h": 0.5])
        screen.finish(.null)
        XCTAssertNil(result)
        screen.finish(["degrees": 90, "mirrored": true, "crop": ["x": "0.1", "y": 0.2, "w": 0.6, "h": 0.5]])
        XCTAssertEqual(result?.0, orientation)
        XCTAssertEqual(result?.1, crop)

        var toolsResult: ([EditVideoTool: Int], EditVideoTint)?
        let spec = EditVideoRenderSpec(url: url, trimStart: 0, trimEnd: 1, isMuted: false, tools: [.contrast: 24])
        let tools = EditVideoToolsSession.preview(still, spec: spec) { toolsResult = ($0, $1) }
        XCTAssertEqual(tools.state["previewWidth"], .int(40))
        XCTAssertEqual(tools.state["previewHeight"], .int(24))
        let images = tools.images
        XCTAssertTrue(images.handles("videoTools:preview:0"))
        XCTAssertFalse(images.handles("other:preview"))
        var delivered: [CGSize?] = []
        _ = images.loadImage("videoTools:preview:0", size: CGSize(width: 40, height: 24), scale: 1) { image, _ in delivered.append(image?.pixelSize) }
        XCTAssertEqual(delivered, [CGSize(width: 40, height: 24)])
        tools.finish(["tools": ["contrast": 12, "fade": 0, "unknown": 99], "tint": ["shadowsColor": "a4edae"]])
        XCTAssertEqual(toolsResult?.0, [.contrast: 12])
        XCTAssertEqual(toolsResult?.1, EditVideoTint(shadowsColor: 0xa4edae))
    }

    func testBundledVideoEditorRoutesCancelOnlyOnce() throws {
        var cancelled = 0
        let session = EditVideoEditorSession(context: nil, url: url, edited: nil, onCancelled: { cancelled += 1 }, completion: { _, _ in XCTFail("Unexpected export") })
        var screen = LoomScreenConfiguration()
        session.bind(&screen)
        let document = try LoomScreenSource.bundled(id: "media.video_editor", bundle: .module).document()
        let libraries = try XCTUnwrap(screen.libraries)
        libraries.declare(LoomTelegramLibraries.ui)
        libraries.implementAction("ui.done") { args, _ in session.finish(args.first ?? .null) }
        let runtime = LoomRuntime(document: document, initialState: screen.state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        for _ in 0..<2 { XCTAssertTrue(runtime.handle("discard")) }
        XCTAssertEqual(cancelled, 1)
    }
}
