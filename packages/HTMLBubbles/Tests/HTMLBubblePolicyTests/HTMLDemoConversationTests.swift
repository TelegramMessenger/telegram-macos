import Foundation
import HTMLBubblePolicy
import XCTest

final class HTMLDemoConversationTests: XCTestCase {
    private func parse(_ lines: String...) -> HTMLDemoConversation {
        HTMLDemoConversation.parse(id: "chat", text: lines.joined(separator: "\n"))
    }

    func testParticipantsMessagesAndActions() {
        let chat = parse("@title Ignored", "@participant bot | Bot | blue", "@participant alex|Alex|red|me", "",
                         "--- bot delay=1.5 on=a,,b on=c", "<b>One</b>", "@participant late|Late", "",
                         "--- alex bare", "  Two  ", "@on vote", "--- bot", "Three", "@on empty", "ignored")
        XCTAssertEqual(chat.id, "chat")
        XCTAssertEqual(chat.participants.map(\.id), ["bot", "alex"])
        XCTAssertEqual(chat.me?.id, "alex")
        XCTAssertEqual(chat.participant("bot")?.isMe, false)
        XCTAssertNil(chat.participant("late"))
        XCTAssertEqual(chat.messages.map(\.senderId), ["bot", "alex"])
        XCTAssertEqual(chat.messages.map(\.html), ["<div class=\"widget\">\n<b>One</b>\n@participant late|Late\n</div>", "Two"])
        XCTAssertEqual(chat.messages.map(\.delay), [1.5, 0])
        XCTAssertEqual(chat.messages.map(\.activeKeys), [["a", "b", "c"], []])
        XCTAssertEqual(chat.actions.mapValues { $0.map(\.html) }, ["vote": ["<div class=\"widget\">\nThree\n</div>"], "empty": []])
    }

    func testMalformedInput() {
        let empty = parse("")
        XCTAssertEqual(empty.participants.map(\.id), ["me"])
        XCTAssertEqual(empty.me?.id, "me")
        XCTAssertTrue(empty.messages.isEmpty)
        XCTAssertTrue(empty.actions.isEmpty)

        let chat = parse("text", "@participant", "@participant only", "@participants x|X", " @participant y|Y", "@participant |", "@participant z|Z|red|Me",
                         "---", "--- bot delay=soon delay on= bareness", "---- not a header", "---bot", "@on", "@on ", "--- bot bare delay=-1")
        XCTAssertEqual(chat.participants.map(\.id), ["me", "", "z"])
        XCTAssertEqual(chat.messages.map(\.senderId), ["", "bot"])
        XCTAssertEqual(chat.messages.map(\.html), ["<div class=\"widget\">\n\n</div>", "<div class=\"widget\">\n---- not a header\n---bot\n@on\n</div>"])
        XCTAssertEqual(chat.messages.map(\.delay), [0, 0])
        XCTAssertEqual(chat.messages.map(\.activeKeys), [[], []])
        XCTAssertEqual(chat.actions[""]?.map(\.html), [""])
        XCTAssertEqual(chat.actions[""]?.map(\.delay), [-1])
    }

    func testWindowsLineEndingsAndRepeatedActions() {
        let chat = HTMLDemoConversation.parse(id: "chat", text: "@participant a|A|x|me\r\n--- a bare\r\nText\r\n@on x\r\n--- a bare\r\nOld\r\n@on x\r\n--- a bare\r\nNew\r\n")
        XCTAssertEqual(chat.me?.id, "a")
        XCTAssertEqual(chat.messages.map(\.html), ["Text"])
        XCTAssertEqual(chat.actions["x"]?.map(\.html), ["New"])
    }

    func testLoadsChatFilesInNameOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("--- me bare\nSecond".utf8).write(to: directory.appendingPathComponent("02-second.chat"))
        try Data("--- me bare\nFirst".utf8).write(to: directory.appendingPathComponent("01-first.chat"))
        try Data([0xC3, 0x28]).write(to: directory.appendingPathComponent("03-broken.chat"))
        try Data("--- me bare\nOther".utf8).write(to: directory.appendingPathComponent("04-other.txt"))
        let chats = HTMLDemoConversation.load(from: directory)
        XCTAssertEqual(chats.map(\.id), ["01-first", "02-second"])
        XCTAssertEqual(chats.flatMap { $0.messages.map(\.html) }, ["First", "Second"])
        XCTAssertTrue(HTMLDemoConversation.load(from: directory.appendingPathComponent("missing")).isEmpty)
        XCTAssertTrue(HTMLDemoConversation.load(from: nil).isEmpty)
    }
}
