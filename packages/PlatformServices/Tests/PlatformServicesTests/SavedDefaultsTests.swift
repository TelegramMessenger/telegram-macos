import Foundation
@testable import PlatformServices
import XCTest
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

final class SavedDefaultsTests: XCTestCase {
    private let key = "SavedDefaultsTests." + UUID().uuidString

    override func tearDown() { UserDefaults.settings.removeObject(forKey: key) }

    private func announced(_ change: () -> Void) -> [Bool] {
        var threads: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { _ in threads.append(Thread.isMainThread) }
        defer { NotificationCenter.default.removeObserver(observer) }
        change()
        return threads
    }

    func testEveryChangeIsAnnouncedOnceOnItsOwnThread() {
        let settings = UserDefaults.settings
        for value: Any? in [true, 4, 4, 1.5, "text", Data([1]), nil] {
            XCTAssertEqual(announced { settings.set(value, forKey: key) }, [true])
        }
        XCTAssertEqual(announced { settings.set(7, forKey: key) }, [true])
        XCTAssertEqual(announced { settings.set(Float(0.5), forKey: key) }, [true])
        XCTAssertEqual(announced { settings.set(false, forKey: key) }, [true])
        XCTAssertEqual(announced { settings.removeObject(forKey: key) }, [true])
        XCTAssertEqual(announced { settings.removeObject(forKey: key) }, [true])
        XCTAssertEqual(announced {
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread { [key] in settings.set(1, forKey: key); done.signal() }
            done.wait()
        }, [false])
    }

    func testEveryReadSeesTheArgumentsOfTheStandardDefaults() {
        let settings = UserDefaults.settings, standard = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = standard.volatileDomain(forName: domain)
        defer { standard.setVolatileDomain(original, forName: domain) }
        let values: [String: Any] = [".int": 2, ".text": "text", ".list": ["a"], ".data": Data([1]), ".table": ["a": 1]]
        standard.setVolatileDomain(original.merging(values.map { (key + $0.key, $0.value) }) { $1 }, forName: domain)
        XCTAssertEqual(settings.integer(forKey: key + ".int"), 2)
        XCTAssertEqual(settings.double(forKey: key + ".int"), 2)
        XCTAssertEqual(settings.float(forKey: key + ".int"), 2)
        XCTAssertTrue(settings.bool(forKey: key + ".int"))
        XCTAssertEqual(settings.string(forKey: key + ".text"), "text")
        XCTAssertEqual(settings.stringArray(forKey: key + ".list"), ["a"])
        XCTAssertEqual(settings.array(forKey: key + ".list") as? [String], ["a"])
        XCTAssertEqual(settings.data(forKey: key + ".data"), Data([1]))
        XCTAssertEqual(settings.dictionary(forKey: key + ".table") as? [String: Int], ["a": 1])
    }

    func testTheOrderOfArgumentsValuesSuitesAndRegisteredDefaultsStays() throws {
        let settings = UserDefaults.settings, standard = UserDefaults.standard, name = key + ".suite"
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { standard.removeSuite(named: name); suite.removePersistentDomain(forName: name) }
        standard.register(defaults: [key: "registered"])
        XCTAssertEqual(settings.string(forKey: key), "registered")
        XCTAssertEqual(settings.dictionaryRepresentation()[key] as? String, "registered")
        suite.set("suite", forKey: key)
        standard.addSuite(named: name)
        XCTAssertEqual(settings.string(forKey: key), "suite")
        standard.set("standard", forKey: key)
        XCTAssertEqual(settings.string(forKey: key), "standard")
        XCTAssertEqual(settings.dictionaryRepresentation()[key] as? String, "standard")
        settings.set("settings", forKey: key)
        XCTAssertEqual(standard.string(forKey: key), "settings")
        let domain = UserDefaults.argumentDomain, arguments = standard.volatileDomain(forName: domain)
        defer { standard.setVolatileDomain(arguments, forName: domain) }
        standard.setVolatileDomain(arguments.merging([key: "argument"]) { $1 }, forName: domain)
        XCTAssertEqual(settings.string(forKey: key), "argument")
        settings.set("below", forKey: key)
        XCTAssertEqual(settings.string(forKey: key), "argument")
    }

