import XCTest
@testable import AIAssistantUI

final class AIAssistantLiveWidgetTests: XCTestCase {
    private func object(_ data: String) -> [String: Any] {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] ?? [:]
    }

    func testAnEndedCardStaysEndedWhenLateTranscriptionArrives() {
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        var card = AIAssistantLiveWidget.Card(key: "call", title: "Call", started: started)
        card.ended = started.addingTimeInterval(60)
        card.lines = 1
        card.speakers = 1
        card.speaking = "Anna"
        card.error = "Failed"
        let data = object(card.data)
        XCTAssertEqual(data["state"] as? String, "ended")
        XCTAssertEqual(data["ended"] as? Int, 1_800_000_060)
        XCTAssertEqual(data["lines"] as? Int, 1)
        XCTAssertNil(data["speaking"])
        XCTAssertNil(data["error"])
    }
}
