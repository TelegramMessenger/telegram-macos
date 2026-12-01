import XCTest
@testable import HarnessCore

final class TemporaryChatTests: XCTestCase {
    private func readyLink(_ hermes: FakeHermes) -> AgentLink {
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        return link
    }

    func testATemporaryMessageNeitherReadsNorWritesMemory() throws {
        let hermes = FakeHermes()
        let link = readyLink(hermes)
        var looked = 0
        var hinted = 0
        var recorded = 0
        var answered = 0
        link.memoryContext = { _, _, _, _ in
            looked += 1
            return "[Related memories: drinks green tea]"
        }
        link.memoryCard = { "- drinks green tea" }
        link.recipeHint = { _, _ in
            hinted += 1
            return "[recipe hint]"
        }
        link.onTurn = { _, _, _ in recorded += 1 }
        link.onAnswered = { _, _ in answered += 1 }

        let temporary = try link.message(chat: "42-5-1730700000", text: "what do I drink?", temporary: true)
        XCTAssertTrue(temporary.text.contains("what do I drink?"), temporary.text)
        XCTAssertTrue(temporary.text.contains("temporary chat"), "a new temporary session is told not to keep anything: \(temporary.text)")
        XCTAssertFalse(temporary.text.contains("green tea"), "no memories reach a temporary chat: \(temporary.text)")
        XCTAssertFalse(temporary.text.contains("recipe hint"))
        XCTAssertEqual([looked, hinted, recorded, answered], [0, 0, 0, 0])
        XCTAssertNotEqual(link.lastChat, "42-5-1730700000", "a temporary chat never becomes the chat background replies go to")

        let later = try link.message(chat: "42-5-1730700000", text: "and now?", temporary: true)
        XCTAssertFalse(later.text.contains("temporary chat"), "the note is sent once per session")

        let normal = try link.message(chat: "42-5", text: "what do I drink?")
        XCTAssertTrue(normal.text.contains("green tea"), normal.text)
        XCTAssertEqual(looked, 1)
        XCTAssertEqual(recorded, 1)
    }

    func testATemporaryMessageIsNotSavedForReplayWhenTheAgentIsAway() {
        let hermes = FakeHermes()
        let link = readyLink(hermes)
        link.suspendForRestart()
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        var hooks = ClientHooks(link: { link })
        hooks.pending = pending
        var titles: [String] = []
        hooks.noteTitle = { chat, _ in titles.append(chat) }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))

        let temporary = groupsRequest(server, "POST", "/v1/message", ["chat": "42-5-1730700000", "text": "secret plan", "stream": true, "temporary": true, "title": "Temporary Chat"])
        XCTAssertEqual(temporary.status, 200)
        XCTAssertTrue(pending.all.isEmpty, "a temporary message never lands in the pending file")
        XCTAssertFalse(temporary.body.contains("It's saved"), temporary.body)
        XCTAssertTrue(temporary.body.contains("\"error\""), temporary.body)
        XCTAssertTrue(titles.isEmpty, "a temporary chat doesn't name its session")

        let normal = groupsRequest(server, "POST", "/v1/message", ["chat": "42-5", "text": "plan", "stream": true, "title": "Plans"])
        XCTAssertEqual(pending.all.map(\.text), ["plan"], normal.body)
        XCTAssertEqual(titles, ["42-5"])
    }
}
