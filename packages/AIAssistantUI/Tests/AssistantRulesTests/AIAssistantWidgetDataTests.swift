import XCTest
@testable import AssistantRules

final class AIAssistantWidgetDataTests: XCTestCase {
    private func fit(_ text: String, title: String = "Send?") -> String {
        AIAssistantWidgetData.fit(trimming: text) { ["title": title, "text": $0] }
    }

    private func text(_ data: String) -> String? {
        ((try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any])?["text"] as? String
    }

    private func size(_ text: String) throws -> Int {
        try JSONSerialization.data(withJSONObject: ["title": "Send?", "text": text]).count
    }

    func testATextThatFitsIsKeptWhole() throws {
        let room = try 1000 - size("")
        for text in ["", "Hi", String(repeating: "a", count: room)] { XCTAssertEqual(self.text(fit(text)), text) }
        XCTAssertEqual(text(fit(String(repeating: "a", count: room + 1))), String(repeating: "a", count: room - 3) + "…")
    }

    func testALongTextKeepsAsMuchAsFitsInEveryScript() throws {
        for letter in ["a", "й", "日", "ก", "नि", "😀", "👨‍👩‍👧‍👦", "\"", "\n"] {
            for count in [600, 1000, 4096] {
                let whole = String(repeating: letter, count: count)
                guard try size(whole) > AIAssistantWidgetData.maxBytes else { continue }
                let data = fit(whole)
                let shown = try XCTUnwrap(text(data))
                XCTAssertLessThanOrEqual(data.utf8.count, AIAssistantWidgetData.maxBytes)
                XCTAssertTrue(shown.hasSuffix("…"), letter)
                XCTAssertTrue(whole.hasPrefix(shown.dropLast()), letter)
                XCTAssertGreaterThan(try size(whole.prefix(shown.count) + "…"), AIAssistantWidgetData.maxBytes, "\(letter) \(count)")
            }
        }
    }

    func testOnlyTheTextGivesWay() {
        let title = String(repeating: "t", count: 1200)
        for text in ["", "a", String(repeating: "a", count: 500)] {
            let data = fit(text, title: title)
            XCTAssertEqual(self.text(data), "")
            XCTAssertTrue(data.contains(title))
        }
    }

    func testACutTextLeavesAtLeastItsMark() throws {
        let room = try 1000 - JSONSerialization.data(withJSONObject: ["title": "", "text": ""]).count
        for (free, shown) in [(2, ""), (3, "…"), (5, "…"), (6, "日…")] {
            XCTAssertEqual(text(fit("日日日", title: String(repeating: "t", count: room - free))), shown, "\(free)")
        }
        XCTAssertEqual(text(fit("😀", title: String(repeating: "t", count: room - 3))), "…")
    }

    func testTheFieldsOfACardAreSorted() {
        XCTAssertEqual(AIAssistantWidgetData.sortedJSON(["b": 1, "c": "x", "a": true]), "{\"a\":true,\"b\":1,\"c\":\"x\"}")
    }
}
