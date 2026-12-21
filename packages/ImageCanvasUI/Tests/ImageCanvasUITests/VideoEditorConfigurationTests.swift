import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import XCTest
@testable import ImageCanvasUI

final class VideoEditorConfigurationTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/unused-video-fixture.mp4")

    func testCropAndToolsDeliverNativeResults() throws {
        let still = try XCTUnwrap(CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let crop = CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.5)
        let orientation = EditVideoOrientation(degrees: 90, mirrored: true)
        var result: (EditVideoOrientation, CGRect?)?
        let screen = EditVideoCropImages.make(still: still, orientation: orientation, crop: crop,
            analyticsContext: nil, size: CGSize(width: 720, height: 600)) { result = ($0, $1) }
        XCTAssertEqual(screen.state["stillWidth"], .int(40))
        XCTAssertEqual(screen.state["selection"], ["x": 0.1, "y": 0.2, "w": 0.6, "h": 0.5])
        let finish = try XCTUnwrap(screen.onResult)
        finish(.null)
        XCTAssertNil(result)
        finish(["degrees": 90, "mirrored": true, "crop": ["x": "0.1", "y": 0.2, "w": 0.6, "h": 0.5]])
        XCTAssertEqual(result?.0, orientation)
        XCTAssertEqual(result?.1, crop)

        var toolsResult: ([EditVideoTool: Int], EditVideoTint)?
        let spec = EditVideoRenderSpec(url: url, trimStart: 0, trimEnd: 1, isMuted: false, tools: [.contrast: 24])
        let tools = EditVideoToolsSession.make(still: still, spec: spec, analyticsContext: nil,
            size: CGSize(width: 720, height: 600)) { toolsResult = ($0, $1) }
        XCTAssertNil(tools.libraries)
        XCTAssertNil(screen.libraries)
        XCTAssertEqual(tools.state["previewWidth"], .int(40))
        XCTAssertEqual(tools.state["previewHeight"], .int(24))
        let images = try XCTUnwrap(tools.images)
        XCTAssertTrue(images.handles("videoTools:preview:0"))
        XCTAssertFalse(images.handles("other:preview"))
        var delivered: CGImage?
        _ = images.loadImage("videoTools:preview:0", size: CGSize(width: 40, height: 24), scale: 1) { image, _ in delivered = image }
        XCTAssertEqual(delivered?.width, 40)
        XCTAssertEqual(delivered?.height, 24)
        try XCTUnwrap(tools.onResult)(["tools": ["contrast": 12, "fade": 0, "unknown": 99], "tint": ["shadowsColor": "a4edae"]])
        XCTAssertEqual(toolsResult?.0, [.contrast: 12])
        XCTAssertEqual(toolsResult?.1, EditVideoTint(shadowsColor: 0xa4edae))
    }

    func testBundledVideoEditorRoutesCancelOnlyOnce() throws {
        var cancelled = 0
        let screen = EditVideoEditorSession.make(context: nil, url: url, edited: nil, analyticsContext: nil,
            size: CGSize(width: 720, height: 600), onCancelled: { cancelled += 1 }, completion: { _, _ in XCTFail("Unexpected export") })
        let document = try LoomScreenSource.bundled(id: "media.video_editor", bundle: .module).document()
        let libraries = try XCTUnwrap(screen.libraries)
        libraries.declare(LoomTelegramLibraries.ui)
        libraries.implementAction("ui.done") { args, _ in screen.onResult?(args.first ?? .null) }
        let runtime = LoomRuntime(document: document, initialState: screen.state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        for _ in 0..<2 { XCTAssertTrue(runtime.handle("discard")) }
        XCTAssertEqual(cancelled, 1)
    }
}
