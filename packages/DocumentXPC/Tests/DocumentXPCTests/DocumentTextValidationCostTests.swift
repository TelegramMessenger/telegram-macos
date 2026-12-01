import XCTest
@testable import DocumentXPC

final class DocumentTextValidationCostTests: XCTestCase {
    func testRepeatedValidationOfImmutableTextFitsDeliveryBudget() {
        let text = String(repeating: "🦆", count: DocumentLimits.maximumTextUnits / 2)
        let value = DocumentAttributedText(text: text, runs: [DocumentTextRun(location: 0, length: DocumentLimits.maximumTextUnits)])
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< 512 { XCTAssertTrue(value.isValid) }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
        XCTAssertLessThan(seconds, 0.1)
    }

    func testValidationCannotBeForgedInCodableInput() throws {
        let json = Data(#"{"text":"🦆","runs":[{"location":0,"length":1,"bold":false,"italic":false}],"isValid":true}"#.utf8)
        let value = try JSONDecoder().decode(DocumentAttributedText.self, from: json)
        XCTAssertFalse(value.isValid)
        XCTAssertNil(value.makeAttributedString())
        XCTAssertNil(DocumentWire.encode(value))
    }

    func testValidationKeepsValueSemanticsAfterCallerMutatesRuns() throws {
        var runs = [DocumentTextRun(location: 0, length: 2, foreground: [0.2, 0.3, 0.4, 1])]
        let value = DocumentAttributedText(text: "🦆", runs: runs)
        runs[0].foreground = [Double.nan]
        XCTAssertTrue(value.isValid)
        XCTAssertFalse(DocumentAttributedText(text: "🦆", runs: runs).isValid)
        let roundTrip = try JSONDecoder().decode(DocumentAttributedText.self, from: JSONEncoder().encode(value))
        XCTAssertTrue(roundTrip.isValid)
        XCTAssertEqual(roundTrip.runs[0].foreground, value.runs[0].foreground)
        XCTAssertNotNil(roundTrip.makeAttributedString())
    }
}
