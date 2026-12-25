import XCTest
@testable import AssistantRules

final class AssistantGroupListTests: XCTestCase {
    private struct Team: AssistantListedGroup, Equatable {
        var id: Int
        var name = ""
    }

    private var teams = AssistantGroupList<Team>(removals: [])
    private var shelf = ChatShelf()

    private func load(_ ids: Int...) -> [AssistantGroupEdit] {
        teams.loaded(ids.map { Team(id: $0) }, chats: shelf.chats)
    }

    private var known: [Int]? { teams.groups?.map(\.id) }

    func testGroupsJoinTheirChatsAndGoneOnesLeaveThem() {
        let chat = shelf.add(.group(3)), gone = shelf.add(.group(4))
        shelf.add()
        XCTAssertNil(known)
        XCTAssertEqual(load(3, 5), [.join(3), .join(5), .leave(gone)])
        XCTAssertEqual(known, [3, 5])
        XCTAssertEqual(load(), [.leave(chat), .leave(gone)])
        XCTAssertEqual(known, [])
    }

    func testADeletedGroupStaysAwayUntilDictatorHasForgottenIt() {
        _ = load(3, 4)
        teams.removalWaits(3)
        XCTAssertEqual(teams.removed([3], chats: shelf.chats), [])
        XCTAssertEqual(known, [4])
        XCTAssertEqual(load(3, 4), [.removeAgain(3), .join(4)])
        XCTAssertEqual(known, [4])
        XCTAssertEqual(teams.removals, [3])
        XCTAssertEqual(load(4), [.join(4)])
        XCTAssertEqual(teams.removals, [])
        teams.removalWaits(4)
        teams.removalEnded(4)
        XCTAssertEqual(load(4), [.join(4)])
        let chat = shelf.add(.group(9))
        teams.removalWaits(9)
        teams.removalWaits(4)
        XCTAssertEqual(load(9, 4), [.removeAgain(4), .removeAgain(9), .leave(chat)])
    }

    func testSavingAGroupDoesNotBringADeletedOneBack() {
        _ = load(3, 4)
        teams.removalWaits(3)
        _ = teams.removed([3], chats: [ShelfChat]())
        XCTAssertEqual(teams.saved(Team(id: 4, name: "New name")), [.join(4)])
        XCTAssertEqual(teams.groups, [Team(id: 4, name: "New name")])
        XCTAssertEqual(teams.removals, [3])
        XCTAssertEqual(teams.saved(Team(id: 3)), [])
        XCTAssertEqual(load(3, 4), [.removeAgain(3), .join(4)])
    }

    func testGroupsSavedBeforeTheListIsKnownLeaveTheOtherChatsAlone() {
        shelf.add(.group(3))
        XCTAssertEqual(teams.saved(Team(id: 4)), [.join(4)])
        XCTAssertEqual(teams.saved(Team(id: 5)), [.join(5)])
        XCTAssertEqual(known, [4, 5])
        XCTAssertFalse(teams.isWhole)
        XCTAssertFalse(teams.isGone(3), "Dictator has to be told about its removal")
        _ = load(4, 5)
        XCTAssertTrue(teams.isWhole)
        XCTAssertTrue(teams.isGone(3))
        XCTAssertFalse(teams.isGone(4))
    }

    func testGroupsOfARemovedAgentBecomeOrdinaryChats() {
        let chat = shelf.add(.group(3))
        shelf.add(.group(4))
        _ = load(3, 4)
        XCTAssertEqual(teams.removed([3], chats: shelf.chats), [.leave(chat)])
        XCTAssertEqual(known, [4])
        XCTAssertEqual(teams.removed([], chats: shelf.chats), [])
    }

    func testTheListIsAskedForAgainWithLongerPauses() {
        for pause in [2, 4, 8, 16, 32, 60] as [TimeInterval] {
            XCTAssertEqual(teams.failed(), pause)
            XCTAssertNil(teams.failed(), "one question waits already")
            teams.retries()
        }
        XCTAssertNil(teams.failed())
    }

    func testAReconnectOrAnAnswerStartsThePausesAgain() {
        for _ in 0 ..< 7 {
            _ = teams.failed()
            teams.retries()
        }
        XCTAssertNil(teams.failed())
        teams.connected()
        XCTAssertEqual(teams.failed(), 2)
        teams.connected()
        XCTAssertNil(teams.failed(), "one question waits already")
        teams.retries()
        teams.connected()
        XCTAssertEqual(teams.failed(), 2)
        teams.retries()
        XCTAssertEqual(teams.failed(), 4)
        teams.retries()
        _ = load(3)
        XCTAssertEqual(teams.failed(), 2)
    }

    func testAnAgentRenamedWhileTheListLoadsIsAskedForAgain() {
        var reload = AssistantReload()
        reload.changed()
        XCTAssertTrue(reload.start())
        XCTAssertFalse(reload.ended())
        XCTAssertTrue(reload.start())
        XCTAssertFalse(reload.start())
        XCTAssertTrue(reload.ended())
        XCTAssertTrue(reload.start())
        reload.changed()
        XCTAssertTrue(reload.ended())
        XCTAssertFalse(reload.ended())
    }
}
