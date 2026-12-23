import AccountResetSupport
import Foundation
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class DeveloperAppResetBackupTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let backup = AccountBackupData(masterDatacenterId: 2, peerId: 7, masterDatacenterKey: Data([1, 2]), masterDatacenterKeyId: 3,
                                           notificationEncryptionKeyId: nil, notificationEncryptionKey: nil, additionalDatacenterKeys: [:])
    private var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func store(key: UInt8 = 1, folder: URL? = nil) throws -> DeveloperAppResetBackupStore {
        let parameters = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: try XCTUnwrap(.init(data: Data(repeating: key, count: 32))),
                                                      salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        return DeveloperAppResetBackupStore(accountBasePath: (folder ?? root).path, accountId: AccountRecordId(rawValue: 5), encryptionParameters: parameters)
    }

    func testOnlyTheRightKeyOpensABackup() throws {
        try store().save(backup)
        XCTAssertThrowsError(try store(key: 2).loadForRestoration())
        XCTAssertEqual(try store().loadForRestoration()?.data, backup)
    }

    func testABackupIsRemovedOnlyAfterTheResettingProcessExits() throws {
        let process = Process()
        let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        process.standardInput = input
        try process.run()
        let store = try store()
        for identifier in [process.processIdentifier, 1] {
            try store.save(backup, resetProcessIdentifier: identifier)
            try store.completeRestoration(store.loadForRestoration())
            XCTAssertNotNil(try store.loadForRestoration())
        }
        try store.save(backup, resetProcessIdentifier: process.processIdentifier)
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        try store.completeRestoration(store.loadForRestoration())
        XCTAssertNil(try store.loadForRestoration())
    }

    func testSavingWaitsForTheFolderLockAndThenClearsStagingFolders() throws {
        let staging = "developer-reset-backup.preparing-" + UUID().uuidString
        try FileManager.default.createDirectory(at: root.appendingPathComponent(staging), withIntermediateDirectories: false)
        let store = try store()
        let saved = DispatchSemaphore(value: 0)
        let locked: Void? = Platform.current.regularFiles.withLockedDirectory(root.path) {
            DispatchQueue.global().async { [backup] in
                if (try? store.save(backup)) != nil { saved.signal() }
            }
            XCTAssertEqual(saved.wait(timeout: .now() + 0.3), .timedOut)
            XCTAssertEqual(names, [staging])
        }
        XCTAssertNotNil(locked)
        XCTAssertEqual(saved.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(names, ["developer-reset-backup"])
    }

    func testAFailedReadReleasesTheFolderLock() throws {
        try Data([1]).write(to: root.appendingPathComponent("developer-reset-backup"))
        XCTAssertThrowsError(try store().loadForRestoration())
        let released = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [root] in
            Platform.current.regularFiles.withLockedDirectory(root.path) { _ = released.signal() }
        }
        XCTAssertEqual(released.wait(timeout: .now() + 5), .success)
    }

    func testASymbolicLinkIsNotAcceptedAsTheAccountFolder() throws {
        let account = root.appendingPathComponent("account"), link = root.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: account)
        XCTAssertThrowsError(try store(folder: link).save(backup))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: account.path), [])
    }
}
