import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import DataUsageUI

final class CacheStorageFolderTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var manager: AccountManager<TelegramAccountManagerTypes>!

    override func setUp() {
        EngineTempBox.initializeShared(basePath: folder.path, processType: "tests", launchSpecificId: 1)
        manager = OfflineAccount.manager(at: folder.path, isTemporary: true, useCaches: false)
        save(gigabytes: .max)
    }

    override func tearDown() { OfflineAccount.removeAccountDirectory(folder) }

    private func save(gigabytes: Int32, seconds: Int32 = .max) {
        let saved = expectation(description: "Settings saved")
        _ = updateCacheStorageSettingsInteractively(accountManager: manager) { settings in
            var settings = settings
            (settings.defaultCacheStorageLimitGigabytes, settings.defaultCacheStorageTimeout) = (gigabytes, seconds)
            return settings
        }.start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 10)
    }

    private func media(_ name: String) throws -> TelegramEngine {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: folder.appendingPathComponent(name).path, manager: manager).account)
        for day in 1 ... 5 { try write("telegram-cloud-document-2-\(day)", megabytes: 300, days: day, to: engine) }
        for day in [1, 6, 8] { try write("cache/preview-\(day)", megabytes: 1, days: day, to: engine) }
        return engine
    }

    private func write(_ name: String, megabytes: UInt64, days: Int, to engine: TelegramEngine) throws {
        let path = engine.resources.mediaBasePath + "/" + name
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: nil))
        let file = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try file.truncate(atOffset: megabytes << 20)
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(days) * 86400)], ofItemAtPath: path)
    }

    private func enforce(_ engine: TelegramEngine) -> Disposable {
        CacheStorageEnforcement.enforce(folder: engine.resources.mediaBasePath, accountManager: manager) { [weak engine] in engine?.resources.setMaxStoreTimes(general: $0.general, shortLived: $0.shortLived, gigabytesLimit: $0.gigabytes) }
    }

    private func files(_ engine: TelegramEngine) throws -> [String] {
        try ["", "/cache"].flatMap { folder in
            try FileManager.default.contentsOfDirectory(atPath: engine.resources.mediaBasePath + folder).filter { $0.hasPrefix("telegram-cloud-") || $0.hasPrefix("preview-") }.map { String($0.split(separator: "-").last!) + (folder.isEmpty ? "" : " preview") }
        }.sorted()
    }

    private func megabytes(_ engine: TelegramEngine) throws -> Int {
        try FileManager.default.subpathsOfDirectory(atPath: engine.resources.mediaBasePath).reduce(0) { sum, path in
            let attributes = try FileManager.default.attributesOfItem(atPath: engine.resources.mediaBasePath + "/" + path)
            return attributes[.type] as? FileAttributeType == .typeRegular ? sum + ((attributes[.size] as? NSNumber)?.intValue ?? 0) : sum
        } >> 20
    }

    private func wait(_ engine: TelegramEngine, for expected: [String]) throws {
        let end = Date().addingTimeInterval(40)
        while try files(engine) != expected, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(try files(engine), expected)
    }

    private func entries(_ key: EngineRawValueBoxKey, after changes: (TelegramEngine) -> [Signal<Void, NoError>]) throws -> [EnginePreferencesEntry?] {
        let engine = TelegramEngine(account: try OfflineAccount.open(at: folder.path).account), saved = expectation(description: "Settings saved")
        let read = engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key))
        var entries: [EnginePreferencesEntry?] = []
        _ = (changes(engine).reduce(read |> map { [$0] }) { all, next in all |> mapToSignal { seen in next |> mapToSignal { read } |> map { seen + [$0] } } } |> deliverOnMainQueue).start(next: { entries = $0 }, completed: { saved.fulfill() })
        wait(for: [saved], timeout: 10)
        return entries
    }

    func testAnAutoplaySettingIsKeptWithTheOthers() throws {
        let entries = try entries(ApplicationSpecificPreferencesKeys.autoplayMedia) { engine in [updateAutoplayMediaSettingsInteractively(engine: engine) { $0.with(\.gifs, false) }, updateAutoplayMediaSettingsInteractively(engine: engine) { $0.with(\.videos, false) }] }
        XCTAssertEqual(try XCTUnwrap(entries.last), EnginePreferencesEntry(AutoplayMediaPreferences.defaultSettings.with(\.gifs, false).with(\.videos, false)))
    }

    func testADownloadSettingStartsWithItsDefaultAndIsKeptWithTheOthers() throws {
        let entries = try entries(ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings) { engine in [updateMediaDownloadSettingsInteractively(engine: engine, { $0 }), updateMediaDownloadSettingsInteractively(engine: engine, { $0.with(\.automaticDownload, false) }), updateMediaDownloadSettingsInteractively(engine: engine, { $0.with(\.downloadFolder, "/Files") }), updateAutoplayMediaSettingsInteractively(engine: engine) { $0.with(\.gifs, false) }] }
        let first = AutomaticMediaDownloadSettings.defaultSettings.with(\.automaticDownload, false), second = first.with(\.downloadFolder, "/Files")
        XCTAssertEqual(entries, [nil, EnginePreferencesEntry(AutomaticMediaDownloadSettings.defaultSettings), EnginePreferencesEntry(first), EnginePreferencesEntry(second), EnginePreferencesEntry(second)])
        XCTAssertNotEqual(try XCTUnwrap(entries.last), EnginePreferencesEntry(AutomaticMediaDownloadSettings.defaultSettings.with(\.downloadFolder, "/Files")))
    }

    func testTheMediaFoldersFollowTheSettingWhileTheAppRuns() throws {
        let first = try media("first"), second = try media("second"), closed = try media("closed"), all = try files(closed)
        let enforcement = DisposableSet()
        for mediaBox in [first, second] { enforcement.add(enforce(mediaBox)) }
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
        let last = enforce(closed)
        defer { last.dispose() }
        try wait(closed, for: [])
        XCTAssertEqual(try files(first).count, 6)
    }
}
