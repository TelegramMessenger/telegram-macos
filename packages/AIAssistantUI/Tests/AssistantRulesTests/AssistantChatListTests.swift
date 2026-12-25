import XCTest
@testable import AssistantRules

final class AssistantChatListTests: XCTestCase {
    private var shelf = ChatShelf()

    private func exists(_ id: Int32, _ message: String = "", line: UInt = #line) {
        XCTAssertTrue(shelf.ids.contains(id), message, line: line)
    }

    func testNewChatGivesTheEmptyChatOfItsProjectAgain() {
        let old = shelf.add()
        let work = shelf.add(project: "Work")
        let new = shelf.add()
        shelf.newChat(in: .window)
        XCTAssertEqual(shelf.window, new)
        XCTAssertEqual(shelf.current, new)
        XCTAssertFalse(shelf.ids.contains(old))
        XCTAssertFalse(shelf.ids.contains(work))
        shelf.newChat(in: .window)
        XCTAssertEqual(shelf.window, new)
        XCTAssertEqual(shelf.ids, [0, new])
        shelf.newChat(project: "Work", in: .window)
        XCTAssertEqual(shelf.ids, [0, 1], "the old one goes first, so a full list has room")
    }

    func testNewChatLeavesChatsWithWordsAgentsAndGroupsAlone() {
        shelf.add(content: .words)
        shelf.add(.agent)
        shelf.add(.group(3))
        shelf.newChat(project: "Work", in: .window)
        XCTAssertEqual(shelf.ids, [0, 1, 2, 3, 4])
        XCTAssertEqual(shelf.chats.last?.project, "Work")
        XCTAssertEqual(shelf.window, 4)
    }

    func testNewChatInTheWindowKeepsTheEmptyChatOfThePanel() {
        shelf.newChat(in: .panel)
        let panel = shelf.panel
        shelf.newChat(project: "Work", in: .window)
        XCTAssertEqual(shelf.panel, panel)
        XCTAssertNotEqual(shelf.window, panel)
        exists(panel ?? -1)
    }

    func testNewChatInThePanelKeepsTheEmptyChatOfTheWindow() {
        shelf.newChat(project: "Work", in: .window)
        shelf.newChat(in: .panel)
        exists(shelf.window ?? -1)
        XCTAssertEqual(shelf.ids.count, 3)
    }

    func testNewChatKeepsTheEmptyChatOfAnEditor() {
        let editor = shelf.add()
        shelf.show(editor, in: .editor(editor))
        shelf.newChat(in: .window)
        XCTAssertNotEqual(shelf.window, editor)
        exists(editor)
        shelf.newChat(project: "Work", in: .editor(editor))
        XCTAssertFalse(shelf.ids.contains(editor))
    }

    func testAChatIsInTheWindowWhenMoreScreensShowItThanThePanelAndTheEditor() {
        func places(_ viewers: Int, editor: Bool = false, panel: Bool = false, leavesPanel: Bool = false) -> Set<AssistantPlace> {
            AssistantPlace.places(of: 4, viewers: viewers, isInEditor: editor, isInPanel: panel, belongsToPanel: panel || leavesPanel)
        }
        XCTAssertEqual(places(0), [])
        XCTAssertEqual(places(1), [.window])
        XCTAssertEqual(places(1, panel: true), [.panel])
        XCTAssertEqual(places(2, panel: true), [.panel, .window])
        XCTAssertEqual(places(1, editor: true), [.editor(4)])
        XCTAssertEqual(places(3, editor: true, panel: true), [.editor(4), .panel, .window])
        XCTAssertEqual(places(1, leavesPanel: true), [])
        XCTAssertEqual(places(2, leavesPanel: true), [.window])
    }

    func testTheWindowAndThePanelMayShareAnEmptyChat() {
        shelf.newChat(in: .window)
        shelf.newChat(in: .panel)
        XCTAssertEqual(shelf.panel, shelf.window)
        shelf.newChat(in: .window)
        XCTAssertEqual(shelf.panel, shelf.window)
        XCTAssertEqual(shelf.ids.count, 2)
    }

    func testNewChatDoesNotClearAReportThatAnotherPlaceShows() {
        let report = shelf.add(content: .report)
        shelf.show(report, in: .panel)
        shelf.newChat(in: .window)
        XCTAssertNotEqual(shelf.window, report)
        XCTAssertEqual(shelf.chats.first { $0.id == report }?.content, .report)
        shelf.newChat(in: .panel)
        XCTAssertEqual(shelf.panel, shelf.window)
    }

    func testAReportThatNobodyHasReadSurvivesNewChat() {
        let report = shelf.add(content: .report, unread: 1)
        shelf.newChat(in: .window)
        XCTAssertNotEqual(shelf.window, report)
        XCTAssertEqual(shelf.chats.first { $0.id == report }?.content, .report)
        shelf.add()
        shelf.apply(shelf.list.spare())
        exists(report)
        shelf.change(report) { $0.unread = 0 }
        shelf.newChat(in: .window)
        XCTAssertEqual(shelf.ids.count, 2)
        XCTAssertEqual(shelf.chats.last?.content, .nothing)
    }

    func testTheAssistantOfAScreenDoesNotTakeTheEmptyChatOfTheWindow() {
        shelf.newChat(in: .window)
        let window = shelf.window
        shelf.newChat(in: .panel, shared: false)
        XCTAssertNotEqual(shelf.panel, window)
        exists(window ?? -1)
        shelf.show(nil, in: .window)
        shelf.newChat(in: .panel, shared: false)
        XCTAssertEqual(shelf.ids.count, 2)
    }

