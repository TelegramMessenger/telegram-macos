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
        UserDefaults.standard.synchronize()
        XCTAssertNil(UserDefaults.standard.string(forKey: key))
        XCTAssertEqual(try XCTUnwrap(SavedDefaults(suiteName: nil)).string(forKey: key), "kept")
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
        UserDefaults.standard.synchronize()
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
