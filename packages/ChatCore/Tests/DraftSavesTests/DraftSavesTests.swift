import XCTest
import DraftSaves

private struct Chat {
    var saves = DraftSaves(stored: "")
    var field = "" { didSet { if field != oldValue { saves.isTaken = false; save() } } }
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
        case .keep:
            waiting = nil
            if disk.isEmpty, !saves.isTaken { disk = draft }
        case .cancel: waiting = nil
        case .nothing: break
        }
        pass(0)
    }

    mutating func pass(_ seconds: Double) {
        now += seconds
        guard let due = waiting, due.at <= now else { return }
        waiting = nil
        saves.didStore(due.draft, isTaken: saves.isTaken)
        disk = due.draft
        writes += 1
    }

    mutating func activate(typing text: String? = nil) {
        guard !saves.isUnsaved(saves.draft(field: field)) else { return save(force: true) }
        if let text { field = text }
        guard saves.canTake(over: field, isCleared: disk.isEmpty), disk != field else { return }
        saves.didStore(disk)
        field = disk
        saves.isTaken = true
    }

    mutating func take(_ text: String) {
        disk = text
        activate()
        XCTAssertEqual(field, text)
    }

    mutating func reopen() {
        save(force: true)
        saves.didStore(disk)
        field = disk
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

    func testUntouchedFieldIsNotStoredOverAnotherDevice() {
        for old in ["", "old"] {
            var chat = Chat(stored: old)
            chat.disk = "from the phone"
            chat.save(force: true)
            chat.pass(60)
            XCTAssertEqual(chat.disk, "from the phone")
            chat.activate()
            XCTAssertEqual(chat.field, "from the phone")
            XCTAssertEqual(chat.writes, 0)
        }
    }

    func testClearingOnAnotherDeviceEmptiesOnlyAnUntouchedField() {
        var untouched = Chat()
        untouched.take("text")
        untouched.disk = ""
        untouched.activate()
        XCTAssertEqual(untouched.field, "")
        XCTAssertEqual(untouched.writes, 0)

        var typed = Chat(stored: "text")
        typed.field = "text, longer"
        typed.disk = ""
        typed.activate()
        XCTAssertEqual(typed.field, "text, longer")
        XCTAssertEqual(typed.disk, "text, longer")
    }

    func testClearingAfterASendFromHereKeepsTheStoredText() {
        for isTyped in [true, false] {
            var chat = Chat()
            if isTyped {
                chat.field = "next"
                chat.pass(10)
            } else {
                chat.take("next")
            }
            chat.saves.isSending = true
            chat.disk = ""
            chat.saves.isSending = false
            chat.activate()
            XCTAssertEqual(chat.field, "next")
            XCTAssertEqual(chat.disk, "next")
            chat.disk = ""
            chat.activate()
            XCTAssertEqual(chat.field, isTyped ? "next" : "")
        }
    }

    func testClearingOnAnotherDeviceKeepsStoredTextTypedHere() {
        for old in ["", "from the phone"] {
            for isRead in [true, false] {
                var chat = Chat(stored: old)
                chat.field += " typed on the Mac"
                chat.pass(10)
                let text = chat.field
                XCTAssertEqual(chat.disk, text)
                chat.disk = ""
                if isRead { chat.activate() }
                XCTAssertEqual(chat.field, text)
                chat.save(force: true)
                XCTAssertEqual(chat.disk, text)
            }
        }
    }

    func testTextInTheFieldAtOpeningSurvivesTheClearing() {
        for isTyped in [true, false] {
            for isRead in [true, false] {
                var chat = Chat()
                if isTyped { chat.field = "text" } else { chat.take("text") }
                chat.reopen()
                chat.disk = ""
                if isRead { chat.activate() }
                XCTAssertEqual(chat.field, "text")
                chat.save(force: true)
                XCTAssertEqual(chat.disk, "text")
            }
        }
    }

    func testTakenTextChangedHereSurvivesTheClearing() {
        for changes in [["from the phone and the Mac"], ["changed", "from the phone"]] {
            var chat = Chat()
            chat.take("from the phone")
            for text in changes {
                chat.field = text
                chat.pass(10)
            }
            chat.disk = ""
            chat.activate()
            XCTAssertEqual(chat.field, changes.last)
            chat.save(force: true)
            XCTAssertEqual(chat.disk, changes.last)
        }
    }

    func testTakenTextTypedAgainHereSurvivesTheClearing() {
        for changes in [["", "from the phone"], ["from the phone and the Mac", "from the phone"]] {
            var chat = Chat()
            chat.take("from the phone")
            for text in changes { chat.field = text }
            chat.disk = ""
            chat.activate()
            XCTAssertEqual(chat.field, "from the phone")
            chat.save(force: true)
            XCTAssertEqual(chat.disk, "from the phone")
        }
    }

    func testDraftOfAnotherDeviceReplacesStoredTextAndFollowsItsClearing() {
        var chat = Chat()
        chat.field = "typed on the Mac"
        chat.pass(10)
        for text in ["from the phone", ""] {
            chat.disk = text
            chat.save(force: true)
            XCTAssertEqual(chat.disk, text)
            chat.activate()
            XCTAssertEqual(chat.field, text)
        }
        XCTAssertEqual(chat.writes, 1)
    }

    func testStoredTextSentFromHereDoesNotComeBackAfterTheClearing() {
        for isReopened in [true, false] {
            var chat = Chat()
            chat.field = "sent"
            chat.pass(10)
            if isReopened { chat.reopen() }
            chat.saves.isSending = true
            chat.field = ""
            chat.disk = ""
            chat.saves.isSending = false
            chat.activate()
            chat.save(force: true)
            XCTAssertEqual(chat.field, "")
            XCTAssertEqual(chat.disk, "")
        }
    }

    func testTextTypedDuringAReadIsNotReplaced() {
        for disk in ["", "from the phone"] {
            var chat = Chat(stored: "old")
            chat.disk = disk
            chat.activate(typing: "typed on the Mac")
            XCTAssertEqual(chat.field, "typed on the Mac")
            chat.save(force: true)
            XCTAssertEqual(chat.disk, "typed on the Mac")
        }
    }

    func testTextStoredDuringASendSurvivesTheClearing() {
        var chat = Chat()
        chat.saves.isSending = true
        chat.field = "next"
        chat.pass(10)
        chat.disk = ""
        chat.saves.isSending = false
        chat.activate()
        XCTAssertEqual(chat.field, "next")
        XCTAssertEqual(chat.disk, "next")
    }

    func testSentTextIsClearedInEitherOrder() {
        for isMarkedFirst in [true, false] {
            var chat = Chat(stored: "sent")
            if isMarkedFirst {
                chat.saves.isSending = true
                chat.save(force: true)
            }
            chat.field = ""
            chat.saves.isSending = true
            XCTAssertEqual(chat.disk, "")
            chat.saves.isSending = false
            chat.disk = "from the phone"
            chat.activate()
            XCTAssertEqual(chat.field, "from the phone")
        }
    }

    func testOpenSendWindowTakesAndStoresNothing() {
        for caption in ["", "a caption"] {
            var chat = Chat(stored: caption)
            _ = chat.openSendWindow()
            chat.disk = "from the phone"
            chat.activate()
            chat.save(force: true)
            XCTAssertEqual(chat.field, "")
            XCTAssertEqual(chat.disk, "from the phone")
            XCTAssertEqual(chat.writes, 0)
        }
    }
}
