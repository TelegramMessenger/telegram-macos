@testable import ClientApp
import LoomCore
import XCTest

final class ClientSearchTests: XCTestCase {
    private func search(_ text: String) throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.tap("settings-close")
        try sample.tap("search")
        try sample.settle("search") { sample.shows("filter.chat") }
        sample.type(text)
        return sample
    }

    private func typed(_ sample: SampleApp) -> String? { sample.app.window?.value("search").asString }

    private func picking(_ sample: SampleApp) -> String? { sample.app.screens["search"]?.value("picking").asString }

    private func chips(_ sample: SampleApp) -> [String] { (sample.app.screens["search"]?.value("filters").asList ?? []).compactMap { $0.fields?["title"]?.asString } }

    private func found(_ sample: SampleApp) -> [String] {
        var texts: [String] = []
        sample.app.screens["search"]?.embedded?("screen:results")?.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        return texts
    }

    func testTheCalendarStaysOpenWhenTheFieldGetsItsFocusBack() throws {
        let sample = try search("the")
        for edge in ["From", "To"] {
            try sample.tap("filter.dates")
            try sample.pick(edge)
            try sample.pick("Choose Date…")
            try sample.settle("calendar") { picking(sample) == edge }
            sample.draw(10)
            XCTAssertEqual(picking(sample), edge)
            XCTAssertEqual(sample.app.window?.editing, true)
            sample.app.window?.emitted?("search", ["the "])
            XCTAssertEqual(picking(sample), edge)
            try sample.tap("calendar-close")
            XCTAssertEqual(picking(sample), "")
        }
        try sample.tap("filter.dates")
        try sample.pick("From")
        try sample.pick("Choose Date…")
        try sample.settle("calendar") { picking(sample) == "From" }
        sample.type("m")
        try sample.settle("results") { picking(sample) == "" }
        XCTAssertEqual(typed(sample), "them")
    }

    func testAChatFromTheMenuKeepsTheTextAndBothSides() throws {
        let sample = try search("the")
        try sample.tap("filter.chat")
        try sample.pick("Mira Lindqvist")
        try sample.settle("chat") { chips(sample) == ["From Mira Lindqvist", "Date"] }
        XCTAssertEqual(typed(sample), "the")
        try sample.settle("messages") { found(sample).contains { $0.hasPrefix("Yes. This list") } && found(sample).contains { $0.hasPrefix("Morning!") } }
        XCTAssertFalse(found(sample).contains("Looks right to me"))
    }

    func testOnlyTheSenderListCallsTheAccountYou() throws {
        let sample = try search("the")
        try sample.tap("filter.chat")
        try sample.pick("Design Review")
        try sample.settle("group") { chips(sample) == ["From Design Review", "Sender", "Date"] }
        try sample.tap("filter.sender")
        try sample.pick("You")
        try sample.settle("sender") { chips(sample) == ["From Design Review", "You", "Date"] }
        XCTAssertEqual(typed(sample), "the")
        try sample.tap("filter.chat")
        try sample.settle("chats") { sample.shows("Mira Lindqvist") }
        XCTAssertFalse(sample.texts("menu").contains("You"))
    }
}
