import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class TimeRangeSelectorFlowTests: XCTestCase {
    private func time(_ hours: Int, _ minutes: Int, seconds: Value = .null) -> Value {
        ["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds]
    }

    private func screen(to: Value, results: @escaping (Value) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("DateSelectorUI/Sources/DateSelectorUI/Loom/app.time_range_picker.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in results(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], "modal")
        XCTAssertEqual(document.meta["button"], "Modal.Save")
        XCTAssertEqual(document.meta["analytics"], "app.time_range_picker")
        XCTAssertEqual(document.meta["closeButton"], true)
        XCTAssertEqual(document.meta["width"], 310)
        XCTAssertEqual(document.meta["height"], 300)
        XCTAssertEqual(document.meta["returnKey"], "primary")
        XCTAssertEqual(document.meta["autoFocus"], false)
        let runtime = LoomRuntime(document: document, initialState: [
            "from": time(9, 5, seconds: 12), "to": to, "fromLabel": "Opening time", "toLabel": "Closing time",
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return try XCTUnwrap(find(runtime.root), id)
    }

    func testLayoutAndUntouchedValuesAreReturned() throws {
        var results: [Value] = []
        let runtime = try screen(to: time(24, 0)) { results.append($0) }
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 310, height: 300))
        XCTAssertEqual(try element("from", in: runtime).frame, CGRect(x: 20, y: 0, width: 115, height: 55))
        XCTAssertEqual(try element("to", in: runtime).frame, CGRect(x: 175, y: 0, width: 115, height: 55))
        XCTAssertEqual(try element("from.picker", in: runtime).frame, CGRect(x: 0, y: 25, width: 115, height: 30))
        XCTAssertEqual(try element("from.picker", in: runtime).kind, .timePicker)
        XCTAssertEqual(try element("from.picker", in: runtime).style.markers, time(9, 5, seconds: 12))
        XCTAssertEqual(try element("to.picker", in: runtime).style.markers, time(24, 0))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [["from": time(9, 5, seconds: 12), "to": time(24, 0)]])
    }

    func testPickedTimesAreShownAndReturnedInPickerOrder() throws {
        var results: [Value] = []
        let runtime = try screen(to: time(18, 5)) { results.append($0) }
        for (id, value) in [("from.picker", time(8, 30, seconds: 12)), ("to.picker", time(23, 59))] {
            let picker = try element(id, in: runtime)
            runtime.perform(action: try XCTUnwrap(picker.style.onChange), on: picker, arguments: [value])
            _ = runtime.flush()
        }
        XCTAssertEqual(try element("from.picker", in: runtime).style.markers, time(8, 30, seconds: 12))
        XCTAssertEqual(try element("to.picker", in: runtime).style.markers, time(23, 59))
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [["from": time(8, 30, seconds: 12), "to": time(23, 59)]])
    }

    func testDismissalLeavesTheCallerUntouched() throws {
        var results: [Value] = []
        let runtime = try screen(to: time(18, 0)) { results.append($0) }
        let picker = try element("from.picker", in: runtime)
        runtime.perform(action: try XCTUnwrap(picker.style.onChange), on: picker, arguments: [time(11, 0)])
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertTrue(results.isEmpty)
    }

    func testLegacyLabelsAndColumnOrder() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("DateSelectorUI/Sources/DateSelectorUI/Loom/app.time_range_picker.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["button"], "Modal.Save")
        XCTAssertEqual(document.meta["width"], 310)
        XCTAssertEqual(document.meta["height"], 300)

        for toTime in [time(18, 0), time(24, 0)] {
            let runtime = LoomRuntime(document: document, initialState: [
                "from": time(9, 5),
                "to": toTime,
                "fromLabel": "BusinessHours.SetOpeningTime",
                "toLabel": "BusinessHours.SetClosingTime",
            ], libraries: libraries, trust: .app)
            _ = runtime.flush()
            var items: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .text || $0.kind == .timePicker { items.append($0) } }
            XCTAssertEqual(items.map(\.kind), [.text, .timePicker, .text, .timePicker])
            XCTAssertEqual(items[0].style.text, "BusinessHours.SetOpeningTime")
            XCTAssertEqual(items[1].style.id, "from.picker")
            XCTAssertEqual(items[1].style.accessibilityLabel, "BusinessHours.SetOpeningTime")
            XCTAssertEqual(items[1].style.markers, time(9, 5))
            XCTAssertEqual(items[2].style.text, "BusinessHours.SetClosingTime")
            XCTAssertEqual(items[3].style.id, "to.picker")
            XCTAssertEqual(items[3].style.accessibilityLabel, "BusinessHours.SetClosingTime")
            XCTAssertEqual(items[3].style.markers, toTime)
        }
    }
}
