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
        func render(_ indices: Range<Int>) -> Int {
            autoreleasepool {
                var matches = 0
                for index in indices {
                    let text = "An unformatted localized label number \(index)"
                    if applyArguments(text, []) == text {
                        matches += 1
                    }
                }
                return matches
            }
        }
        XCTAssertEqual(render(0..<32), 32)
        XCTAssertEqual(withHeapGrowth(blocks: 64) { render(32..<1056) }, 1024)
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
            XCTAssertEqual(applyArguments("Welcome %10$@", arguments), "Welcome Zoë")
            XCTAssertEqual(render(0..<16, suffix: suffix, padding: padding, expected: expected), 16)
            let matches = withHeapGrowth(bytes: 128 * 1024) {
                render(16..<(16 + count), suffix: suffix, padding: padding, expected: expected)
            }
            XCTAssertEqual(matches, count)
            XCTAssertEqual(applyArguments("Welcome %10$@", arguments), "Welcome Zoë")
        }
        check("%10$@", padding: String(repeating: "É😀", count: 1100), expected: "Zoë", count: 96)
        check(dense, padding: "", expected: String(repeating: "A", count: 63) + "Zoë", count: 160)
        check("%10$@", padding: String(repeating: "É😀", count: 12000), expected: "Zoë", count: 8)
        check("%10$@", padding: String(repeating: "É😀", count: 24000), expected: "Zoë", count: 4)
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

    func testCachedPositionsMatchRegexForNumberedAndCompoundFormats() {
        let formats = [
            "%10$d %% %01$@ %10$f", "%000000001$@ %0$d %100$@", "🪄 %10$@\u{301} %%@ %",
            "%10$@ %3$0%2$d", "%10$@ %1%d", "%10$@ %٣$@", "%10$@ %1$%2$d", "%10$@ %💡 %@",
            "%123456789012345678901234567890$@ %10$@ %1$f", "%10$@ %2$@ %3", "%10$@ %2$"
        ]
        let args: [CVarArg] = ["A", "👋", "Zoë"]
        for format in formats {
            let expected = reference(format, args)
            for source in [format, NSString(string: format) as String] {
                let recorder = LocalizedTextRecorder(value: "Zoë")
                let result = applyArguments(source, args, capture: recorder)
                XCTAssertEqual(Array(result.utf8), Array(expected.utf8), format)
                let range = (expected as NSString).range(of: "Zoë", options: .literal)
                XCTAssertEqual(recorder.range, range.location == NSNotFound ? nil : range, format)
            }
        }
    }

    func testOrderedPlaceholdersDoNotRetainEachFormat() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires contiguous UTF-8 spans") }
        let cases = [
            ("%@", "Zoë"), ("%d", "Zoë"), ("%f", "Zoë"), ("%1$@", "Zoë"), ("%2$d", "Zoë"), ("%9$f", "Zoë"),
            ("%@ + %@", "Ann + Zoë"), ("%1$@ + %2$d", "Ann + Zoë"), ("%@ + %@ + %@", "Bob + Ann + Zoë")
        ]
        checkLayoutAllocations(cases)
    }

    func testReorderedPlaceholdersDoNotRetainEachFormat() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Requires contiguous UTF-8 spans") }
        let cases = [
            ("%2$@ %1$@", "Zoë Ann"),
            ("%3$@ %1$@ %1$@", "Zoë Bob Ann"),
            ("%9$d %@ %0$f", "Zoë Ann Bob"),
            ("%1$@ %0$@ %1$@", "Ann Bob Zoë"),
            ("100% of %@", "100% of Zoë"),
            ("%d%", "Zoë%"),
            ("%%@ %%", "%Zoë %%")
        ]
        checkLayoutAllocations(cases)
    }

    private func checkLayoutAllocations(_ cases: [(String, String)]) {
        func render(_ indices: Range<Int>) -> Int {
            autoreleasepool {
                var matches = 0
                for index in indices {
                    let prefix = "Label \(index) with values "
                    let (format, expected) = cases[index % cases.count]
                    if applyArguments(prefix + format + "!", ["Bob", "Ann", "Zoë"]) == prefix + expected + "!" {
                        matches += 1
                    }
                }
                return matches
            }
        }
        XCTAssertEqual(render(0..<32), 32)
        XCTAssertEqual(withHeapGrowth(blocks: 64) { render(32..<1056) }, 1024)
    }

    func testReorderedArgumentsKeepStableTiesAndCaptureTheFirstInsertedMatch() {
        let formats = [
            "%3$@ %1$@ %2$@", "%2$@ %1$@ %1$@", "%9$d %@ %0$f", "%3$@ %@ %2$@ %@",
            "%@% %Z %2$@ %1$@%", "%%@ %%2$d%", "%0%2$@ %3$@", "%2$%1$@%d", "%٢$@%@",
            "%4$2%1$@ %2$d", "%1$@ %100$@ %f", "35% done", "100% 中文", "📬 100%",
            "%8$@%7$@%6$@%5$@%4$@%3$@%2$@%1$@", "%2$@ %1$@ %@ %@ %@ %@ %@ %@ %@"
        ]
        for format in formats {
            for count in 0...10 {
                let args = (0..<count).map { $0.isMultiple(of: 3) ? "Zoë" : "👋\($0)" }
                let expected = reference(format, args)
                let recorder = LocalizedTextRecorder(value: "Zoë")
                let result = applyArguments(format, args, capture: recorder)
                XCTAssertEqual(Array(result.utf8), Array(expected.utf8), format)
                let range = (expected as NSString).range(of: "Zoë")
                XCTAssertEqual(recorder.range, range.location == NSNotFound ? nil : range, format)
            }
        }
    }

    func testOrderedAndFallbackFormatsPreserveBytesAndCapturedRanges() {
        let cases = [
            "%1$@%", "%0$@", "%02$d", "%4$f", "%%@", "%1$@%d", "%2$@\u{301}", "100% of %@", "%@ %%",
            "%1$0%2$d", "👋🏼 %d", "%@", "%0%d", "%d%", "%3$@ %@", "%@\u{301}%@", "%1$@ %1$@", "%2$@ %1$@",
            String(repeating: "%@", count: 8), String(repeating: "%@", count: 9)
        ]
        for format in cases {
            for args: [CVarArg] in [[], ["Zoë"], ["A", "Zoë"], Array(repeating: "👋", count: 8) + ["Zoë"]] {
                let expected = reference(format, args)
                let recorder = LocalizedTextRecorder(value: "Zoë")
                let text = applyArguments(format, args, capture: recorder)
                XCTAssertEqual(Array(text.utf8), Array(expected.utf8), format)
                let range = (expected as NSString).range(of: "Zoë", options: .literal)
                XCTAssertEqual(recorder.range, range.location == NSNotFound ? nil : range, format)
            }
        }
    }

    func testARepeatedPlaceholderUsesTheSameArgument() throws {
        let recorder = LocalizedTextRecorder(value: "Zoë")
        let cases = [
            ("%1$@ joined. %1$@ created %2$@.", "Zoë joined. Zoë created Team."),
            ("%2$@: %1$@, %1$@", "Team: Zoë, Zoë"),
            ("%1$@ %1$@ %10$@", "Zoë Zoë Team"),
            (String(repeating: "%1$@", count: 8) + "%2$@", String(repeating: "Zoë", count: 8) + "Team")
        ]
        for (format, expected) in cases {
            XCTAssertEqual(applyArguments(format, ["Zoë", "Team"], capture: recorder), expected)
            XCTAssertEqual(recorder.range, (expected as NSString).range(of: "Zoë"))
        }
        XCTAssertEqual(applyArguments("%1$@ %1$@ %2$@", ["Zoë"]), "  ")
        XCTAssertEqual(applyArguments("%1$@ %1$@", ["Bob", "Zoë"]), "Bob Zoë")
        XCTAssertEqual(applyArguments("%1$@ %1$@ %1$@", ["Bob", "Zoë"]), "Zoë Zoë Zoë")

        let catalog = try englishCatalog()
        for key in ["UserTag.Info.AdminTagDesc", "UserTag.Info.OwnerTagDesc"] {
            let text = applyArguments(try XCTUnwrap(catalog[key]), ["Zoë", "Team"])
            XCTAssertEqual(text.components(separatedBy: "Zoë").count, 3, key)
            XCTAssertEqual(text.components(separatedBy: "Team").count, 2, key)
        }
        XCTAssertTrue(applyArguments(try XCTUnwrap(catalog["TranslateModal.StyleByAuthor"]), ["zoe"]).contains("[@zoe](https://t.me/zoe)"))
        XCTAssertTrue(applyArguments(try XCTUnwrap(catalog["AiStylePreview.AddByAuthor"]), ["@zoe"]).contains("[@zoe](@zoe)"))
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

    private func reference(_ format: String, _ args: [CVarArg]) -> String {
        var args = args
        let ranges = scanArgumentRanges(format)
        let positions = ranges.map { $0.2 }, distinct = Set(positions).sorted()
        if args.count < positions.count, args.count >= distinct.count {
            args = positions.sorted().map { position in args[args.count - distinct.filter { $0 >= position }.count] }
        }
        var formatted = Array(format.utf16)
        while ranges.count != args.count, !args.isEmpty {
            args.removeFirst()
        }
        let argIndexes = ranges.sorted(by: { lhs, rhs -> Bool in
            return lhs.2 < rhs.2
        })
        var argValues: [String] = args.map { "\($0)" }
        for index in argIndexes.map({ $0.0 }) {
            if !args.isEmpty {
                argValues[index] = "\(args.removeFirst())"
            }
        }
        for range in ranges.reversed() {
            let value = argValues.popLast() ?? ""
            formatted.replaceSubrange(range.1.location..<NSMaxRange(range.1), with: value.utf16)
        }
        return String(decoding: formatted, as: UTF16.self)
    }

    private func englishCatalog() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardizedFileURL
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }

    func testReplacementAtScalarBoundariesPreservesBytesAndCapturedOffsets() {
        let cases = [
            "%@\u{301} after", "👨🏾‍💻 %@\u{fe0f}", "\u{600}%@!", "🇨🇦\r\n%2$@\u{301} %1$@\u{301}",
            "Café %@\u{200D}🛠️ %@", "A\u{301}%@%@\u{301}", "👋 %2$@ %1$@ 👋", "%@\u{0} %@"
        ]
        for format in cases {
            let names = format.utf8.filter { $0 == UInt8(ascii: "%") }.count == 1 ? ["Zoë"] : ["Zoë", "👨🏽‍🎤"]
            let expected = reference(format, names)
            let recorder = LocalizedTextRecorder(value: "Zoë")
            let result = applyArguments(format, names, capture: recorder)
            XCTAssertEqual(Array(result.utf8), Array(expected.utf8))
            XCTAssertEqual(recorder.range, (expected as NSString).range(of: "Zoë", options: .literal))
        }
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
            for format in ["%@", "%d members", "%2$@ \u{301} %1$@", "%@ — %@"] {
                let args: [CVarArg] = ["Alice", value]
                XCTAssertEqual(Array(applyArguments(format, args).utf8), Array(reference(format, args).utf8))
            }
        }
    }

    func testArgumentsMatchTheReferenceImplementation() throws {
        var formats = [
            "", "plain", "%@", "%d", "%f", "%@ %@", "%1$@ %2$@", "%2$@ %1$@", "%2$@ and %1$@ and %3$@",
            "%1$@ %1$@", "%@ then %1$@", "%1$@ %@ %@", "%%", "100%% of %@", "%3$@%1$@%2$@", "👩🏽‍💻 %@ café %2$@ مرحبا %1$@",
            "%1$d%2$@", "%d%%", "%10$@ %2$@", "%@%@%@%@"
        ]
        formats += try englishCatalog().values.filter { $0.contains("%") }.sorted()
        let argumentSets: [[CVarArg]] = [
            [], ["A"], ["A", "B"], ["A", "B", "C"], ["A", "B", "C", "D"], [1], [1, "B"], ["👩🏽‍💻", "café", "مرحبا"], [3.5, 7]
        ]
        var checked = 0
        for format in formats {
            for args in argumentSets {
                XCTAssertEqual(applyArguments(format, args), reference(format, args), "\(format) \(args)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1000)
    }

    func testRecordedRangePointsAtTheInsertedValue() throws {
        var formats = ["%@ created the group «%@»", "%2$@ joined %1$@", "%1$@ and %1$@", "%@ took a screenshot", "no arguments", "%d of %@"]
        formats += try englishCatalog().values.filter { $0.contains("%") }.sorted()
        let argumentSets: [[CVarArg]] = [["Alice"], ["Alice", "Alice’s party"], ["Bob", "Carol", "Dave"], [3, "👩🏽‍💻 café"], []]
        var checked = 0
        var found = 0
        for format in formats {
            for args in argumentSets {
                let value = args.compactMap { $0 as? String }.first ?? "Alice"
                let recorder = LocalizedTextRecorder(value: value)
                let string = LocalizedArguments.record(recorder) {
                    applyArguments(format, args, capture: LocalizedArguments.active)
                }
                XCTAssertEqual(string, reference(format, args))
                if let range = recorder.range {
                    XCTAssertEqual((string as NSString).substring(with: range), value, format)
                    found += 1
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertGreaterThan(found, 500)
        XCTAssertNil(LocalizedArguments.active)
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