    func testAListenerSeesTheNewValueAndMayWriteAnother() {
        let settings = UserDefaults.settings, second = key + ".second"
        defer { settings.removeObject(forKey: second) }
        var seen: [Int] = []
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { [key] _ in
            seen.append(UserDefaults.standard.integer(forKey: key))
            if UserDefaults.standard.object(forKey: second) == nil { settings.set(1, forKey: second) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        settings.set(3, forKey: key)
        XCTAssertEqual(seen, [3, 3])
    }
}

extension SavedDefaultsTests {
    private final class CountedDefaults: SavedDefaults {
        private let counts = NSLock()
        private var dates: [Date] = []
        var saves: [Date] { counts.withLock { dates } }

        override func save() {
            counts.withLock { dates.append(Date()) }
            super.save()
        }
    }

    func testEveryChangeAndSynchronizeLeadToOneSave() throws {
        let settings = try XCTUnwrap(CountedDefaults(suiteName: nil))
        let steps: [() -> Void] = [
            { [key] in settings.set("text", forKey: key) },
            { [key] in settings.set(1, forKey: key) },
            { [key] in settings.removeObject(forKey: key) },
            { _ = settings.synchronize() },
        ]
        for (index, step) in steps.enumerated() {
            step()
            let deadline = Date(timeIntervalSinceNow: 10)
            while settings.saves.count == index, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
            Thread.sleep(forTimeInterval: SavedDefaults.delay * 2)
            XCTAssertEqual(settings.saves.count, index + 1)
        }
    }

    func testAMovingSliderIsSavedAFewTimesASecond() throws {
        let settings = try XCTUnwrap(CountedDefaults(suiteName: nil)), start = Date()
        for value in 0 ..< 60 {
            settings.set(value, forKey: key)
            _ = settings.synchronize()
            Thread.sleep(forTimeInterval: 1.0 / 60)
        }
        let duration = Date().timeIntervalSince(start)
        Thread.sleep(forTimeInterval: SavedDefaults.delay * 3)
        let saves = settings.saves
        XCTAssertGreaterThan(saves.count, 1)
        XCTAssertLessThanOrEqual(Double(saves.count), duration / SavedDefaults.delay + 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(saves.first).timeIntervalSince(start), SavedDefaults.delay * 0.9)
        XCTAssertEqual(settings.integer(forKey: key), 59)
    }

    #if !canImport(Darwin)
    func testAnIncompleteSettingsFileIsRepairedBeforeTheFirstRead() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp)
        defer {
            settings.removeObject(forKey: key)
            settings.save()
        }
        Thread.sleep(forTimeInterval: SavedDefaults.delay * 2)
        UserDefaults.standard.set("kept", forKey: key)
        settings.save()
        settings.save()
        try Data(contentsOf: copy.file).prefix(60).write(to: copy.file)
        if copy.usesFoundation { UserDefaults.standard.synchronize() } else { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertNil(UserDefaults.standard.string(forKey: key))
        XCTAssertEqual(try XCTUnwrap(SavedDefaults(suiteName: nil)).string(forKey: key), "kept")
    }

    private func withoutFileOfFoundation(_ names: [String], _ body: (_ copy: SettingsCopy, _ start: () throws -> SavedDefaults) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func forget() { names.forEach { UserDefaults.standard.removeObject(forKey: key + $0) } }
        defer { forget() }
        let copy = SettingsCopy(of: folder.appendingPathComponent("telegram.plist"))
        XCTAssertTrue(copy.save { true })
        try body(copy) {
            forget()
            return try XCTUnwrap(SavedDefaults(suiteName: nil, copy: copy))
        }
    }

    func testEverySettingIsKeptWhenFoundationCannotWriteItsFile() throws {
        let values: [String: Any] = [".flag": true, ".number": 7, ".size": 1.5, ".text": "text", ".data": Data([1]), ".list": ["a", "b"], ".table": ["a": 1]]
        try withoutFileOfFoundation(Array(values.keys)) { _, start in
            let first = try start()
            for (name, value) in values { UserDefaults.standard.set(value, forKey: key + name) }
            first.save()
            for _ in 0 ..< 2 {
                let next = try start()
                XCTAssertTrue(next.bool(forKey: key + ".flag"))
                XCTAssertEqual(next.integer(forKey: key + ".number"), 7)
                XCTAssertEqual(next.double(forKey: key + ".size"), 1.5)
                XCTAssertEqual(next.string(forKey: key + ".text"), "text")
                XCTAssertEqual(next.data(forKey: key + ".data"), Data([1]))
                XCTAssertEqual(next.stringArray(forKey: key + ".list"), ["a", "b"])
                XCTAssertEqual(UserDefaults.standard.dictionary(forKey: key + ".table") as? [String: Int], ["a": 1])
                next.save()
            }
        }
    }

    func testAChangedAndARemovedSettingStayThatWayWithoutTheFileOfFoundation() throws {
        try withoutFileOfFoundation(["", ".removed"]) { copy, start in
            let settings = try start()
            for name in ["", ".removed"] { UserDefaults.standard.set("old", forKey: key + name) }
            settings.save()
            UserDefaults.standard.set("new", forKey: key)
            UserDefaults.standard.removeObject(forKey: key + ".removed")
            settings.save()
            XCTAssertNil(try copy.values()[key + ".removed"])
            let next = try start()
            XCTAssertEqual(next.string(forKey: key), "new")
            XCTAssertNil(next.string(forKey: key + ".removed"))
        }
    }

    func testAValueThatFoundationKnowsIsNewerThanTheFile() throws {
        try withoutFileOfFoundation(["", ".second"]) { copy, _ in
            XCTAssertTrue(copy.write([key: "file", key + ".second": "file"]))
            UserDefaults.standard.set("known", forKey: key)
            let settings = try XCTUnwrap(SavedDefaults(suiteName: nil, copy: copy))
            XCTAssertEqual(["", ".second"].map { settings.string(forKey: key + $0) }, ["known", "file"])
            settings.save()
            XCTAssertEqual(try copy.values()[key] as? String, "known")
        }
    }

    func testASaveKeepsAnotherWritersChangesAndDeletions() throws {
        try withoutFileOfFoundation(["", ".gone", ".new", ".mine"]) { copy, start in
            XCTAssertTrue(copy.write([key: "old", key + ".gone": 1]))
            let settings = try start()
            XCTAssertTrue(copy.write([key: "updated", key + ".new": 2]))
            UserDefaults.standard.set(3, forKey: key + ".mine")
            settings.save()
            settings.save()
            let next = try start()
            XCTAssertEqual(next.string(forKey: key), "updated")
            XCTAssertNil(next.object(forKey: key + ".gone"))
            XCTAssertEqual(next.integer(forKey: key + ".new"), 2)
            XCTAssertEqual(next.integer(forKey: key + ".mine"), 3)
        }
    }

    func testAnExistingDomainMovesOnceAndNeverIncludesOtherSuites() throws {
        let name = key + ".suite", suite = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removeSuite(named: name); suite.removePersistentDomain(forName: name) }
        suite.set(7, forKey: key + ".outside")
        UserDefaults.standard.addSuite(named: name)
        try withoutFileOfFoundation([""]) { copy, start in
            UserDefaults.standard.set(["one"], forKey: key)
            let settings = try XCTUnwrap(SavedDefaults(suiteName: nil, copy: copy))
            settings.save()
            XCTAssertNil(try copy.values()[key + ".outside"])
            XCTAssertEqual(try start().stringArray(forKey: key), ["one"])
        }
    }

