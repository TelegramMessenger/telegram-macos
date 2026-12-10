import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EditVideoToolsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The still is rendered with the tool values and the tint on every change; holding it shows the original with an Original HUD.",
        "Dragging a tool slider updates its value and shows the HUD with the tool title and value; the HUD hides when the drag ends.",
        "Slider values are whole numbers; a bipolar slider (min below 0) snaps to 0 within 2 % of its range, fills from 0 and a double click returns it to 0; a value that doesn't change doesn't re-render.",
        "The tint intensity slider is dimmed to 0.3 and takes no input while its colour is None.",
        "The Tint tab shows the shadows and highlights colours with an intensity slider each; picking a colour selects it.",
        "Done closes once with the tools and the tint; Cancel or Esc close at once without changes and ask to discard otherwise."
    ]

    private final class Calls {
        var actions: [String] = []
        var renders: [[Value]] = []
        var results: [Value] = []
    }

    private func runtime() throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.video_tools.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("videoTools.tools") { _ in
            .list([
                ["id": "enhance", "min": 0, "max": 100],
                ["id": "exposure", "min": -100, "max": 100]
            ])
        }
        libraries.implement("videoTools.swatches") { _ in
            .list([["id": "none", "color": "#00000000"], ["id": "ff4d4d", "color": "#ff4d4d"]])
        }
        libraries.implement("videoTools.valueText") { args in .string(args[0].asInt == 0 ? "" : "v\(args[0].asInt ?? 0)") }
        libraries.implementAction("videoTools.render") { args, _ in calls.renders.append(args) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        libraries.implementAction("ui.confirm") { args, _ in calls.actions.append("confirm " + args[0].text) }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let tools: Value = ["enhance": 0, "exposure": 0]
        let tint: Value = ["shadowsColor": "none", "shadowsIntensity": 50, "highlightsColor": "none", "highlightsIntensity": 50]
        let environment = DefaultEnvironment(strings: ["EditVideo.Export.Brightness": "Brightness"])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["tools": tools, "tint": tint, "initialTools": tools, "initialTint": tint], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func slide(_ runtime: LoomRuntime, _ id: String, _ value: Double) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onChange, id), on: element, arguments: [.double(value)])
        _ = runtime.flush()
    }

    private func scrub(_ runtime: LoomRuntime, _ id: String, _ phase: String) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onScrub, id), on: element, arguments: [.string(phase), .null])
        _ = runtime.flush()
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    func testRowsAndSliders() throws {
        let (runtime, _) = try runtime()
        XCTAssertEqual(runtime.document.meta["backdrop"]?.asString, "blur")
        XCTAssertNotNil(element(runtime, "tool.enhance"))
        let exposure = try XCTUnwrap(element(runtime, "slider.exposure"))
        XCTAssertEqual(exposure.kind, .slider)
        XCTAssertEqual(exposure.style.minValue, -100)
        XCTAssertEqual(exposure.style.maxValue, 100)
        XCTAssertEqual(exposure.style.knob, 17)
        XCTAssertEqual(exposure.style.origin, 0)
        let enhance = try XCTUnwrap(element(runtime, "slider.enhance"))
        XCTAssertEqual(enhance.style.minValue, 0)
        XCTAssertNil(enhance.style.origin)
        XCTAssertEqual(element(runtime, "preview")?.style.image, "videoTools:preview")
    }

    func testSlideRendersAndShowsHud() throws {
        let (runtime, calls) = try runtime()
        try scrub(runtime, "slider.exposure", "start")
        try slide(runtime, "slider.exposure", 29.6)
        XCTAssertEqual(calls.renders.last?.first, ["enhance": 0, "exposure": 30])
        XCTAssertEqual(element(runtime, "hud")?.style.text, "Brightness  30")
        XCTAssertEqual(element(runtime, "slider.exposure")?.style.value, 30)
        let renders = calls.renders.count
        try slide(runtime, "slider.exposure", 30.2)
        XCTAssertEqual(calls.renders.count, renders, "an unchanged whole value doesn't re-render")
        try slide(runtime, "slider.exposure", 30.2)
        try scrub(runtime, "slider.exposure", "end")
        XCTAssertNil(element(runtime, "hud"))
        try scrub(runtime, "slider.exposure", "hover")
        XCTAssertNil(element(runtime, "hud"))
    }

    func testBipolarSnapAndDoubleClick() throws {
        let (runtime, calls) = try runtime()
        try slide(runtime, "slider.exposure", 3.9)
        XCTAssertEqual(element(runtime, "slider.exposure")?.style.value, 0, "within 2 % of the range snaps to 0")
        try slide(runtime, "slider.exposure", -4.2)
        XCTAssertEqual(calls.renders.last?.first, ["enhance": 0, "exposure": -4])
        XCTAssertNil(element(runtime, "hud"), "a double click or a change without a drag shows no HUD")
        try slide(runtime, "slider.enhance", 1.4)
        XCTAssertEqual(calls.renders.last?.first, ["enhance": 1, "exposure": -4], "a slider from 0 doesn't snap")
    }

    func testHoldShowsOriginal() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("preview", [true]))
        _ = runtime.flush()
        XCTAssertEqual(calls.renders.last?[2], .bool(true))
        XCTAssertEqual(element(runtime, "hud")?.style.text, "EditVideo.ToolsController.Original")
        XCTAssertEqual(element(runtime, "preview")?.style.image, "videoTools:preview:original")
        XCTAssertTrue(runtime.handle("preview", [false]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "hud"))
    }

    func testTint() throws {
        let (runtime, calls) = try runtime()
        try tap(runtime, "tab.tint")
        XCTAssertNotNil(element(runtime, "tint"))
        XCTAssertEqual(element(runtime, "slider.shadows")?.style.value, 50)
        XCTAssertEqual(element(runtime, "slider.shadows")?.style.disabled, true)
        XCTAssertEqual(element(runtime, "slider.shadows")?.style.opacity, 0.3)
        try tap(runtime, "shadows.ff4d4d")
        XCTAssertEqual(element(runtime, "slider.shadows")?.style.disabled, false)
        XCTAssertEqual(element(runtime, "slider.shadows")?.style.opacity, 1)
        try slide(runtime, "slider.shadows", 79.6)
        guard case let .record(tint)? = calls.renders.last?[1] else { return XCTFail("no tint render") }
        XCTAssertEqual(tint["shadowsColor"], "ff4d4d")
        XCTAssertEqual(tint["shadowsIntensity"], 80)
    }

    func testDoneOnce() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("slide", ["enhance", "Enhance", 40]))
        try tap(runtime, "done")
        try tap(runtime, "done")
        XCTAssertEqual(calls.results.count, 1)
        guard case let .record(result)? = calls.results.first else { return XCTFail("no result") }
        XCTAssertEqual(result["tools"], ["enhance": 40, "exposure": 0])
    }

    func testCancelWithoutChangesCloses() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("close", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(calls.actions.isEmpty)
    }

    func testCancelWithChangesConfirms() throws {
        let (runtime, calls) = try runtime()
        XCTAssertTrue(runtime.handle("slide", ["enhance", "Enhance", 40]))
        try tap(runtime, "cancel")
        XCTAssertEqual(calls.actions, ["confirm discard"])
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertTrue(runtime.handle("discard", []))
        _ = runtime.flush()
        XCTAssertEqual(calls.results, [.null])
    }

    func testCancelAndDoneButtonsHaveCircularCornerRadius() throws {
        let (runtime, _) = try runtime()
        for id in ["cancel", "done"] {
            let button = try XCTUnwrap(element(runtime, id), id)
            guard case let .record(corners) = button.style.corners else {
                XCTFail("expected corners record for \(id)")
                continue
            }
            XCTAssertEqual(corners["all"]?.asDouble, 20, id)
        }
    }
}
