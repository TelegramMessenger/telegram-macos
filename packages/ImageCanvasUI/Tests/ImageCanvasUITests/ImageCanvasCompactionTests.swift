import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import Colors
import TelegramTheme
import XCTest
@testable import ImageCanvasUI

func canvasFixture(_ image: CGImage, _ entities: [EditImageCanvasEntity]) -> EditImageCanvasSession {
    EditImageCanvasSession(image: image, actions: [], entities: entities, context: nil, updatedImage: { _, _ in },
        closeHandler: {}, options: EditImageCanvasOptions(), initialToolSettings: (EditImageCanvasToolSettings.defaults(), .pen),
        persistToolSettings: false)
}

extension EditImageCanvasSession {
    var configuration: LoomScreenConfiguration {
        var screen = LoomScreenConfiguration()
        bind(&screen)
        return screen
    }
}

final class ImageCanvasCompactionTests: XCTestCase {
    func testDrawingActionsUseTheBundledHandlers() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let screen = canvasFixture(image, [])
        let document = try LoomScreenSource.bundled(id: "media.image_canvas", bundle: .module).document()
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.implementAction("ui.publish") { values, _ in values.first.map(screen.perform) }
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.set("data", screen.stateValue())
        screen.stateUpdater = { [weak runtime] in _ = runtime?.handle("canvasChanged", [$0]) }
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), screen.stateValue())

        func send(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args), name)
            _ = runtime.flush()
        }

        for (name, expected) in zip(["arrow", "marker", "neon", "blur", "eraser", "pen"], [.arrow, .marker, .neon, .blur, .eraser, .pen] as [EditImageCanvasTool]) {
            send("selectTool", [.string(name)])
            XCTAssertEqual(screen.state.tool, expected)
        }
        send("selectTool", [.string("invalid")])
        XCTAssertEqual(screen.state.tool, .pen)
        send("selectPresetColor", [.string(" #12345680 ")])
        XCTAssertEqual(screen.state.currentColor, EditImageCanvasColor(rgb: 0x123456, alpha: 128 / 255))

        for kind in ["rectangle", "ellipse", "star", "bubble", "arrow"] {
            send("shapePicked", [.string(kind)])
        }
        let entities = screen.state.entities
        XCTAssertEqual(entities.count, 5)
        let sizes = entities.prefix(4).map { $0.localSize { _, _ in .zero } }
        XCTAssertEqual(sizes, [CGSize(width: 40, height: 30), CGSize(width: 40, height: 30), CGSize(width: 40, height: 40), CGSize(width: 40, height: 28)])
        send("cycleVectorType")
        guard case let .vector(vector)? = screen.state.selectedEntity?.content else { return XCTFail("Expected the selected arrow") }
        XCTAssertEqual(vector.type, .twoSidedArrow)
        send("deleteSelected")
        XCTAssertEqual(screen.state.entities, Array(entities.dropLast()))
        send("undo")
        XCTAssertEqual(screen.state.entities.count, 5)
        send("redo")
        XCTAssertEqual(screen.state.entities, Array(entities.dropLast()))
        send("clearAllConfirmed")
        XCTAssertTrue(screen.state.entities.isEmpty)
        send("undo")
        XCTAssertEqual(screen.state.entities, Array(entities.dropLast()))
    }

    func testCanvasImagesComeFromTheThemeExceptSnapshots() throws {
        let fallback = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let base = LoomUIEnvironment {
            var theme = LoomTheme.light
            theme.images = { _ in fallback }
            return LoomUIContext(theme: theme, localize: { $0 })
        }
        let image = try XCTUnwrap(EditImageCanvasLoomLibrary.environment(base).context.theme.images)
        for name in ["canvas:redo", "canvas:spectrum", "canvas:shape:rectangle", "canvas:textStyle:filled", "canvas:toolBg:pen", "canvas:toolTip:pen:#123456", "canvas:snapshot:0", "theme:Icon_EditImageUndo:white"] {
            XCTAssertTrue(image(name) === fallback, name)
        }
    }

    func testCanvasLayersComeFromTheArea() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let screen = canvasFixture(image, [])
        func element(_ name: String) -> Element {
            let node = Node(kind: .media, props: [Prop(.image, .constant(.string(name)))])
            return LoomRuntime(document: Document(nodes: [node]), trust: .app).root
        }

        XCTAssertNil(screen.configuration.media)
        let layers = try XCTUnwrap(screen.configuration.layers)
        let area = try XCTUnwrap(layers(element("canvas:area")))
        XCTAssertTrue(area.layer.masksToBounds)
        XCTAssertNotNil(layers(element("canvas:caption")))
        XCTAssertNil(layers(element("canvas:eyedropper")))
    }
}