    func testARemovalBeforeMigrationWinsOverTheOlderProfile() throws {
        try withoutFileOfFoundation(["", ".gone"]) { copy, start in
            let old = copy.file.deletingLastPathComponent().appendingPathComponent("prior.plist")
            XCTAssertTrue(copy.write([key: "before", key + ".gone": 1]))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: copy.file.path)
            try PropertyListSerialization.data(fromPropertyList: [key: "after"], format: .xml, options: 0).write(to: old)
            UserDefaults.standard.set("after", forKey: key)
            let moved = SettingsCopy(of: copy.file, foundationFile: old)
            let settings = try XCTUnwrap(SavedDefaults(suiteName: nil, copy: moved))
            XCTAssertNil(settings.object(forKey: key + ".gone"))
            settings.save()
            let next = try start()
            XCTAssertEqual(next.string(forKey: key), "after")
            XCTAssertNil(next.object(forKey: key + ".gone"))

            UserDefaults.standard.removeObject(forKey: key)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: copy.file.path)
            try Data().write(to: old)
            XCTAssertFalse(moved.prefersLegacyFile(for: [:]))
            try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .xml, options: 0).write(to: old)
            XCTAssertTrue(moved.prefersLegacyFile(for: [:]))
            let cleared = try XCTUnwrap(SavedDefaults(suiteName: nil, copy: moved))
            XCTAssertNil(cleared.object(forKey: key))
            cleared.save()
            XCTAssertNil(try moved.values()[key])
        }
    }

    func testAnOldFileCannotBringBackTheLastRemovedSetting() throws {
        try withoutFileOfFoundation([""]) { copy, _ in
            let old = copy.file.deletingLastPathComponent().appendingPathComponent("préférences.plist")
            let moved = SettingsCopy(of: copy.file, foundationFile: old)
            try PropertyListSerialization.data(fromPropertyList: [key: "old"], format: .xml, options: 0).write(to: old)
            func start() throws -> SavedDefaults {
                UserDefaults.standard.set("old", forKey: key)
                return try XCTUnwrap(SavedDefaults(suiteName: nil, copy: moved))
            }
            let first = try start()
            first.save()
            XCTAssertEqual(try moved.values()[key] as? String, "old")
            UserDefaults.standard.set("new", forKey: key)
            first.save()
            let next = try start()
            XCTAssertEqual(next.string(forKey: key), "new")
            UserDefaults.standard.removeObject(forKey: key)
            next.save()
            XCTAssertNil(try start().object(forKey: key))
        }
    }

    func testSettingsThatCannotBeReadAtTheStartAreNotLost() throws {
        try withoutFileOfFoundation(["", ".second", ".removed"]) { copy, start in
            XCTAssertTrue(copy.write([key: "kept", key + ".removed": 1]))
            let aside = copy.file.appendingPathExtension("aside")
            try FileManager.default.moveItem(at: copy.file, to: aside)
            try FileManager.default.createDirectory(at: copy.file, withIntermediateDirectories: false)
            let settings = try start()
            XCTAssertNil(settings.string(forKey: key))
            settings.removeObject(forKey: key + ".removed")
            UserDefaults.standard.set("new", forKey: key + ".second")
            settings.save()
            try FileManager.default.removeItem(at: copy.file)
            try FileManager.default.moveItem(at: aside, to: copy.file)
            settings.save()
            XCTAssertNil(try copy.values()[key + ".removed"])
            XCTAssertEqual(["", ".second"].map { settings.string(forKey: key + $0) }, ["kept", "new"])
            XCTAssertEqual(["", ".second"].map { try? copy.values()[key + $0] as? String }, ["kept", "new"])
        }
    }

    func testArgumentsAndRegisteredDefaultsNeverReachTheFileAndHideNoSavedValue() throws {
        let standard = UserDefaults.standard, domain = UserDefaults.argumentDomain, names = ["", ".registered"]
        let arguments = standard.volatileDomain(forName: domain)
        defer {
            standard.removeVolatileDomain(forName: domain)
            standard.setVolatileDomain(arguments, forName: domain)
        }
        standard.setVolatileDomain([key: "argument"], forName: domain)
        standard.register(defaults: [key + ".registered": "registered"])
        try withoutFileOfFoundation(names) { copy, start in
            try start().save()
            XCTAssertTrue(try names.allSatisfy { try copy.values()[key + $0] == nil })
            XCTAssertTrue(copy.write([key: "file", key + ".registered": "file"]))
            let settings = try start()
            settings.save()
            XCTAssertEqual(names.map { try? copy.values()[key + $0] as? String }, ["file", "file"])
            XCTAssertEqual(names.map { settings.string(forKey: key + $0) }, ["argument", "file"])
        }
    }

    func testAFileOfFoundationWithTheSameValuesIsNotWrittenAgain() throws {
        try withoutFileOfFoundation([]) { copy, _ in
            let name = copy.file.deletingPathExtension().displayPath, time = Date(timeIntervalSince1970: 1_000_000)
            let foundation = try XCTUnwrap(UserDefaults(suiteName: name))
            foundation.set([Float(0.1), 1.5, true, 7, Date(timeIntervalSince1970: 5), Data([1]), ["b": 1, "a": 2]] as [Any], forKey: key)
            let values = try XCTUnwrap(foundation.persistentDomain(forName: name))
            foundation.synchronize()
            for values in try [values, copy.values()] {
                try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: copy.file.path)
                XCTAssertTrue(copy.write(values))
                XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copy.file.path)[.modificationDate] as? Date, time)
            }
            XCTAssertEqual(try copy.values().count, 1)
        }
    }
    #endif

    #if os(Windows)
    func testAHeldFileKeepsEveryValueAndIsSavedLater() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp), second = key + ".second"
        defer {
            [key, second].forEach(settings.removeObject)
            settings.save()
        }
        settings.set("old", forKey: key)
        settings.save()
        try release(hold(copy.file, sharing: FILE_SHARE_WRITE | FILE_SHARE_DELETE), after: 3)
        settings.set("new", forKey: second)
        settings.save()
        XCTAssertEqual([key, second].map(settings.string), ["old", "new"])
        while (try? Data(contentsOf: copy.file)) == nil { Thread.sleep(forTimeInterval: 0.05) }
        settings.save()
        UserDefaults.standard.synchronize()
        XCTAssertEqual([key, second].map(settings.string), ["old", "new"])
    }

    func testTheSettingsOfAFileHeldAtTheStartAreSeen() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp)
        defer {
            settings.removeObject(forKey: key)
            settings.save()
        }
        settings.set("kept", forKey: key)
        settings.save()
        Thread.sleep(forTimeInterval: SavedDefaults.delay * 2)
        try release(hold(copy.file), after: 0.5)
        if copy.usesFoundation { UserDefaults.standard.synchronize() } else { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertNil(UserDefaults.standard.string(forKey: key))
        XCTAssertEqual(try XCTUnwrap(SavedDefaults(suiteName: nil)).string(forKey: key), "kept")
    }
    #endif

    #if canImport(Glibc)
    func testASaveThatFailsKeepsTheFileAndIsRepeated() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp)
        let large = key + ".large"
        defer {
            [key, large].forEach(settings.removeObject)
            settings.save()
        }
        settings.set("old", forKey: key)
        settings.save()
        let before = try Data(contentsOf: copy.file), text = String(repeating: "x", count: 20000)
        try withFileSizeLimit(before.count + 100) {
            settings.set(text, forKey: large)
            settings.save()
            XCTAssertEqual(try Data(contentsOf: copy.file), before)
            XCTAssertEqual(settings.string(forKey: large), text)
        }
        settings.save()
        UserDefaults.standard.synchronize()
        XCTAssertEqual(settings.string(forKey: key), "old")
        XCTAssertEqual(settings.string(forKey: large), text)
        XCTAssertGreaterThan(try Data(contentsOf: copy.file).count, text.count)
    }

    func testAChangeDoesNotWaitForTheRetryOfAFailedSave() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp)
        settings.retryDelay = 60
        let large = key + ".large", text = String(repeating: "x", count: 20000)
        defer {
            [key, large].forEach(settings.removeObject)
            settings.save()
        }
        settings.set("old", forKey: key)
        settings.save()
        try withFileSizeLimit(Data(contentsOf: copy.file).count + 100) {
            settings.set(text, forKey: large)
            Thread.sleep(forTimeInterval: SavedDefaults.delay * 2)
        }
        settings.set("new", forKey: key)
        let end = Date(timeIntervalSinceNow: 5)
        while try Data(contentsOf: copy.file).count < text.count, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        let stored = try PropertyListSerialization.propertyList(from: Data(contentsOf: copy.file), options: [], format: nil) as? [String: Any]
        XCTAssertEqual(stored?[key] as? String, "new")
        XCTAssertEqual(stored?[large] as? String, text)
    }

    func testASaveThatFailsIsTriedAgainWithoutANewChange() throws {
        let settings = try XCTUnwrap(SavedDefaults(suiteName: nil)), copy = try XCTUnwrap(SettingsCopy.ofThisApp)
        settings.retryDelay = 0.3
        let large = key + ".large", text = String(repeating: "x", count: 20000)
        defer {
            [key, large].forEach(settings.removeObject)
            settings.save()
        }
        settings.set("old", forKey: key)
        settings.save()
        try withFileSizeLimit(Data(contentsOf: copy.file).count + 100) {
            settings.set(text, forKey: large)
            Thread.sleep(forTimeInterval: SavedDefaults.delay * 2)
        }
        let end = Date(timeIntervalSinceNow: 10)
        while try Data(contentsOf: copy.file).count < text.count, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertGreaterThan(try Data(contentsOf: copy.file).count, text.count)
    }

    private static let childFolder = "SAVED_DEFAULTS_TEST_FOLDER"

    func testTheChildThatExitsAtOnce() {
        guard ProcessInfo.processInfo.environment[Self.childFolder] != nil else { return }
        UserDefaults.settings.set("last", forKey: "last")
        exit(0)
    }

    func testAChangeRightBeforeTheExitIsSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["PlatformServicesTests.SavedDefaultsTests/testTheChildThatExitsAtOnce"]
        child.environment = ProcessInfo.processInfo.environment.merging([Self.childFolder: folder.path, "XDG_CONFIG_HOME": folder.path]) { $1 }
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        let end = Date(timeIntervalSinceNow: 30)
        while child.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        if child.isRunning {
            child.terminate()
            return XCTFail("still running")
        }
        XCTAssertEqual(child.terminationStatus, 0)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "plist" })
        XCTAssertEqual((try PropertyListSerialization.propertyList(from: Data(contentsOf: file), options: [], format: nil) as? [String: Any])?["last"] as? String, "last")
    }
    #endif
}
