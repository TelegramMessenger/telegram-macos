import XCTest
@testable import AssistantRules

final class AIAssistantLiveWidgetTests: XCTestCase {
    private let started = Date(timeIntervalSince1970: 1_800_000_000)

    private func object(_ data: String) -> [String: Any] {
        return (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] ?? [:]
    }

    func testAnEndedCardStaysEndedWhenLateTranscriptionArrives() {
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

    func testALiveCardTellsWhoSpeaksAndWhatFailed() {
        var card = AIAssistantLiveWidget.Card(key: "call", title: "Call", started: started)
        XCTAssertNil(object(card.data)["speaking"])
        XCTAssertNil(object(card.data)["error"])
        card.speakers = 2
        card.speaking = "Anna"
        card.error = "Failed"
        let data = object(card.data)
        XCTAssertEqual(data["state"] as? String, "live")
        XCTAssertEqual(data["title"] as? String, "Call")
        XCTAssertEqual(data["started"] as? Int, 1_800_000_000)
        XCTAssertEqual(data["speakers"] as? Int, 2)
        XCTAssertEqual(data["lines"] as? Int, 0)
        XCTAssertEqual(data["speaking"] as? String, "Anna")
        XCTAssertEqual(data["error"] as? String, "Failed")
        XCTAssertNil(data["ended"])
    }

    func testACardWithoutAChangeHasTheSameText() {
        var card = AIAssistantLiveWidget.Card(key: "call", title: "Call", started: started)
        card.speaking = "Anna"
        XCTAssertEqual(card.data, "{\"key\":\"call\",\"lines\":0,\"speakers\":0,\"speaking\":\"Anna\",\"started\":1800000000,\"state\":\"live\",\"title\":\"Call\"}")
        card.ended = started.addingTimeInterval(60)
        XCTAssertEqual(card.data, "{\"ended\":1800000060,\"key\":\"call\",\"lines\":0,\"speakers\":0,\"started\":1800000000,\"state\":\"ended\",\"title\":\"Call\"}")
    }

    func testTheKeyIsReadBackFromTheCard() {
        XCTAssertEqual(AIAssistantLiveWidget.key(AIAssistantLiveWidget.Card(key: "a \"b\"", title: "", started: started).data), "a \"b\"")
        for data in ["", "{", "[]", "{}", "{\"key\":7}"] { XCTAssertNil(AIAssistantLiveWidget.key(data), data) }
    }

    func testOnlyThePageOfALiveTranscriptIsLive() {
        XCTAssertTrue(AIAssistantLiveWidget.isLive("<body><div id=\"live\" class=\"live\"></div></body>"))
        XCTAssertFalse(AIAssistantLiveWidget.isLive("<div id=\"live\"></div>"))
        XCTAssertFalse(AIAssistantLiveWidget.isLive("<div id=\"live\" class=\"ended\"></div>"))
        XCTAssertFalse(AIAssistantLiveWidget.isLive(""))
        XCTAssertEqual(AIAssistantLiveWidget.stopRequest, "live:stop")
    }
}
