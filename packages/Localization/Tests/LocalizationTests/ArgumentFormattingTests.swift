import XCTest
import Foundation
@testable import Localization

final class ArgumentFormattingTests: XCTestCase {
    private func reference(_ format: String, _ args: [CVarArg]) -> String {
        var args = args
        let ranges = scanArgumentRanges(format)
        var formatted = format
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
            if !argValues.isEmpty {
                let value = argValues.removeLast()
                formatted = (formatted as NSString).replacingCharacters(in: range.1, with: value)
            } else {
                formatted = (formatted as NSString).replacingCharacters(in: range.1, with: "")
            }
        }
        return formatted
    }

    private func englishCatalog() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardizedFileURL
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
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
