import DocumentRecords
import XCTest

final class DocumentTextSpanTests: XCTestCase {
    func testSpansCoverStyledAndPlainText() throws {
        let value = DocumentAttributedText(text: "a👍🏽bold мир", runs: [
            DocumentTextRun(location: 1, length: 4),
            DocumentTextRun(location: 5, length: 4, bold: true),
        ])
        let spans = try XCTUnwrap(value.spans)
        XCTAssertEqual(spans.map(\.text), ["a", "👍🏽", "bold", " мир"])
        XCTAssertEqual(spans.map { $0.run?.bold }, [nil, false, true, nil])
    }

    func testTextWithoutRunsIsOneSpanAndEmptyTextHasNone() throws {
        XCTAssertEqual(try XCTUnwrap(DocumentAttributedText(text: "plain", runs: []).spans).map(\.text), ["plain"])
        XCTAssertEqual(try XCTUnwrap(DocumentAttributedText(text: "", runs: []).spans).count, 0)
    }

    func testInvalidRunsHaveNoSpans() {
        XCTAssertNil(DocumentAttributedText(text: "ab", runs: [DocumentTextRun(location: 1, length: 5)]).spans)
    }
}
