@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientChatSearchTests: XCTestCase {
    override func tearDown() { Desktop.screen = nil }

    private func chat() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { sample.app.screens["chats"]?.send("open", [.string("chat-\(PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7)).toInt64())")]) == true && sample.shows("history") }
        try sample.settle("messages") { sample.texts().contains("New layouts are out for every size") }
        Desktop.screen = sample.app.window
        return sample
    }

    private func press(_ name: String, _ sample: SampleApp, _ modifiers: UInt32 = 0) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name))), modifiers)
        sample.draw(2)
    }

    private func status(_ sample: SampleApp) -> String {
        let shown = sample.app.screens["seek"]?.value("seek").fields
        guard let current = shown?["current"]?.asInt, let total = shown?["total"]?.asInt, total > 0 else { return "" }
        return "\(current) of \(total)"
    }

    private func enabled(_ button: String, _ sample: SampleApp) -> Bool { sample.app.screens["seek"]?.value("seek").fields?[button]?.isTruthy == true }

    func testTheShortcutOpensTheRowAndEscapeClosesIt() throws {
        let sample = try chat()
        sample.type("draft")
        try press("f", sample, 18)
        try sample.settle("row") { sample.shows("cancel") }
        sample.draw(3)
        XCTAssertTrue(sample.shows("header"))
        sample.type("badge")
        try sample.settle("first result") { status(sample) == "1 of 25" }
        try sample.settle("jump") { sample.texts().contains { $0.contains("faq#146") } }
        XCTAssertFalse(enabled("newer", sample))
        try press("enter", sample)
        XCTAssertEqual(status(sample), "2 of 25")
        try press("enter", sample)
        XCTAssertEqual(status(sample), "3 of 25")
        try press("enter", sample, 1)
        XCTAssertEqual(status(sample), "2 of 25")
        try sample.tap("prev")
        XCTAssertEqual(status(sample), "3 of 25")
        try sample.tap("next")
        XCTAssertEqual(status(sample), "2 of 25")
        try press("escape", sample)
        XCTAssertFalse(sample.shows("seek"))
        sample.draw(3)
        sample.type(" goes on")
        XCTAssertEqual(sample.app.window?.value("draft").asString, "draft goes on")
    }

    func testTheHeaderButtonOpensTheRowAndTheCrossClosesIt() throws {
        let sample = try chat()
        try sample.tap("cluster|search")
        try sample.settle("row") { sample.shows("cancel") }
        sample.draw(3)
        XCTAssertEqual(status(sample), "")
        sample.type("zebra")
        try sample.settle("search") { sample.app.screens["seek-field"]?.value("loading").isTruthy == true }
        try sample.settle("nothing") { sample.app.screens["seek-field"]?.value("loading").isTruthy == false }
        XCTAssertEqual(status(sample), "")
        XCTAssertFalse(enabled("older", sample) || enabled("newer", sample))
        try sample.tap("cancel")
        XCTAssertFalse(sample.shows("seek"))
    }

    func testTheCalendarGoesToADay() throws {
        let sample = try chat()
        try sample.tap("cluster|search")
        try sample.tap("calendar")
        try sample.settle("calendar") { sample.shows("modal-page") }
        _ = sample.app.screens["modal"]?.send("pickDay", [.int(Int(Date().timeIntervalSince1970) - 86400 * 40), .bool(false)])
        try sample.settle("closed calendar") { !sample.shows("modal-page") }
        try sample.settle("older messages") { !sample.texts().contains("New layouts are out for every size") }
        XCTAssertTrue(sample.shows("seek"))
    }

    func testOlderResultsLoadBeforeTheLastOneIsReached() throws {
        let sample = try chat()
        try press("f", sample, 18)
        try sample.settle("row") { sample.shows("cancel") }
        sample.draw(3)
        sample.type("note")
        try sample.settle("results") { status(sample).hasPrefix("1 of ") }
        let total = Int(status(sample).dropFirst(5)) ?? 0
        XCTAssertGreaterThan(total, 45)
        for index in 2 ... 45 {
            try sample.settle("result \(index)") { enabled("older", sample) }
            try press("enter", sample)
            XCTAssertEqual(status(sample), "\(index) of \(total)")
        }
    }
}
