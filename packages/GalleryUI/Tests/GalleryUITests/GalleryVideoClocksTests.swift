import AppKit
import CoreText
import LoomCore
import XCTest
@testable import GalleryUI

final class GalleryVideoClocksTests: XCTestCase {
    func testSelectableFontSuppliesBothTheClockWidthAndTheRenderedLine() throws {
        let clocks = GalleryVideoClocks()
        let system = clocks.update(timestamp: 62, duration: 7265, font: .systemFont(ofSize: 11, weight: .medium))
        let selectable = try XCTUnwrap(NSFont(name: "HelveticaNeue-Medium", size: 11))
        let custom = clocks.update(timestamp: 62, duration: 7265, font: selectable)

        func placedWidth(_ value: Value) throws -> Int? {
            guard case let .record(data) = value else { return nil }
            let spanValue = try XCTUnwrap(data["spans"]?.asList?.first)
            guard case let .record(span) = spanValue else { return nil }
            let id = try XCTUnwrap(span["host"]?.asString)
            let entry = try XCTUnwrap(clocks.registry.entry(id))
            XCTAssertEqual(span["gen"]?.asDouble, Double(entry.generation))
            XCTAssertEqual(data["width"]?.asDouble, Double(entry.layout.size.width))
            let line = try XCTUnwrap(entry.layout.lines.first)
            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            let run = try XCTUnwrap(runs.first)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            XCTAssertEqual((attributes[NSAttributedString.Key.font] as? NSFont)?.fontName, selectable.fontName)
            return data["width"]?.asDouble.map { Int($0) }
        }

        XCTAssertNotEqual(system.elapsed, custom.elapsed)
        XCTAssertEqual(try placedWidth(custom.elapsed), 28)
        XCTAssertNotNil(try placedWidth(custom.duration))
    }

    func testClockKeepsTheHourPrefixBeyondTheDurationFormatterRange() {
        let seconds = 2_160_000_062.0
        let labels = GalleryVideoClocks().update(timestamp: seconds, duration: seconds, font: .systemFont(ofSize: 11, weight: .medium))
        guard case let .record(label) = labels.elapsed,
              case let .record(span)? = label["spans"]?.asList?.first else {
            return XCTFail("Missing clock label")
        }
        XCTAssertEqual(span["text"]?.asString, "600000:01:02")
    }
}
