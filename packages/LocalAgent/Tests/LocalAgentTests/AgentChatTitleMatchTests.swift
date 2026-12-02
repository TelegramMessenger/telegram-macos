import XCTest
@testable import LocalAgent

final class AgentChatTitleMatchTests: LocalAgentTestCase {
    private func chat(_ id: String, _ title: String) -> LocalAgentChat {
        return LocalAgentChat(id: id, title: title, kind: .group, username: nil, unread: 0)
    }

    func testLookalikeLatinFindsTheCyrillicTitle() {
        let chats = [chat("1", "Работа"), chat("2", "СНИКЕРС"), chat("3", "Snickers fans")]
        XCTAssertEqual(AgentChatTitleMatch.best("CHUKEPC", among: chats)?.id, "2")
        XCTAssertEqual(AgentChatTitleMatch.best("сникерс", among: chats)?.id, "2")
        XCTAssertEqual(AgentChatTitleMatch.best("работа", among: chats)?.id, "1")
    }

    func testCaseAccentsAndPunctuationDontMatter() {
        let chats = [chat("1", "Café — Team!"), chat("2", "Bedolaga Social Club")]
        XCTAssertEqual(AgentChatTitleMatch.best("cafe team", among: chats)?.id, "1")
        XCTAssertEqual(AgentChatTitleMatch.best("bedolaga", among: chats)?.id, "2")
    }

    func testAPartialNameOnlyMatchesWhenItPointsAtOneChat() {
        let chats = [chat("1", "Design team"), chat("2", "Design review"), chat("3", "Zoomer News")]
        XCTAssertNil(AgentChatTitleMatch.best("design", among: chats))
        XCTAssertEqual(AgentChatTitleMatch.best("design rev", among: chats)?.id, "2")
        XCTAssertEqual(AgentChatTitleMatch.best("zoomer", among: chats)?.id, "3")
        XCTAssertNil(AgentChatTitleMatch.best("zo", among: chats), "two letters are too few to guess from")
    }

    func testTheMostRecentExactTitleWins() {
        let chats = [chat("9", "Family"), chat("4", "family")]
        XCTAssertEqual(AgentChatTitleMatch.best("FAMILY", among: chats)?.id, "9")
    }

    func testAFailedUsernameIsNotAskedAgainForTenMinutes() {
        let start = Date()
        XCTAssertFalse(TelegramAgentEnvironment.recentlyUnresolved("nosuchchat_x1", now: start))
        TelegramAgentEnvironment.noteUnresolved("NoSuchChat_x1", now: start)
        XCTAssertTrue(TelegramAgentEnvironment.recentlyUnresolved("nosuchchat_x1", now: start.addingTimeInterval(60)))
        XCTAssertFalse(TelegramAgentEnvironment.recentlyUnresolved("nosuchchat_x1", now: start.addingTimeInterval(601)))
    }
}
