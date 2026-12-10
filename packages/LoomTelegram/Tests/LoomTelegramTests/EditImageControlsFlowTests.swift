import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EditImageControlsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "Cancel calls the editor's cancellation path. Save requests the editor's existing export, including its validation, error and confirmation paths.",
        "Rotate, Flip and Draw invoke the corresponding editor callbacks. The toolbar follows orientation, flip, strokes and graphic entities from the live editor state.",
        "With free aspect selection and no lock, Aspect opens Original, Square, 2x3, 3x5, 3x4, 4x5, 5x7, 9x16 and 16x9. A pick asks the editor to apply the ratio. Dismissal changes nothing.",
        "With an existing aspect lock, Aspect clears it directly. Fixed-size mode keeps the button visible and ignores taps.",
        "Cutout is visible and invokes its callback only when offered by the editor.",
        "Cancel is localized. Save uses the caller's title when supplied, otherwise localized Done. Tool accessibility labels are localized.",
    ]

    private static let ratios = ["Original", "Square", "2x3", "3x5", "3x4", "4x5", "5x7", "9x16", "16x9"]

    private final class Calls {
        var record: [(String, [Value])] = []
        var update: ((Value) -> Void)?
        var menu: ((Value) -> Void)?
    }

    private final class Toolbar {
        let calls = Calls()
        let runtime: LoomRuntime

        init(trust: LoomTrust = .app) throws {
            var url = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { url.deleteLastPathComponent() }
            url.appendPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.editcontrols.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: trust)
            let calls = self.calls
            libraries.implementSource("editImageControls.state") { [weak calls] _, _, update in
                calls?.update = update
                return { [weak calls] in calls?.update = nil }
            }
            for action in ["save", "rotate", "flip", "draw", "setAspect", "cutout"] {
                libraries.implementAction("editImageControls." + action) { [weak calls] args, _ in
                    calls?.record.append((action, args))
                }
            }
            libraries.implementAction("ui.done") { [weak calls] args, _ in calls?.record.append(("done", args)) }
            libraries.implementAction("ui.menu") { [weak calls] args, call in
                calls?.record.append(("menu", args))
                let name = args[0].text
                calls?.menu = { call.send(name, [$0]) }
            }
            let environment = DefaultEnvironment(strings: [
                "SelectAreaControl.Dimension.Original": "Original",
                "SelectAreaControl.Dimension.Square": "Square",
            ])
            runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: trust)
            runtime.activateSources()
        }

        func update(
            rotated: Bool = false, flipped: Bool = false, drawn: Bool = false, aspectSelected: Bool = false,
            allowsAspect: Bool = true, allowsCutout: Bool = false, doneTitle: Value = .null
        ) {
            calls.update?(.record([
                "orientation": rotated ? .string("left") : .null,
                "flipped": .bool(flipped),
                "paintingCount": .int(drawn ? 1 : 0),
                "entityCount": .int(0),
                "dimension": .string(aspectSelected ? "square" : "none"),
                "settingsKind": .string(allowsAspect ? "plain" : "disableSizes"),
                "hasCutoutHandler": .bool(allowsCutout),
                "doneTitle": doneTitle,
                "aspects": .list(["original", "square", "2x3", "3x5", "3x4", "4x5", "5x7", "9x16", "16x9"].map(Value.string)),
            ]))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            var match: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == id { match = element }
            }
            return match
        }

        var aspectSelected: Bool? {
            element("aspect")?.children.first?.style.hoverImage.isEmpty
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            _ = runtime.flush()
        }

        func pickAspect(_ index: Int) {
            calls.menu?(.int(index))
            calls.menu = nil
            let delivered = XCTestExpectation(description: "Menu reply delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter().wait(for: [delivered], timeout: 1), .completed)
            _ = runtime.flush()
        }
    }

    func testCancelAndSaveReturnToTheEditor() throws {
        let toolbar = try Toolbar()
        toolbar.update()
        try toolbar.tap("save")
        try toolbar.tap("save")
        try toolbar.tap("cancel")
        XCTAssertEqual(toolbar.calls.record.map(\.0), ["save", "save", "done"])
        XCTAssertEqual(toolbar.calls.record.last?.1, [.null])
    }

    func testToolCallbacksAndLiveSelection() throws {
        let toolbar = try Toolbar()
        toolbar.update()
        let labels = ["rotate": "Rotate", "flip": "Flip", "draw": "Draw", "aspect": "AspectRatio"]
        for (id, label) in labels {
            let tool = try XCTUnwrap(toolbar.element(id))
            XCTAssertEqual(tool.style.accessibilityLabel, "VoiceOver.Common." + label)
            XCTAssertEqual(tool.children.first?.style.hoverImage, "editImageControls:" + id + ":hover")
        }
        try toolbar.tap("rotate")
        try toolbar.tap("flip")
        try toolbar.tap("draw")
        XCTAssertEqual(toolbar.calls.record.map(\.0), ["rotate", "flip", "draw"])

        toolbar.update(rotated: true, flipped: true, drawn: true, aspectSelected: true)
        for id in labels.keys {
            XCTAssertEqual(toolbar.element(id)?.children.first?.style.hoverImage, "")
        }
        toolbar.update()
        XCTAssertEqual(toolbar.element("rotate")?.children.first?.style.hoverImage, "editImageControls:rotate:hover")
        XCTAssertEqual(toolbar.calls.record.count, 3)
    }

    func testAspectMenuOrderPicksAndClear() throws {
        let toolbar = try Toolbar()
        toolbar.update()
        try toolbar.tap("aspect")
        XCTAssertEqual(toolbar.calls.record.map(\.0), ["menu"])
        XCTAssertEqual(toolbar.calls.record.first?.1, [.string("aspectPicked"), .list(Self.ratios.map(Value.string))])
        XCTAssertEqual(toolbar.aspectSelected, false)
        for index in Self.ratios.indices {
            try toolbar.tap("aspect")
            toolbar.pickAspect(index)
            XCTAssertEqual(toolbar.calls.record.last?.0, "setAspect")
            XCTAssertEqual(toolbar.calls.record.last?.1, [.int(index)])
        }
        try toolbar.tap("aspect")
        toolbar.pickAspect(-1)
        XCTAssertEqual(toolbar.calls.record.last?.0, "menu")
        toolbar.update(aspectSelected: true)
        try toolbar.tap("aspect")
        XCTAssertEqual(toolbar.calls.record.last?.0, "setAspect")
        XCTAssertEqual(toolbar.calls.record.last?.1, [.null])
        toolbar.update()
        XCTAssertEqual(toolbar.aspectSelected, false)
    }

    func testFixedAspectNeverCallsTheEditorOrOpensAMenu() throws {
        let toolbar = try Toolbar()
        for selected in [false, true] {
            toolbar.update(aspectSelected: selected, allowsAspect: false)
            try toolbar.tap("aspect")
            _ = toolbar.runtime.handle("aspectPicked", [.int(1)])
        }
        XCTAssertTrue(toolbar.calls.record.isEmpty)
    }

    func testCutoutVisibilityAndAction() throws {
        let toolbar = try Toolbar()
        toolbar.update()
        XCTAssertNil(toolbar.element("cutout"))
        _ = toolbar.runtime.handle("cutout")
        XCTAssertTrue(toolbar.calls.record.isEmpty)
        toolbar.update(allowsCutout: true)
        XCTAssertEqual(toolbar.element("cutout")?.style.accessibilityLabel, "EditImage.Controls.CutOutObject")
        try toolbar.tap("cutout")
        XCTAssertEqual(toolbar.calls.record.map(\.0), ["cutout"])
    }

    func testSaveTitleUsesLocalizedFallbackAndPreservesCustomTitle() throws {
        let toolbar = try Toolbar()
        toolbar.update()
        XCTAssertEqual(toolbar.element("cancel")?.children.first?.style.text, "Modal.Cancel")
        XCTAssertEqual(toolbar.element("save")?.children.first?.style.text, "Navigation.Done")
        toolbar.update(doneTitle: .string("Apply"))
        XCTAssertEqual(toolbar.element("save")?.children.first?.style.text, "Apply")
        toolbar.update(doneTitle: .string(""))
        XCTAssertEqual(toolbar.element("save")?.children.first?.style.text, "")
    }

    func testEditorCapabilitiesRequireAppTrust() {
        XCTAssertThrowsError(try Toolbar(trust: .user))
    }
}
