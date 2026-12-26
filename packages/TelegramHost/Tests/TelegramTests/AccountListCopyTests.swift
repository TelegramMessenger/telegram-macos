import Foundation
@testable import TelegramStart
import XCTest

final class AccountListCopyTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("list-" + UUID().uuidString)
    private let accounts = Data(#"{"accessChallengeData":{},"currentRecordId":"-6461134564982119328","records":[{"attributes":[{"environment":{"environment":1}},{"sortOrder":{"order":1}}],"id":"-6461134564982119328"}]}"#.utf8)
    private var list: URL { folder.appendingPathComponent("atomic-state") }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testADamagedListComesBackFromItsCopy() throws {
        try accounts.write(to: list)
        AccountListCopy(in: folder).store()
        for damaged in [Data(count: accounts.count), accounts.prefix(accounts.count / 2), Data(), Data("[]".utf8)] {
            try Data(damaged).write(to: list)
            XCTAssertTrue(AccountListCopy(in: folder).restore())
            XCTAssertEqual(try Data(contentsOf: list), accounts)
        }
        try FileManager.default.removeItem(at: list)
        XCTAssertTrue(AccountListCopy(in: folder).restore())
        XCTAssertEqual(try Data(contentsOf: list), accounts)
    }

    func testAReadableListIsNeverReplaced() throws {
        try accounts.write(to: list)
        AccountListCopy(in: folder).store()
        let signedOut = Data(#"{"records":[],"accessChallengeData":{}}"#.utf8)
        try signedOut.write(to: list)
        XCTAssertFalse(AccountListCopy(in: folder).restore())
        XCTAssertEqual(try Data(contentsOf: list), signedOut)
    }

    func testAListThatCannotBeReadAtTheMomentIsLeftAlone() throws {
        try accounts.write(to: list)
        AccountListCopy(in: folder).store()
        let unread = Data(count: AccountListCopy.maximumLength + 1)
        try unread.write(to: list)
        XCTAssertFalse(AccountListCopy(in: folder).restore())
        XCTAssertEqual(try Data(contentsOf: list), unread)
    }

    func testADamagedListDoesNotReplaceTheCopy() throws {
        try accounts.write(to: list)
        AccountListCopy(in: folder).store()
        try Data(count: 180).write(to: list)
        AccountListCopy(in: folder).store()
        XCTAssertTrue(AccountListCopy(in: folder).restore())
        XCTAssertEqual(try Data(contentsOf: list), accounts)
    }

    func testLoginKeysStayOutOfTheCopy() throws {
        let withKeys = Data(#"{"records":[{"attributes":[{"backupData":{"data":"c2VjcmV0"}},{"_":{"data":"c2VjcmV0"}},{"sortOrder":{"order":1}}],"id":"7"}]}"#.utf8)
        try withKeys.write(to: list)
        AccountListCopy(in: folder).store()
        XCTAssertEqual(try Data(contentsOf: list), withKeys)
        try Data().write(to: list)
        XCTAssertTrue(AccountListCopy(in: folder).restore())
        XCTAssertEqual(String(decoding: try Data(contentsOf: list), as: UTF8.self), #"{"records":[{"attributes":[{"sortOrder":{"order":1}}],"id":"7"}]}"#)
    }

    func testANewFolderStaysEmpty() throws {
        XCTAssertFalse(AccountListCopy(in: folder).restore())
        AccountListCopy(in: folder).store()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
