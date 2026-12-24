import XCTest
import DraftSaves

private struct Chat {
    var saves = DraftSaves(stored: "")
    var field = "" { didSet { if field != oldValue { save() } } }
    var disk = "", writes = 0, now = 0.0
    private var waiting: (at: Double, draft: String)?

    init(stored: String = "") {
        saves.didStore(stored)
        disk = stored
        field = stored
    }

    mutating func save(force: Bool = false) {
        let draft = saves.draft(field: field)
        switch saves.next(draft, isEmpty: draft.isEmpty, force: force, now: now) {
        case let .save(delay): waiting = (now + delay, draft)
        case .cancel: waiting = nil
        case .nothing: break
        }
        pass(0)
    }

    mutating func pass(_ seconds: Double) {
        now += seconds
        guard let due = waiting, due.at <= now else { return }
        waiting = nil
        saves.didStore(due.draft)
        disk = due.draft
        writes += 1
    }

    mutating func openSendWindow() -> String {
        let taken = field
        saves.sendWindow = { taken }
        field = ""
        return taken
    }

    mutating func closeSendWindow(returning text: String = "") {
        field = text
        saves.sendWindow = { nil }
        save()
    }
}

final class DraftSavesTests: XCTestCase {
    func testTypingWithoutALongPauseIsStoredEveryTenSeconds() {
        var chat = Chat(), unsaved = 0
        for _ in 1 ... 60 {
            chat.field += "a"
            chat.pass(1)
            unsaved = max(unsaved, chat.field.count - chat.disk.count)
        }
        XCTAssertLessThan(unsaved, 10)
        XCTAssertEqual(chat.writes, 6)
    }

    func testPausesOfTenSecondsStoreOnceEach() {
        var chat = Chat()
        for word in ["one ", "two ", "three "] {
            chat.field += word
            chat.pass(10)
            XCTAssertEqual(chat.disk, chat.field)
        }
        XCTAssertEqual(chat.writes, 3)
    }

    func testTextInTheSendWindowStaysStored() {
        var chat = Chat(stored: "an hour old")
        _ = chat.openSendWindow()
        chat.pass(60)
        XCTAssertEqual(chat.disk, "an hour old")
        XCTAssertEqual(chat.writes, 0)
        chat.save(force: true)
        XCTAssertEqual(chat.disk, "an hour old")
    }

    func testQuittingStoresTheCaptionEditedInTheSendWindow() {
        var chat = Chat(stored: "old")
        _ = chat.openSendWindow()
        chat.saves.sendWindow = { "edited" }
        XCTAssertTrue(chat.saves.isUnsaved(chat.saves.draft(field: chat.field)))
        chat.save(force: true)
        XCTAssertEqual(chat.disk, "edited")
    }

    func testSentTextDoesNotComeBack() {
        var stored = Chat(stored: "stored before")
        _ = stored.openSendWindow()
        stored.closeSendWindow()
        XCTAssertEqual(stored.disk, "")
        XCTAssertEqual(stored.writes, 1)

        var typed = Chat()
        typed.field = "just typed"
        _ = typed.openSendWindow()
        typed.closeSendWindow()
        typed.pass(60)
        XCTAssertEqual(typed.disk, "")
        XCTAssertEqual(typed.writes, 0)
    }

    func testClosedSendWindowGivesTheTextBackAndKeepsItStored() {
        var chat = Chat(stored: "old")
        let text = chat.openSendWindow()
        chat.saves.sendWindow = { "edited" }
        chat.save(force: true)
        chat.closeSendWindow(returning: text)
        chat.pass(10)
        XCTAssertEqual(chat.field, "old")
        XCTAssertEqual(chat.disk, "old")
    }

    func testUnchangedDraftIsNotStoredAgain() {
        var chat = Chat(stored: "kept")
        XCTAssertFalse(chat.saves.isUnsaved(chat.field))
        chat.save()
        chat.field += "!"
        chat.field = "kept"
        chat.pass(60)
        XCTAssertEqual(chat.writes, 0)
        chat.field += "?"
        XCTAssertTrue(chat.saves.isUnsaved(chat.field))
    }

    func testLeavingAnAccountEndsTheWait() {
        var chat = Chat()
        chat.field = "written before the switch"
        chat.pass(1)
        chat.save(force: true)
        XCTAssertEqual(chat.disk, "written before the switch")
        chat.disk = "written after coming back"
        chat.pass(60)
        XCTAssertEqual(chat.disk, "written after coming back")
    }

    func testClearedFieldIsStoredAtOnce() {
        var chat = Chat(stored: "text")
        chat.field = "text, longer"
        chat.field = ""
        XCTAssertEqual(chat.disk, "")
        chat.pass(60)
        XCTAssertEqual(chat.writes, 1)
    }
}
