import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ReportDetailsFlowTests: XCTestCase {
    private enum Call: Equatable {
        case submit(Value)
        case shake(Value)
    }

    private final class Calls: LoomRuntimeDelegate {
        var values: [Call] = []

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            guard name == "completeReportDetails" else { return }
            values.append(.submit(args.first ?? .null))
        }
    }

    private func screen(_ calls: Calls, comment: String = "") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ReportUI/Sources/ReportUI/Loom/report.details.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.shake") { args, _ in calls.values.append(.shake(args.first ?? .null)) }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Report.AdditionText.Button")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Report.AdditionText.Button"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["headerContentInset"], .int(56))
        XCTAssertEqual(doc.meta["analytics"], .string("report.details"))
        let runtime = LoomRuntime(document: doc, initialState: ["comment": .string(comment)], libraries: libraries, trust: .app)
        runtime.delegate = calls
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, matching predicate: (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if predicate(element) { return element }
            for child in element.children {
                if let match = find(child) { return match }
            }
            return nil
        }
        return find(runtime.root)
    }

    private func input(_ runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(element(runtime, matching: { $0.style.id == "comment" }))
    }

    private func submit(_ runtime: LoomRuntime) throws {
        let input = try input(runtime)
        runtime.perform(action: try XCTUnwrap(input.style.onTap), on: input)
        _ = runtime.flush()
    }

    func testPrimaryAcceptsAnEmptyComment() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let input = try input(runtime)
        XCTAssertEqual(input.kind, .textField)
        XCTAssertEqual(input.style.placeholder, "Report.AdditionText.Placeholder")
        XCTAssertNotNil(element(runtime, matching: { $0.kind == .media && $0.style.image == "lottie:police" }))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.values, [.submit(.string(""))])
        XCTAssertEqual(runtime.value(of: "comment"), .string(""))
    }

    func testReturnSubmitsTheCurrentCommentVerbatim() throws {
        let calls = Calls()
        let runtime = try screen(calls, comment: "Saved draft")
        let input = try input(runtime)
        XCTAssertEqual(input.style.text, "Saved draft")
        let edited = "  First line\nSecond line  "
        runtime.writeBinding(input, .string(edited))
        try submit(runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.values, [.submit(.string(edited))])
        XCTAssertEqual(runtime.value(of: "comment"), .string(edited))
    }

    func testCounterAndBothSubmissionPathsUseUTF16Length() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let input = try input(runtime)
        let boundary = String(repeating: "🙂", count: 64)
        let overflow = boundary + "x"
        runtime.writeBinding(input, .string(String(repeating: "x", count: 83)))
        XCTAssertNil(element(runtime, matching: { $0.kind == .text && $0.style.text == "45" }))
        runtime.writeBinding(input, .string(String(repeating: "🙂", count: 42)))
        XCTAssertNotNil(element(runtime, matching: { $0.kind == .text && $0.style.text == "44" }))
        runtime.writeBinding(input, .string(overflow))
        XCTAssertNotNil(element(runtime, matching: { $0.kind == .text && $0.style.text == "-1" }))
        XCTAssertTrue(runtime.handle("primary"))
        try submit(runtime)
        XCTAssertEqual(calls.values, [.shake(.string("comment")), .shake(.string("comment"))])
        XCTAssertEqual(runtime.value(of: "comment"), .string(overflow))

        runtime.writeBinding(input, .string(boundary))
        XCTAssertNil(element(runtime, matching: { $0.kind == .text && $0.style.text == "0" }))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.values, [.shake(.string("comment")), .shake(.string("comment")), .submit(.string(boundary))])
        XCTAssertEqual(runtime.value(of: "comment"), .string(boundary))
    }

    func testCloseDoesNotSubmitTheDraft() throws {
        let calls = Calls()
        let runtime = try screen(calls, comment: "Draft")
        XCTAssertFalse(runtime.handle("close"))
        XCTAssertTrue(calls.values.isEmpty)
        XCTAssertEqual(runtime.value(of: "comment"), .string("Draft"))
    }

    func testLegacyStickerHeaderAndInputOrderAcrossVariants() throws {
        func items(in runtime: LoomRuntime) -> [Element] {
            var out: [Element] = []
            runtime.root.forEachDescendant {
                if $0.kind == .media || $0.kind == .text || $0.kind == .textField { out.append($0) }
            }
            return out
        }

        let empty = try screen(Calls(), comment: "")
        let emptyItems = items(in: empty)
        XCTAssertEqual(emptyItems.map(\.kind), [.media, .text, .textField])
        XCTAssertEqual(emptyItems[0].style.image, "lottie:police")
        XCTAssertEqual(emptyItems[0].style.width, 120)
        XCTAssertEqual(emptyItems[0].style.height, 120)
        XCTAssertEqual(emptyItems[1].style.text, "Report.AdditionText")
        XCTAssertEqual(emptyItems[1].style.foreground, .token("text"))
        XCTAssertEqual(emptyItems[2].style.id, "comment")
        XCTAssertEqual(emptyItems[2].style.text, "")
        XCTAssertEqual(emptyItems[2].style.placeholder, "Report.AdditionText.Placeholder")
        XCTAssertFalse(emptyItems[2].style.secure)

        let multiline = "The same message appeared twice.\nHere is some additional context."
        let filled = try screen(Calls(), comment: multiline)
        let filledItems = items(in: filled)
        XCTAssertEqual(filledItems.map(\.kind), [.media, .text, .textField])
        XCTAssertEqual(filledItems[2].style.text, multiline)

        let overlimit = String(repeating: "🙂", count: 65)
        let over = try screen(Calls(), comment: overlimit)
        let overItems = items(in: over)
        XCTAssertEqual(overItems.map(\.kind), [.media, .text, .textField, .text])
        XCTAssertEqual(overItems[2].style.text, overlimit)
        XCTAssertEqual(overItems[3].style.text, "-2")
        XCTAssertEqual(overItems[3].style.foreground, .token("red"))
    }
}
