import Foundation
@testable import PlatformServices
import XCTest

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

#if !canImport(Darwin)
extension SavedDefaultsTests {
    private static let step = "SAVED_DEFAULTS_STEP", name = "SAVED_DEFAULTS_KEY"

    private final class CountedDefaults: SavedDefaults {
        private let counts = NSLock()
        private var dates: [Date] = []
        var saves: [Date] { counts.withLock { dates } }

        override func save() {
            counts.withLock { dates.append(Date()) }
            super.save()
        }
    }

    private func start(_ step: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        process.arguments = ["PlatformServicesTests.SavedDefaultsTests/testStepOfAnotherProcess"]
        process.environment = ProcessInfo.processInfo.environment.merging([Self.step: step, Self.name: key]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private func finish(_ step: String) throws -> Int32 {
        let process = try start(step)
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testStepOfAnotherProcess() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let step = environment[Self.step], let key = environment[Self.name] else { return }
        let settings = UserDefaults.settings
        switch step {
        case "return": settings.set("kept", forKey: key)
        case "exit":
            settings.set("kept", forKey: key)
            exit(0)
        case "wait":
            settings.set("kept", forKey: key)
            Thread.sleep(forTimeInterval: 60)
        case "add": settings.set("theirs", forKey: key + ".theirs")
        case "all":
            XCTAssertEqual(["", ".theirs", ".later"].map { settings.string(forKey: key + $0) }, ["mine", "theirs", "later"])
        default: XCTAssertEqual(settings.string(forKey: key), "kept")
        }
    }

    func testAChangeSurvivesEveryEndOfTheApp() throws {
        XCTAssertNotEqual(try finish("read"), 0)
        for step in ["return", "exit"] {
            XCTAssertEqual(try finish(step), 0)
            XCTAssertEqual(try finish("read"), 0, step)
            UserDefaults.standard.synchronize()
            UserDefaults.settings.removeObject(forKey: key)
            UserDefaults.standard.synchronize()
            XCTAssertNotEqual(try finish("read"), 0)
        }
        let process = try start("wait")
        let deadline = Date(timeIntervalSinceNow: 30)
        while try finish("read") != 0, Date() < deadline {}
        process.terminate()
        process.waitUntilExit()
        XCTAssertEqual(try finish("read"), 0)
        UserDefaults.standard.synchronize()
    }

    func testTwoRunningAppsKeepEachOthersValues() throws {
        let settings = UserDefaults.settings
        defer { for end in [".theirs", ".later"] { settings.removeObject(forKey: key + end) } }
        settings.set("mine", forKey: key)
        Thread.sleep(forTimeInterval: SavedDefaults.delay * 3)
        XCTAssertEqual(try finish("add"), 0)
        settings.set("later", forKey: key + ".later")
        Thread.sleep(forTimeInterval: SavedDefaults.delay * 3)
        XCTAssertEqual(try finish("all"), 0)
        UserDefaults.standard.synchronize()
        XCTAssertEqual(settings.string(forKey: key + ".theirs"), "theirs")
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
}
#endif
