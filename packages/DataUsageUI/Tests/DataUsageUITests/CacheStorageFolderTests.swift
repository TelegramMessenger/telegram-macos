import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import DataUsageUI

final class CacheStorageFolderTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var manager: AccountManager<TelegramAccountManagerTypes>!

    override func setUp() {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        TempBox.initializeShared(basePath: folder.path, processType: "tests", launchSpecificId: 1)
        initializeAccountManagement()
        manager = AccountManager(basePath: folder.path + "/accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                                 accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        save(gigabytes: .max)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func save(gigabytes: Int32, seconds: Int32 = .max) {
        let saved = expectation(description: "Settings saved")
        let request = updateCacheStorageSettingsInteractively(accountManager: manager) { settings in
            var settings = settings
            (settings.defaultCacheStorageLimitGigabytes, settings.defaultCacheStorageTimeout) = (gigabytes, seconds)
            return settings
        }.start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 10)
        request.dispose()
    }

    private func media(_ name: String) throws -> MediaBox {
        let mediaBox = MediaBox(basePath: folder.appendingPathComponent(name).path, isMainProcess: true)
        for day in 1 ... 5 { try write("telegram-cloud-document-2-\(day)", megabytes: 300, days: day, to: mediaBox) }
        for day in [1, 6, 8] { try write("cache/preview-\(day)", megabytes: 1, days: day, to: mediaBox) }
        return mediaBox
    }

    private func write(_ name: String, megabytes: UInt64, days: Int, to mediaBox: MediaBox) throws {
        let path = mediaBox.basePath + "/" + name
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: nil))
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try file.truncate(atOffset: megabytes << 20)
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86400)], ofItemAtPath: path)
    }

    private func files(_ mediaBox: MediaBox) throws -> [String] {
        try ["", "/cache"].flatMap { folder in
            try FileManager.default.contentsOfDirectory(atPath: mediaBox.basePath + folder).filter { $0.hasPrefix("telegram-cloud-") || $0.hasPrefix("preview-") }.map { String($0.split(separator: "-").last!) + (folder.isEmpty ? "" : " preview") }
        }.sorted()
    }

    private func megabytes(_ mediaBox: MediaBox) throws -> Int {
        try FileManager.default.subpathsOfDirectory(atPath: mediaBox.basePath).reduce(0) { sum, path in
            let attributes = try FileManager.default.attributesOfItem(atPath: mediaBox.basePath + "/" + path)
            return attributes[.type] as? FileAttributeType == .typeRegular ? sum + ((attributes[.size] as? NSNumber)?.intValue ?? 0) : sum
        } >> 20
    }

    private func wait(_ mediaBox: MediaBox, for expected: [String]) throws {
        let end = Date().addingTimeInterval(40)
        while try files(mediaBox) != expected, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(try files(mediaBox), expected)
    }

    func testEveryOpenAccountFollowsTheSettingWhileTheAppRuns() throws {
        let first = try media("first"), second = try media("second"), closed = try media("closed"), all = try files(closed)
        let ids = (1 ... 3).map { AccountRecordId(rawValue: $0) }, accounts = Promise([ids[0]: first, ids[2]: closed])
        let enforcement = CacheStorageEnforcement.enforce(accounts.get(), accountManager: manager)
        accounts.set(.single([ids[0]: first, ids[1]: second]))
        let before = try megabytes(first)

        save(gigabytes: 1)
        for mediaBox in [first, second] { try wait(mediaBox, for: ["1", "1 preview", "2", "3"]) }
        print("media folder: \(before) MB before, \(try megabytes(first)) MB after the limit of 1024 MB")

        save(gigabytes: .max, seconds: 7 * 86400)
        try write("cache/preview-9", megabytes: 1, days: 9, to: first)
        try write("cache/preview-3", megabytes: 1, days: 3, to: first)
        try write("telegram-cloud-document-2-9", megabytes: 900, days: 9, to: first)
        try wait(first, for: ["1", "1 preview", "2", "3", "3 preview", "9"])

        XCTAssertEqual(try files(closed), all)

        enforcement.dispose()
        save(gigabytes: 0)
        let last = CacheStorageEnforcement.enforce(.single([ids[2]: closed]), accountManager: manager)
        defer { last.dispose() }
        try wait(closed, for: [])
        XCTAssertEqual(try files(first).count, 6)
    }
}
