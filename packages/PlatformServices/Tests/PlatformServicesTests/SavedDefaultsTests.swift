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
}
#endif
