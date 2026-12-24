import PhotoEditing
import XCTest

final class PhotoEditSessionTests: XCTestCase {
    private var session = PhotoEditSession<String>()

    func testASaveOfTheShownEditIsSavedOnce() {
        let save = session.save("cat")
        XCTAssertEqual(save.edit, "cat")
        XCTAssertTrue(session.isSaving)
        XCTAssertFalse(session.isEditing)
        XCTAssertTrue(session.isCurrent(save, with: "cat"))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .saved)
        XCTAssertTrue(session.isEditing)
        XCTAssertFalse(session.isRunning(save))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .ignored)
    }

    func testAChangeWhileSavingOvertakesTheSave() {
        let save = session.save("cat")
        XCTAssertFalse(session.isCurrent(save, with: "cat with a hat"))
        XCTAssertTrue(session.isRunning(save))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat with a hat"), .overtaken)
        XCTAssertTrue(session.isEditing)
        let next = session.save("cat with a hat")
        XCTAssertEqual(session.finish(next, succeeded: true, with: "cat with a hat"), .saved)
    }

    func testAnUndoneChangeKeepsTheSave() {
        let save = session.save("cat")
        XCTAssertFalse(session.isCurrent(save, with: "dog"))
        XCTAssertTrue(session.isCurrent(save, with: "cat"))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .saved)
    }

    func testAFailedSaveReturnsToEditing() {
        let save = session.save("cat")
        XCTAssertEqual(session.finish(save, succeeded: false, with: "cat"), .failed)
        XCTAssertTrue(session.isEditing)
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .ignored)
        let changed = session.save("cat")
        XCTAssertEqual(session.finish(changed, succeeded: false, with: "dog"), .failed)
    }

    func testCancelWhileSavingIgnoresTheLateAnswer() {
        let save = session.save("cat")
        session.cancelSave()
        XCTAssertTrue(session.isEditing)
        XCTAssertFalse(session.isCurrent(save, with: "cat"))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .ignored)
        let next = session.save("cat")
        XCTAssertEqual(session.finish(save, succeeded: false, with: "cat"), .ignored)
        XCTAssertTrue(session.isSaving)
        XCTAssertEqual(session.finish(next, succeeded: true, with: "cat"), .saved)
        session.cancelSave()
        XCTAssertTrue(session.isEditing)
    }

    func testANewerSaveReplacesTheOlderOne() {
        let older = session.save("cat"), newer = session.save("cat")
        XCTAssertFalse(session.isRunning(older))
        XCTAssertEqual(session.finish(older, succeeded: true, with: "cat"), .ignored)
        XCTAssertEqual(session.finish(newer, succeeded: true, with: "cat"), .saved)
    }

    func testOnlyTheNewestChoiceIsCurrent() {
        let first = session.choose(), second = session.choose()
        XCTAssertNotEqual(first.number, second.number)
        XCTAssertFalse(session.isCurrent(first))
        XCTAssertTrue(session.isCurrent(second))
    }

    func testAnotherChoiceOvertakesTheSave() {
        _ = session.choose()
        let save = session.save("cat")
        XCTAssertTrue(session.isCurrent(save, with: "cat"))
        let choice = session.choose()
        XCTAssertTrue(session.isCurrent(choice))
        XCTAssertFalse(session.isCurrent(save, with: "cat"))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .overtaken)
    }

    func testASaveKeepsTheChoiceCurrent() {
        let choice = session.choose(), save = session.save("cat")
        XCTAssertTrue(session.isCurrent(choice))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .saved)
        XCTAssertTrue(session.isCurrent(choice))
    }

    func testClosingHappensOnceAndEndsEverything() {
        let choice = session.choose(), save = session.save("cat")
        XCTAssertTrue(session.close())
        XCTAssertFalse(session.close())
        XCTAssertTrue(session.isClosed)
        XCTAssertFalse(session.isSaving)
        XCTAssertFalse(session.isEditing)
        XCTAssertFalse(session.isCurrent(choice))
        XCTAssertEqual(session.finish(save, succeeded: true, with: "cat"), .ignored)
        session.cancelSave()
        XCTAssertTrue(session.isClosed)
        let late = session.save("cat")
        XCTAssertTrue(session.isClosed)
        XCTAssertFalse(session.isRunning(late))
        XCTAssertFalse(session.isCurrent(session.choose()))
    }
}
