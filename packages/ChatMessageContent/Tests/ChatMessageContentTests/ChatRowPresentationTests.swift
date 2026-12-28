import ChatModeTypes
import Foundation
import Localization
import LoomCore
import TelegramCore
import XCTest
@testable import ChatMessageContent

final class ChatRowPresentationTests: XCTestCase {
    private let gameScore: [String: Value] = ["score": .int(1_234), "game": .string("Lumberjack")]
    private let created: [String: Value] = ["channel": .bool(false), "author": .string("Ada"), "title": .string("Peers")]
    private let paid: [String: Value] = ["mode": .string("history"), "peer": .string("Ada"), "stars": .int(5)]

    override func setUpWithError() throws {
        try super.setUpWithError()
        try applyEnglishStrings()
    }

    private func assertRows(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(ChatServicePresentation.text("gameScore", gameScore), "scored 1234 in Lumberjack", file: file, line: line)
        XCTAssertEqual(ChatServicePresentation.text("migrated"), "This group was upgraded to a supergroup", file: file, line: line)
        XCTAssertEqual(ChatServicePresentation.record("groupCreated", created),
                       ["text": .string("Ada created the group \"Peers\""), "linkAuthor": .bool(true)], file: file, line: line)
        XCTAssertEqual(ChatEmptyPeerPresentation.resolve("paid", paid), .bool(true), file: file, line: line)
        XCTAssertEqual(ChatEmptyPeerPresentation.record("initial", paid)?["parts"],
                       .list([.record(["text": .string("Ada charges 5 Stars for each message"), "style": .string("medium")])]), file: file, line: line)
        XCTAssertEqual(ChatEmptyPeerPresentation.record("initial", [:])?["parts"],
                       .list([.record(["text": .string("No Saved Messages"), "style": .string("medium")])]), file: file, line: line)
    }

    func testRowsKeepLocalizedValuesAcrossRepeatedAndConcurrentCalls() {
        assertRows()
        assertRows()
        DispatchQueue.concurrentPerform(iterations: 64) { _ in assertRows() }
    }

    func testMissingHandlersAndEmptyResultsNeverReturnThePreviousOutput() {
        assertRows()
        XCTAssertNil(ChatServicePresentation.resolve("missing"))
        XCTAssertNil(ChatServicePresentation.record("missing", created))
        XCTAssertNil(ChatEmptyPeerPresentation.resolve("missing", paid))
        XCTAssertNil(ChatServicePresentation.record("timer", ["hasAuthor": .bool(false)]))
        XCTAssertNil(ChatServicePresentation.text("groupCreated", created))
        XCTAssertNil(ChatEmptyPeerPresentation.record("profile", ["hasCachedUser": .bool(false)]))
        assertRows()
    }

    func testEachRowReusesOneRuntimePerThread() throws {
        for id in ["chat.service.presentation", "chat.history.empty-peer.presentation"] {
            let key = "LoomDocumentEvaluator.\(id)"
            assertRows()
            let session = try XCTUnwrap(Thread.current.threadDictionary[key] as AnyObject?)
            assertRows()
            XCTAssertNotNil(ChatEmptyPeerItem.connectedPill(lines: .list([.record(["w": .double(80), "h": .double(16), "y": .double(0)])]), width: 80))
            XCTAssertTrue(session === Thread.current.threadDictionary[key] as AnyObject?)
        }
    }
}

func applyEnglishStrings() throws {
    let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    let strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    let localization = TelegramCore.Localization(version: 0, entries: strings.map { .string(key: $0.key, value: $0.value) })
    applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: localization, customPluralizationCode: nil), secondaryComponent: nil))
}
