import InputDataUI
import LoomApp
import LoomTelegram
import TelegramTheme
import XCTest
@testable import ImageCanvasUI

func canvasFixture(_ image: LoomPixelImage, _ entities: [EditImageCanvasEntity], options: EditImageCanvasOptions = EditImageCanvasOptions()) -> EditImageCanvasSession {
    EditImageCanvasSession(image: image, actions: [], entities: entities, context: nil, updatedImage: { _, _ in },
        closeHandler: {}, options: options, savedTools: ([:], 0),
        persistToolSettings: false)
}

extension EditImageCanvasSession {
    var undoDepth: Int {
        var depth = 0
        while state.page.canUndo {
            send(.undo)
            depth += 1
        }
        for _ in 0 ..< depth { send(.redo) }
        return depth
    }

    var configuration: LoomScreenConfiguration {
        var screen = LoomScreenConfiguration()
        bind(&screen)
        return screen
    }
}

final class ImageCanvasCompactionTests: XCTestCase {
    func testTheReactionToolOfAStoryAddsAHeartUpToTheLimit() throws {
        try skipWithoutCanvasPainter()
        let options = EditImageCanvasOptions(initialTool: "reaction", embeddedInStory: true, maximumStoryReactions: 2)
        let screen = canvasFixture(try canvasBitmap(90, 160), [], options: options)
        for count in [1, 2, 2] {
            screen.handleAppear()
            XCTAssertEqual(screen.state.entities.count, count)
        }
        for entity in screen.state.entities {
            guard case let .reaction(_, reaction, _)? = entity.storyMediaArea else { return XCTFail("Expected an area with a reaction") }
            XCTAssertEqual(reaction, .builtin("\u{2764}"))
        }
    }

    func testDrawingActionsUseTheBundledHandlers() throws {
        let image = try canvasBitmap(80, 60)
        let screen = canvasFixture(image, [])
        let document = try LoomScreenSource.bundled(id: "media.image_canvas", bundle: .module).document()
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.implementAction("ui.publish") { values, _ in values.first.map(screen.perform) }
        let runtime = LoomRustSession(document: document, libraries: libraries, trust: .app)
        runtime.set("data", screen.stateValue())
        screen.stateUpdater = { [weak runtime] in _ = runtime?.handle("canvasChanged", [$0]) }
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), screen.stateValue())

        func send(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args), name)
            _ = runtime.flush()
        }

        for (name, expected) in zip(["arrow", "marker", "neon", "blur", "eraser", "pen"], [1, 2, 3, 4, 5, 0]) {
            send("selectTool", [.string(name)])
            XCTAssertEqual(screen.state.page.tool, expected)
        }
        send("selectTool", [.string("invalid")])
        XCTAssertEqual(screen.state.page.tool, 0)
        send("selectPresetColor", [.string(" #12345680 ")])
        XCTAssertEqual(screen.state.page.color, EditImageCanvasColor(rgb: 0x123456, alpha: 128 / 255))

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
        let fallback = try canvasBitmap(2, 2)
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
        let image = try canvasBitmap(80, 60)
        let screen = canvasFixture(image, [])
        let document = try LoomScreenSource.bundled(id: "media.image_canvas", bundle: .module).document()
        var element: Element?
        LoomRustSession(document: document, libraries: LoomLibraries([LoomTelegramLibraries.ui]), trust: .app).root.forEachDescendant { if $0.style.image == "canvas:area" { element = $0 } }

        XCTAssertNil(screen.configuration.media)
        let layers = try XCTUnwrap(screen.configuration.layers)
        let area = try XCTUnwrap(layers(XCTUnwrap(element).slot))
        XCTAssertTrue(area.layer.masksToBounds)
        XCTAssertNotNil(screen.canvas.layer(for: "canvas:caption"))
        XCTAssertNil(screen.canvas.layer(for: "canvas:eyedropper"))
        XCTAssertTrue(area.playsMedia)
        for plays in [true, false] {
            area.setPlayable(plays)
            XCTAssertEqual(screen.canvas.drawView.animator.isActive, plays)
        }
    }
}
