import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InputSwapSuggestionsFlowTests: XCTestCase {
    private final class Events: LoomRuntimeDelegate {
        var actions: [(String, [Value])] = []

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            actions.append((name, args))
        }
    }

    private final class FixedMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, CGFloat(element.style.text.count * 8)), height: 24)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 24, height: 24) }
    }

    private func makeScreen(lazy: Bool = true) throws -> (LoomRuntime, Document, Events) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatHistoryModel/Sources/ChatHistoryModel/Loom/input.swap.suggestions.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, lazy: lazy, libraries: libraries, trust: .app)
        let events = Events()
        runtime.delegate = events
        _ = runtime.flush()
        return (runtime, document, events)
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        var all: [Element] = []
        func collect(_ element: Element) {
            all.append(element)
            for index in 0..<element.rowCount { _ = runtime.realize(element, row: index) }
            element.children.forEach(collect)
        }
        collect(runtime.root)
        return all
    }

    private func absoluteFrame(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.layoutParent
        while let ancestor = parent {
            frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
            parent = ancestor.layoutParent
        }
        return frame
    }

    private func row(_ id: String, media: String, label: String) -> Value {
        .record(["id": .string(id), "media": .string(media), "label": .string(label)])
    }

    func testRowsLayoutSelectionAndUpdates() throws {
        let (runtime, document, events) = try makeScreen(lazy: true)
        XCTAssertEqual(document.meta["background"], .string("clear"))
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))
        XCTAssertEqual(document.meta["structuralAnimation"], .double(0.2))

        let initial = [
            row("101", media: "swapClue:101:r1", label: "Smile"),
            row("102", media: "swapClue:102:r2", label: "Heart"),
            row("103", media: "swapClue:103:r3", label: "Fire"),
        ]
        XCTAssertTrue(runtime.handle("update", [.list(initial)]))
        _ = runtime.flush()

        let all = elements(runtime)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 220, height: 40))

        XCTAssertNotNil(all.first { $0.kind == .hscroll })
        XCTAssertNotNil(all.first { $0.kind == .hlist })

        for (index, id) in ["101", "102", "103"].enumerated() {
            let cell = try XCTUnwrap(all.first { $0.style.id == "swap.\(id)" })
            XCTAssertEqual(absoluteFrame(cell), CGRect(x: CGFloat(index * 40), y: 0, width: 40, height: 40))
            XCTAssertEqual(cell.style.accessibilityRole, "button")
            let media = try XCTUnwrap(cell.children.first { $0.kind == .media })
            XCTAssertEqual(media.style.image, "swapClue:\(id):r\(index + 1)")
            XCTAssertEqual(media.frame.size, CGSize(width: 30, height: 30))
        }

        let second = try XCTUnwrap(all.first { $0.style.id == "swap.102" })
        XCTAssertEqual(second.style.accessibilityLabel, "Heart")
        runtime.perform(action: try XCTUnwrap(second.style.onTap), on: second)
        _ = runtime.flush()
        XCTAssertEqual(events.actions.count, 1)
        XCTAssertEqual(events.actions[0].0, "select")
        XCTAssertEqual(events.actions[0].1, [.string("102")])

        let updated = [
            row("103", media: "swapClue:103:r3", label: "Fire"),
            row("104", media: "swapClue:104:r4", label: "Star"),
        ]
        XCTAssertTrue(runtime.handle("update", [.list(updated)]))
        _ = runtime.flush()
        let refreshed = elements(runtime)
        XCTAssertNil(refreshed.first { $0.style.id == "swap.101" })
        XCTAssertNotNil(refreshed.first { $0.style.id == "swap.103" })
        XCTAssertNotNil(refreshed.first { $0.style.id == "swap.104" })
    }
}
