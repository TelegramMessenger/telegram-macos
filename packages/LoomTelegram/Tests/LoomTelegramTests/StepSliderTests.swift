import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StepSliderTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRustSession, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRustSession) {}
    }

    private func sliders(_ root: Element) -> [Element] {
        var out: [Element] = []
        root.forEachDescendant { if $0.kind == .stepSlider { out.append($0) } }
        return out
    }

    func testStepSliderRowCompilesAndEmitsSelect() throws {
        let source = """
        state size = 1
        Screen {
            Card { StepSliderRow(value: size, steps: ["Never", "1 day", "1 week"], id: "timeout") }
            Card { StepSliderRow(value: 2, steps: [["label": "11"], ["label": "12"], ["label": "13"]], id: "font", markers: [11, 15]) }
        }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        XCTAssertEqual(try Document(data: doc.encoded()), doc)
        let sink = Sink()
        let rt = LoomRustSession(document: doc)
        rt.delegate = sink
        _ = rt.flush()
        let found = sliders(rt.root)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].style.value, 1)
        XCTAssertEqual(found[0].style.steps.asList?.count, 3)
        XCTAssertEqual(found[0].style.steps.asList?.first, .string("Never"))
        XCTAssertEqual(found[1].style.steps.asList?.first, .record(["label": .string("11")]))
        XCTAssertEqual(found[1].style.markers, .list([.int(11), .int(15)]))
        XCTAssertEqual(found[0].style.padding, Insets(top: 12, leading: 14, bottom: 12, trailing: 14))

        FixedMeasurer().layout(rt, in: CGSize(width: 400, height: 600))
        XCTAssertEqual(found[0].frame.height, 70)
        XCTAssertEqual(found[1].frame.height, 40)
        XCTAssertEqual(found[0].frame.width, 360)

        rt.perform(action: try XCTUnwrap(found[0].style.onChange), on: found[0], arguments: [.int(2)])
        XCTAssertEqual(sink.events.count, 1)
        XCTAssertEqual(sink.events[0].0, "select")
        XCTAssertEqual(sink.events[0].1, [.string("timeout"), .int(2)])

        rt.set(slot: try XCTUnwrap(doc.slot(named: "size")), .int(0))
        _ = rt.flush()
        XCTAssertEqual(found[0].style.value, 0)
    }

    func testOnChangeReadsNewValueInsideForEach() throws {
        let source = """
        state rows = [["id": "a"], ["id": "b"]]
        state on = false
        VStack {
            for row, i in rows key row.id {
                Toggle(isOn: $on).onChange { emit("changed", row.id, i, newValue) }
            }
        }
        """
        let doc = try LoomCompiler.compile(source)
        let sink = Sink()
        let rt = LoomRustSession(document: doc)
        rt.delegate = sink
        _ = rt.flush()
        var toggles: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .toggle { toggles.append($0) } }
        XCTAssertEqual(toggles.count, 2)
        rt.writeBinding(toggles[1], .bool(true))
        XCTAssertEqual(sink.events.count, 1)
        XCTAssertEqual(sink.events[0].1, [.string("b"), .int(1), .bool(true)])
    }
}
