import InputDataUI
import LoomApp; import LoomCore
import LoomTelegram
import SwiftSignalKit
import XCTest
@testable import ImageCanvasUI

final class VideoEditorConfigurationTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/unused-video-fixture.mp4")

    func testCropAndToolsDeliverNativeResults() throws {
        let still = try canvasBitmap(40, 24)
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
        var delivered: LoomPixelImage?
        _ = images.loadImage("videoTools:preview:0", size: CGSize(width: 40, height: 24), scale: 1) { image, _ in delivered = image }
        XCTAssertEqual(delivered?.width, 40)
        XCTAssertEqual(delivered?.height, 24)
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
        let runtime = LoomRustSession(document: document, initialState: screen.state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        for _ in 0..<2 { XCTAssertTrue(runtime.handle("discard")) }
        XCTAssertEqual(cancelled, 1)
    }

    func testAnExportWithoutAVideoEditorFailsAndLeavesNoFile() {
        let previous = Platform.current
        Platform.install(Platform.headless())
        defer { Platform.install(previous) }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        for (tools, isStreaming) in [([:], true), ([.contrast: 20], true), ([.contrast: 20], false)] as [([EditVideoTool: Int], Bool)] {
            let spec = EditVideoRenderSpec(url: url, trimStart: 0, trimEnd: 1, isMuted: false, tools: tools), done = expectation(description: "finished")
            var results: [Bool] = []
            let export = EditVideoExport.exportProgressively(spec, to: output, useStreamingWriter: isStreaming).start(next: { event in
                if case let .completed(isSaved) = event { results.append(isSaved) }
            }, completed: { done.fulfill() })
            wait(for: [done], timeout: 10)
            export.dispose()
            XCTAssertEqual(results, [false])
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }
}
