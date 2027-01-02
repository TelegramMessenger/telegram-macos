import XCTest
import Foundation
@testable import Localization

final class ArgumentFormattingTests: XCTestCase {
    func testCanonicalSpellingsKeepTheirOwnPlaceholderPositions() {
        let composed = "Caf\u{e9}: %@ — Cafe\u{301} (%d)"
        let decomposed = "Cafe\u{301}: %@ — Caf\u{e9} (%d)"
        XCTAssertEqual(composed, decomposed)
        XCTAssertEqual(composed.utf16.count, decomposed.utf16.count)
        let recorder = LocalizedTextRecorder(value: "Zoë")
        for format in [composed, decomposed, composed] {
            let result = applyArguments(format, ["Zoë", 2], capture: recorder)
            let expected = format.replacingOccurrences(of: "%@", with: "Zoë").replacingOccurrences(of: "%d", with: "2")
            XCTAssertEqual(Array(result.utf8), Array(expected.utf8))
            XCTAssertEqual(recorder.range, (expected as NSString).range(of: "Zoë"))
        }
    }

    func testRecordedRangesDistinguishCanonicallyEquivalentOutputs() {
        let recorder = LocalizedTextRecorder(value: "Zoë")
        let formats = ["Caf\u{e9}: %@ — Cafe\u{301}", "Cafe\u{301}: %@ — Caf\u{e9}"]
        let texts = formats.map { format in
            let text = applyArguments(format, ["Zoë"], capture: recorder)
            recorder.remember(text)
            return text
        }
        XCTAssertEqual(texts[0], texts[1])
        XCTAssertEqual(texts[0].utf16.count, texts[1].utf16.count)
        for text in texts {
            XCTAssertEqual(recorder.range(in: text), (text as NSString).range(of: "Zoë"))
        }
    }

    func testLiteralAfterSubstitutionClearsTheRecordedRange() {
        let recorder = LocalizedTextRecorder(value: "Zoë")
        XCTAssertEqual(applyArguments("%@", ["Zoë"], capture: recorder), "Zoë")
        XCTAssertNotNil(recorder.range)
        XCTAssertEqual(applyArguments("Plain 👋", ["Zoë"], capture: recorder), "Plain 👋")
        XCTAssertNil(recorder.range)
    }

    func testPlainStringsDoNotAccumulateLayoutAllocations() {
        checkLayoutAllocations { index in
            let text = "An unformatted localized label number \(index)"
            return applyArguments(text, []) == text
        }
    }

    func testLargeFallbackLayoutsDoNotAccumulateWithOrdinaryLabels() {
        let recorder = LocalizedTextRecorder(value: "Zoë")
        let dense = String(repeating: "%@", count: 64)
        let arguments: [CVarArg] = Array(repeating: "A", count: 63) + ["Zoë"]
        func render(_ indices: Range<Int>, suffix: String, padding: String, expected: String) -> Int {
            var matches = 0
            for index in indices {
                autoreleasepool {
                    let prefix = "Label \(index) " + padding
                    let output = applyArguments(prefix + suffix, arguments, capture: recorder)
                    let location = prefix.utf16.count + expected.utf16.count - recorder.value.utf16.count
                    if output == prefix + expected && recorder.range == NSRange(location: location, length: 3) {
                        matches += 1
                    }
                }
            }
            return matches
        }
        func check(_ suffix: String, padding: String, expected: String, count: Int) {
            XCTAssertEqual(applyArguments("Welcome %64$@", arguments), "Welcome Zoë")
            XCTAssertEqual(render(0..<16, suffix: suffix, padding: padding, expected: expected), 16)
            let matches = withHeapGrowth(bytes: 128 * 1024) {
                render(16..<(16 + count), suffix: suffix, padding: padding, expected: expected)
            }
            XCTAssertEqual(matches, count)
            XCTAssertEqual(applyArguments("Welcome %64$@", arguments), "Welcome Zoë")
        }
        check("%64$@", padding: String(repeating: "É😀", count: 1100), expected: "Zoë", count: 96)
        check(dense, padding: "", expected: String(repeating: "A", count: 63) + "Zoë", count: 160)
        check("%64$@", padding: String(repeating: "É😀", count: 12000), expected: "Zoë", count: 8)
        check("%64$@", padding: String(repeating: "É😀", count: 24000), expected: "Zoë", count: 4)
    }

    func testDenseLayoutsBoundAllocationsBeforeTheAutoreleasePoolDrains() {
        let recorder = LocalizedTextRecorder(value: "Zoë")
        let arguments: [CVarArg] = Array(repeating: "A", count: 63) + [recorder.value]
        let tokens = String(repeating: "%@", count: arguments.count)
        let expected = String(repeating: "A", count: 63) + recorder.value
        func render(_ indices: Range<Int>) -> Int {
            var matches = 0
            for index in indices {
                let prefix = "📚 \(index) "
                let result = applyArguments(prefix + tokens, arguments, capture: recorder)
                if result == prefix + expected && recorder.range == NSRange(location: prefix.utf16.count + 63, length: 3) {
                    matches += 1
                }
            }
            return matches
        }
        XCTAssertEqual(autoreleasepool { render(0..<16) }, 16)
        autoreleasepool {
            XCTAssertEqual(withHeapGrowth(bytes: 1024 * 1024) { render(16..<80) }, 64)
        }
    }

