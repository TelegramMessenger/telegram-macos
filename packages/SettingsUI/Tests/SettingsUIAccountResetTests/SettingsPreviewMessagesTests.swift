import InputDataUI
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import SettingsUI

final class SettingsPreviewMessagesTests: XCTestCase {
    private func facts(_ message: Message) -> [String] {
        let quoted = message.attributes.compactMap { $0 as? ReplyMessageAttribute }.first.flatMap { message.associatedMessages[$0.messageId] }
        return ["\(message.stableId)", "\(message.id.peerId.toInt64())", "\(message.id.id)", "\(message.author?.id.toInt64() ?? 0)", "\(message.timestamp)", message.text,
                message.flags.contains(.Incoming) ? "in" : "out", quoted.map { "\($0.stableId) \($0.id.id) \($0.text)" } ?? ""]
    }

    func testTheSampleChatKeepsEveryFieldOfTheFormerBuilder() {
        let sample: Value = ["authors": ["Ava", "Sam"], "messages": [
            ["author": 0, "text": "one", "time": 65880],
            ["author": 1, "text": "two", "time": 66000, "incoming": true, "replyTo": 0],
            ["author": 0, "text": "three", "time": 66120],
        ]]
        XCTAssertEqual(settingsPreviewMessages(sample).map(facts), [
            ["0", "1", "1", "1", "65880", "one", "out", ""],
            ["1", "1", "0", "2", "66000", "two", "in", "0 1 one"],
            ["2", "1", "1", "1", "66120", "three", "out", ""],
        ])
    }

    func testTheThemeEditorQuotesAMessageItDoesNotShow() {
        let sample: Value = ["authors": ["Ava", "Sam"], "messages": [
            ["author": 1, "text": "first", "time": 66000, "incoming": true, "replyTo": 2],
            ["author": 0, "text": "second", "time": 66120],
            ["author": 0, "text": "zero", "time": 66120, "hidden": true],
        ]]
        XCTAssertEqual(settingsPreviewMessages(sample).map(facts), [
            ["0", "1", "0", "2", "66000", "first", "in", "2 1 zero"],
            ["1", "1", "1", "1", "66120", "second", "out", ""],
        ])
    }

    func testBrokenSamplesShowNothingInsteadOfLooping() {
        XCTAssertTrue(settingsPreviewMessages(.null).isEmpty)
        XCTAssertEqual(settingsPreviewMessages(["authors": ["Ava"], "messages": [["author": 0, "text": "a", "time": 1, "replyTo": 0], ["author": 4, "text": "b", "time": 2]]]).count, 1)
    }

    func testTheProcessFootprintIsRead() throws {
        XCTAssertGreaterThan(try XCTUnwrap(processFootprint()), 1 << 20)
    }
}
