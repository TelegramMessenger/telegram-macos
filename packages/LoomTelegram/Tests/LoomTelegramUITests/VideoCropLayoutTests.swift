import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class VideoCropLayoutTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.video_crop.loom"), encoding: .utf8)
    }

    private func element(_ id: String, in view: LoomView) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found, id)
    }

    func testLegacyEditorLayoutAt720x600() throws {
        let doc = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()

        let area = view.rect(of: try element("crop-area", in: view))
        let reset = view.rect(of: try element("reset", in: view))
        let cancel = view.rect(of: try element("cancel", in: view))
        let done = view.rect(of: try element("done", in: view))
        let rotate = view.rect(of: try element("rotate", in: view))
        let aspect = view.rect(of: try element("aspect", in: view))

        XCTAssertEqual(cancel.size, NSMakeSize(40, 40))
        XCTAssertEqual(done.size, NSMakeSize(40, 40))
        XCTAssertEqual(cancel.minX, 140)
        XCTAssertEqual(done.maxX, 580)
        XCTAssertEqual(rotate.minX, floor((720 - 140) / 2))
        XCTAssertEqual(aspect.maxX, rotate.minX + 140)
        XCTAssertEqual(min(cancel.minY, 600 - cancel.maxY), 16)
        XCTAssertEqual(area.minX, 24)
        XCTAssertEqual(area.width, 672)
        XCTAssertEqual(area.minY, 24)
        XCTAssertEqual(reset.minY - area.maxY, 16)
        XCTAssertEqual(cancel.minY - reset.maxY, 16)
        XCTAssertEqual(reset.midX, 360, accuracy: 0.5)
        XCTAssertEqual(reset.height, 17)
        XCTAssertEqual(area.height, 600 - 129, "the screen fits the still into width - 48 x height - 129")
    }

    func testCropBoxSitsOnTheFittedStill() throws {
        let doc = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let frame = NSRect(x: 0, y: 0, width: 720, height: 600)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.runtime.set("stillWidth", .int(640))
        view.runtime.set("stillHeight", .int(360))
        view.runtime.set("selection", .record(["x": .double(0.25), "y": .double(0.25), "w": .double(0.5), "h": .double(0.5)]))
        view.updateNow()

        let box = view.rect(of: try element("crop-box", in: view))
        XCTAssertEqual(box, NSRect(x: 24, y: 24 + floor((471 - 378) / 2), width: 672, height: 378))
        let border = view.rect(of: try element("crop-border", in: view))
        XCTAssertEqual(border, NSRect(x: box.minX + 167.5, y: box.minY + 94, width: 337, height: 190))

        view.runtime.set("degrees", .int(90))
        view.updateNow()
        let turned = view.rect(of: try element("crop-box", in: view))
        XCTAssertEqual(turned, NSRect(x: 24 + floor((672 - 264) / 2), y: 24, width: 264, height: 471))
    }
}