    func testOrderedPlaceholdersDoNotRetainEachFormat() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires contiguous UTF-8 spans") }
        let cases = [
            ("%@", "Zoë"), ("%d", "Zoë"), ("%f", "Zoë"), ("%1$@", "Bob"), ("%2$d", "Ann"), ("%9$f", "Zoë"),
            ("%@ + %@", "Ann + Zoë"), ("%1$@ + %2$d", "Bob + Ann"), ("%@ + %@ + %@", "Bob + Ann + Zoë")
        ]
        checkLayoutAllocations(cases)
    }

    func testReorderedPlaceholdersDoNotRetainEachFormat() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires contiguous UTF-8 spans") }
        let cases = [
            ("%2$@ %1$@", "Ann Bob"),
            ("%3$@ %1$@ %1$@", "Zoë Bob Bob"),
            ("%9$d %@ %0$f", "Zoë Ann Bob"),
            ("%1$@ %0$@ %1$@", "Ann Bob Zoë"),
            ("100% of %@", "100% of Zoë"),
            ("%d%", "Zoë%"),
            ("%%@ %%", "%Zoë %%")
        ]
        checkLayoutAllocations(cases)
    }

    private func checkLayoutAllocations(_ cases: [(String, String)]) {
        checkLayoutAllocations { index in
            let prefix = "Label \(index) with values "
            let (format, expected) = cases[index % cases.count]
            return applyArguments(prefix + format + "!", ["Bob", "Ann", "Zoë"]) == prefix + expected + "!"
        }
    }

    private func checkLayoutAllocations(_ matches: (Int) -> Bool) {
        func render(_ indices: Range<Int>) -> Int {
            autoreleasepool { indices.count(where: matches) }
        }
        XCTAssertEqual(render(0..<32), 32)
        XCTAssertEqual(withHeapGrowth(blocks: 64) { render(32..<1056) }, 1024)
    }

    func testALongAnswerComesBackWholeWithItsRangeInUTF16() {
        let recorder = LocalizedTextRecorder(value: "Bob"), name = String(repeating: "Zoë👋", count: 20)
        let args: [CVarArg] = [name, "Bob", 7] + Array(repeating: "", count: 7) + ["last"]
        let text = applyArguments(NSString(string: "👋🏼 " + String(repeating: "%1$@", count: 8) + " %2$@, %3$d%, %11$@") as String, args, capture: recorder)
        XCTAssertEqual(text, "👋🏼 " + String(repeating: name, count: 8) + " Bob, 7%, last")
        XCTAssertEqual(recorder.range, NSRange(location: 806, length: 3))
        XCTAssertEqual(applyArguments("%@ and %d", [], capture: recorder), " and ")
        XCTAssertNil(recorder.range)
    }

    func testRecorderIsReleasedAfterNestedFormatting() {
        weak var released: LocalizedTextRecorder?
        autoreleasepool {
            let outer = LocalizedTextRecorder(value: "Zoë")
            LocalizedArguments.record(outer) {
                let inner = LocalizedTextRecorder(value: "Sam")
                released = inner
                LocalizedArguments.record(inner) {
                    XCTAssertEqual(applyArguments("%@ posted", ["Sam"], capture: LocalizedArguments.active), "Sam posted")
                    XCTAssertEqual(inner.range, NSRange(location: 0, length: 3))
                }
                XCTAssertTrue(LocalizedArguments.active === outer)
            }
        }
        XCTAssertNil(released)
        XCTAssertNil(LocalizedArguments.active)
    }

    func testEachThreadFormatsWithItsOwnRecorder() {
        let outer = LocalizedTextRecorder(value: "Zoë")
        LocalizedArguments.record(outer) {
            let entered = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                XCTAssertNil(LocalizedArguments.active)
                let own = LocalizedTextRecorder(value: "Sam")
                LocalizedArguments.record(own) {
                    entered.signal()
                    XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
                    XCTAssertTrue(LocalizedArguments.active === own)
                }
                entered.signal()
            }
            XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
            XCTAssertTrue(LocalizedArguments.active === outer)
            finished.signal()
            XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
            XCTAssertTrue(LocalizedArguments.active === outer)
        }
        XCTAssertNil(LocalizedArguments.active)
    }

    func testArgumentTextPreservesDynamicTypesAndExactSpelling() {
        var values: [CVarArg] = [
            "", "Cafe\u{301} 🛠️", "100% %@", Int.min, Int.max, Int32.min, UInt64.max,
            -0.0, 2.5, "Été" as NSString
        ]
        #if canImport(ObjectiveC)
        values += [NSNumber(value: 1.0), NSNumber(value: true)]
        #endif
        for value in values {
            for (format, expected) in [("%@", "\(value)"), ("%d members", "\(value) members"), ("%2$@ \u{301} %1$@", "\(value) \u{301} Alice"), ("%@ — %@", "Alice — \(value)")] {
                XCTAssertEqual(Array(applyArguments(format, ["Alice", value]).utf8), Array(expected.utf8))
            }
        }
    }

    func testRecorderFindsTheInsertedAuthorRatherThanTheFirstOccurrence() {
        let recorder = LocalizedTextRecorder(value: "Bob")
        let texts: [String] = LocalizedArguments.record(recorder) {
            let inner = applyArguments("%@ minutes", [5], capture: LocalizedArguments.active)
            LocalizedArguments.active?.remember(inner)
            let first = applyArguments("%2$@ was renamed by %1$@", ["Bob", "Bob’s room"], capture: LocalizedArguments.active)
            LocalizedArguments.active?.remember(first)
            let second = applyArguments("%@ set the timer to %@", ["Bob", inner], capture: LocalizedArguments.active)
            LocalizedArguments.active?.remember(second)
            return [inner, first, second]
        }
        XCTAssertNil(recorder.range(in: texts[0]))
        XCTAssertEqual(recorder.range(in: texts[1]), NSRange(location: ("Bob’s room was renamed by " as NSString).length, length: 3))
        XCTAssertEqual(recorder.range(in: texts[2]), NSRange(location: 0, length: 3))
        XCTAssertNil(recorder.range(in: "unrelated"))
        XCTAssertNil(LocalizedArguments.active)
    }
}
