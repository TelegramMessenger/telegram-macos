import Foundation
import InputDataUI
@_spi(LoomTools) import LoomUI
@testable import TelegramStart
import XCTest

final class StartFailureTests: XCTestCase {
    func testEveryReasonIsSaidAndOnlyANewerProfileCannotBeTriedAgain() {
        for (error, reason) in [(DatabaseKey.Failure.locked, "The system keyring is locked, unlock it and start again"), (.lost, "The system keyring doesn't have the key of the databases")] {
            let failure = StartFailure(error)
            XCTAssertEqual([failure.title, failure.info], ["Telegram Can't Open Its Data Folder", reason])
            XCTAssertTrue(failure.canTryAgain)
        }
        XCTAssertEqual(StartFailure(StartAccounts.AlreadyRunning()).info, "Telegram is already running with this folder")
        XCTAssertEqual(StartFailure(CocoaError(.fileWriteNoPermission)).info.isEmpty, false)
        XCTAssertFalse(StartFailure(TelegramStart.NewerProfile()).canTryAgain)
    }

    #if !os(Windows)
    func testAFolderTooDeepForTheDatabasesIsSaidBeforeAnythingIsMade() {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent(String(repeating: "d", count: max(1, StartAccounts.LongFolder.longest + 1 - base.path.utf8.count - 1)))
        XCTAssertEqual(folder.path.utf8.count, StartAccounts.LongFolder.longest + 1)
        XCTAssertThrowsError(try StartFolder(folder) { _ in }) { error in
            XCTAssertEqual(StartFailure(error).info, "The path of the data folder is \(StartAccounts.LongFolder.longest + 1) bytes long, Telegram can keep its data in a folder of up to \(StartAccounts.LongFolder.longest)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
    #endif

    func testEveryFailureShowsItsReasonAndItsButtonsInsideTheWindow() throws {
        let failures: [DatabaseKey.Failure] = [.damaged, .locked, .lost, .nameless, .older, .unerased, .unreadable], size = CGSize(width: 480, height: 320)
        for error in failures as [Error] + [StartAccounts.AlreadyRunning(), TelegramStart.NewerProfile()] {
            let failure = StartFailure(error), view = try XCTUnwrap(StartFailureWindow(failure, size: size).screen?.view)
            let parts = ["title", "info", "button.0"] + (failure.canTryAgain ? ["button.1"] : [])
            let places = try parts.map { try view.convert(view.rect(of: XCTUnwrap(view.element(id: $0), "\(error) \($0)")), to: nil) }
            XCTAssertTrue(places.allSatisfy { $0.height >= 14 && CGRect(origin: .zero, size: size).contains($0) }, "\(error) \(places)")
            XCTAssertEqual(view.element(id: "info")?.style.text, failure.info)
        }
    }

    func testTheWindowClosesWithTheAnswer() throws {
        for (button, tryAgain) in [("button.0", true), ("button.1", false)] {
            let message = StartFailureWindow(StartFailure(DatabaseKey.Failure.locked), size: CGSize(width: 900, height: 640)), view = try XCTUnwrap(message.screen?.view)
            XCTAssertTrue(message.window.isVisible)
            view.tap(try XCTUnwrap(view.element(id: button)))
            XCTAssertEqual(message.triesAgain, tryAgain)
            XCTAssertFalse(message.window.isVisible)
        }
    }
}