    func testOneEmptyChatStaysForEveryProject() {
        shelf.open(shelf.add(.agent))
        let projects: [String?] = [nil, "Work", nil, "Work", "Home"]
        for project in projects { shelf.add(project: project) }
        shelf.apply(shelf.list.spare())
        XCTAssertEqual(shelf.ids, [0, 1, 4, 5, 6])
        shelf.open(5)
        shelf.show(nil, in: .window)
        shelf.add(project: "Work")
        shelf.apply(shelf.list.spare())
        XCTAssertEqual(shelf.ids, [0, 1, 4, 5, 6])
        shelf.change(5) { $0.content = .report }
        let spare = shelf.add(project: "Work")
        shelf.apply(shelf.list.spare())
        exists(spare)
    }

    func testTheSidebarKeepsEveryEmptyChatOnScreen() {
        let window = shelf.add(), panel = shelf.add(), spare = shelf.add()
        shelf.show(window, in: .window)
        shelf.show(panel, in: .panel)
        shelf.add()
        shelf.apply(shelf.list.spare())
        exists(window)
        exists(panel)
        XCTAssertFalse(shelf.ids.contains(spare))
    }

    func testATemporaryChatStaysInTheWindowWhenThePanelMakesAChat() {
        shelf.newTemporaryChat(in: .window)
        let temporary = shelf.window
        shelf.newChat(in: .panel)
        XCTAssertNotEqual(shelf.current, temporary)
        exists(temporary ?? -1)
        shelf.open(shelf.panel ?? -1)
        XCTAssertFalse(shelf.ids.contains(temporary ?? -1))
    }

    func testATemporaryChatGoesWhenItIsLeft() {
        shelf.newTemporaryChat(in: .window)
        shelf.show(nil, in: .window)
        shelf.apply(shelf.list.leftTemporary())
        exists(1, "the tab opens it again")
        shelf.select(0)
        XCTAssertEqual(shelf.ids, [0])
    }

    func testANewTemporaryChatReplacesOnlyTheOneOfItsPlace() {
        shelf.newTemporaryChat(in: .window)
        shelf.newTemporaryChat(in: .panel)
        XCTAssertEqual(shelf.window, 1)
        XCTAssertEqual(shelf.panel, 2)
        shelf.newTemporaryChat(in: .panel)
        XCTAssertEqual(shelf.ids, [0, 1, 2])
        XCTAssertEqual(shelf.chats.last?.created, 4)
        shelf.newTemporaryChat(in: .window)
        XCTAssertEqual(shelf.ids, [0, 2, 3])
    }

    func testDeletingAChatEmptiesEveryPlaceThatShowsIt() {
        let chat = shelf.add(content: .words)
        shelf.open(chat)
        shelf.show(chat, in: .panel)
        XCTAssertEqual(shelf.delete(chat), [.window, .panel])
    }

    func testDeletingTheChatOfThePanelLeavesTheWindowAlone() {
        shelf.open(shelf.add(content: .words))
        shelf.newChat(in: .panel)
        XCTAssertEqual(shelf.current, shelf.panel)
        XCTAssertEqual(shelf.delete(shelf.current), [.panel])
    }

    func testDeletingTheCurrentChatOpensTheGeneralOne() {
        let chat = shelf.add(content: .words), other = shelf.add(content: .words)
        shelf.select(chat)
        XCTAssertEqual(shelf.delete(other), [])
        shelf.show(chat, in: .editor(chat))
        XCTAssertEqual(shelf.delete(chat), [.window, .editor(chat)])
        XCTAssertEqual(shelf.current, 0)
    }

    func testALateAnswerDoesNotFindTheChatThatGotTheNumber() {
        let chat = shelf.chats[0]
        XCTAssertEqual(shelf.list.same(as: chat), chat)
        let group = shelf.add(.group(3))
        let asked = shelf.chats.last ?? chat
        shelf.change(group) { $0.kind = .ordinary }
        XCTAssertEqual(shelf.list.same(as: asked)?.id, group)
        _ = shelf.delete(group)
        XCTAssertEqual(shelf.add(content: .words), group)
        XCTAssertNil(shelf.list.same(as: asked))
        shelf.change(shelf.add()) { $0.created = asked.created }
        XCTAssertNil(shelf.list.same(as: asked), "another chat of the same second")
    }

    func testAReminderSetInATemporaryChatSurvivesTheChat() {
        shelf.newTemporaryChat(in: .window)
        let key = shelf.chats.last?.chatKey(account: 7) ?? ""
        XCTAssertEqual(key, "7-1-2")
        XCTAssertEqual(shelf.list.receiver(of: key, account: 7), 1)
        shelf.newTemporaryChat(in: .window)
        XCTAssertEqual(shelf.window, 1)
        XCTAssertEqual(shelf.list.receiver(of: key, account: 7), 0, "the general chat, not the one that has the number now")
    }

    func testProgressOfATemporaryChatThatIsGoneReachesNobody() {
        shelf.add(content: .words)
        shelf.newTemporaryChat(in: .window)
        let key = shelf.chats.last?.chatKey(account: 7) ?? ""
        XCTAssertEqual(shelf.list.receiver(of: key, account: 7, isProgress: true), 2)
        XCTAssertEqual(shelf.list.receiver(of: "7-2", account: 7, isProgress: true), 0, "a chat that had the number before")
        shelf.newTemporaryChat(in: .window)
        XCTAssertNil(shelf.list.receiver(of: key, account: 7, isProgress: true))
        for (key, chat) in [("7-1", 1), ("7-5", 0), ("7", 0)] as [(String, Int32)] {
            XCTAssertEqual(shelf.list.receiver(of: key, account: 7, isProgress: true), chat)
            XCTAssertEqual(shelf.list.receiver(of: key, account: 7), chat)
        }
    }
}
