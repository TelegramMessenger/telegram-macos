import AppKit
import XCTest
import CallVideoLayer
import LoomCore
import LoomUI

final class PeerCallCaptionPresentationTests: XCTestCase {
    func testUsesLegacySubtitlesPaddingAndVisibleLines() throws {
        let presentation = CallCaptionPresentation()
        let text = "You: hello\nDora: good morning\nThird line"
        let twoLines = try checkedValue(presentation.value(text, width: 560, height: 72))
        XCTAssertEqual(twoLines["height"], .double(54))
        XCTAssertEqual(twoLines["text"], .string("You: hello Dora: good morning"))
        let oneLine = try checkedValue(presentation.value(text, width: 560, height: 42))
        XCTAssertEqual(oneLine["height"], .double(34))
        XCTAssertEqual(oneLine["text"], .string("You: hello"))
        XCTAssertEqual(presentation.value(text, width: 560, height: 33), .null)
        XCTAssertEqual(presentation.value(text, width: 28, height: 72), .null)
    }

    func testKeepsLatestWrappedLineAndReleasesHostedLayoutWhenCleared() throws {
        let presentation = CallCaptionPresentation()
        let value = presentation.value("You: one two three four five six seven", width: 80, height: 36)
        let oneLine = try checkedValue(value)
        XCTAssertEqual(oneLine["text"], .string("seven"))
        XCTAssertEqual(presentation.value("You: one two three four five six seven", width: 80, height: 36), value)

        let span = try checkedValue(XCTUnwrap(oneLine["spans"]?.asList?.first))
        let registration = try XCTUnwrap(span["host"]?.asString)
        XCTAssertNotNil(LoomHostText.shared.layout(registration))
        presentation.clear()
        XCTAssertNil(LoomHostText.shared.layout(registration))
    }

    private func checkedValue(_ value: Value) throws -> LoomRecord {
        guard case let .record(record) = value else {
            return try XCTUnwrap(Optional<LoomRecord>.none, "Expected a caption layout, got \(value)")
        }
        return record
    }
}
