import XCTest
@testable import ChatCore
@testable import ChatUI

final class PairedInlineBotMentionTests: XCTestCase {
    private struct Candidate: Equatable {
        let id: Int64
        let title: String
        let username: String?
    }

    private let paired = Candidate(id: 1, title: "Dictator", username: "DictatorRemoteBot")
    private let gif = Candidate(id: 2, title: "GIF Search", username: "gif")
    private let agent = Candidate(id: 3, title: "Agent", username: "agent")
    private let alice = Candidate(id: 10, title: "Alice", username: "alice")
    private let nameless = Candidate(id: 11, title: "Bob", username: nil)

    private func merge(paired: Candidate?, recent: [Candidate], participants: [Candidate] = [], query: String) -> [Candidate] {
        let normalized = query.lowercased()
        return PairedInlineBotMention.merge(paired: paired, recent: recent, participants: participants, query: normalized, id: { $0.id }, username: { $0.username }, nameMatches: { candidate in
            normalized.isEmpty || candidate.title.lowercased().split(separator: " ").contains(where: { $0.hasPrefix(normalized) })
        })
    }

    func testEmptyQueryPutsPairedBotFirst() {
        XCTAssertEqual(merge(paired: paired, recent: [agent, gif], participants: [alice], query: ""), [paired, agent, gif, alice])
    }

    func testWithoutPairedBotListIsUnchanged() {
        XCTAssertEqual(merge(paired: nil, recent: [agent, gif], participants: [alice, nameless], query: ""), [agent, gif, alice, nameless])
        XCTAssertEqual(merge(paired: nil, recent: [], participants: [], query: "a"), [])
    }

    func testPairedBotAlreadyRecentMovesToTheTopOnce() {
        XCTAssertEqual(merge(paired: paired, recent: [agent, paired, gif], query: ""), [paired, agent, gif])
    }

    func testPairedBotThatIsAlsoAMemberAppearsOnce() {
        XCTAssertEqual(merge(paired: paired, recent: [gif], participants: [alice, paired], query: ""), [paired, gif, alice])
    }

    func testUsernamePrefixMatchesCaseInsensitively() {
        XCTAssertEqual(merge(paired: paired, recent: [], query: "dic"), [paired])
        XCTAssertEqual(merge(paired: paired, recent: [], query: "DICTATORremote"), [paired])
        XCTAssertEqual(merge(paired: paired, recent: [], query: "dictatorremotebot"), [paired])
    }

    func testNonMatchingQueryLeavesPairedBotOut() {
        XCTAssertEqual(merge(paired: paired, recent: [gif], query: "gi"), [gif])
        XCTAssertEqual(merge(paired: paired, recent: [], participants: [alice], query: "ali"), [alice])
        XCTAssertEqual(merge(paired: paired, recent: [], query: "remote"), [])
        XCTAssertEqual(merge(paired: paired, recent: [], query: "dictatorremotebotx"), [])
    }

    func testNameMatchCountsToo() {
        let named = Candidate(id: 5, title: "Remote Control", username: "rc_owner_bot")
        XCTAssertEqual(merge(paired: named, recent: [agent], query: "cont"), [named, agent])
        XCTAssertEqual(merge(paired: named, recent: [], query: "rc_"), [named])
    }

    func testMatchesHelper() {
        XCTAssertTrue(PairedInlineBotMention.matches(query: "", username: nil, nameMatches: false))
        XCTAssertTrue(PairedInlineBotMention.matches(query: "Di", username: "dictator_bot", nameMatches: false))
        XCTAssertTrue(PairedInlineBotMention.matches(query: "zz", username: "dictator_bot", nameMatches: true))
        XCTAssertFalse(PairedInlineBotMention.matches(query: "zz", username: "dictator_bot", nameMatches: false))
        XCTAssertFalse(PairedInlineBotMention.matches(query: "d", username: nil, nameMatches: false))
        XCTAssertFalse(PairedInlineBotMention.matches(query: "d", username: "", nameMatches: false))
    }
}
