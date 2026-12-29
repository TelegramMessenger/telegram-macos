import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import CRT
import WinSDK
#endif

private final class FakeTimeZoneSource: WindowsTimeZoneSource {
    var identifier: String?, secondsFromGMT: Int?
    var ignoresDaylightTime = false
    var changes: [(FakeTimeZoneSource) -> Void] = []

    init(_ name: String?, _ offset: Int?) { (identifier, secondsFromGMT) = (name, offset) }

    func waitForChange() -> Bool {
        guard !changes.isEmpty else { return false }
        changes.removeFirst()(self)
        return true
    }
}

final class WindowsTimeZoneTests: XCTestCase {
    func testNoZoneOfWindowsHasANameThatStopsAFormatter() throws {
        #if os(Windows)
        for identifier in names.compactMap(WindowsTimeZone.identifier) {
            let zone = try XCTUnwrap(WindowsTimeZone.zone(identifier: identifier, secondsFromGMT: nil, ignoresDaylightTime: false), identifier)
            XCTAssertNil(FoundationTimeZone.replacements[zone.identifier], identifier)
            XCTAssertEqual(zone.identifier, FoundationTimeZone.usableIdentifier(identifier))
        }
        #endif
        XCTAssertEqual(WindowsTimeZone.zone(identifier: "Etc/UTC", secondsFromGMT: 0, ignoresDaylightTime: false)?.identifier, "GMT")
        XCTAssertEqual(WindowsTimeZone.zone(identifier: "Asia/Kolkata", secondsFromGMT: 19_800, ignoresDaylightTime: false)?.identifier, "Asia/Calcutta")
    }

    #if os(Windows)
    private var names: [[UInt16]] {
        var zone = DYNAMIC_TIME_ZONE_INFORMATION(), names: [[UInt16]] = []
        while EnumDynamicTimeZoneInformation(DWORD(names.count), &zone) == ERROR_SUCCESS {
            names.append(Mirror(reflecting: zone.TimeZoneKeyName).children.compactMap { $0.value as? UInt16 })
        }
        return names
    }

    func testTheZonesOfWindowsHaveKnownNames() {
        for (name, identifier) in [("W. Europe Standard Time", "Europe/Berlin"), ("Eastern Standard Time", "America/New_York"), ("Russian Standard Time", "Europe/Moscow"), ("UTC", "Etc/UTC"), ("RTZ 2 (зима)", nil)] {
            XCTAssertEqual(WindowsTimeZone.identifier(of: Array(name.utf16) + [0]), identifier, name)
        }
        XCTAssertGreaterThan(names.compactMap(WindowsTimeZone.identifier).filter { TimeZone(identifier: $0) != nil }.count, 100)
    }

    func testSeveralValuesOfTheRegionInARowAreOneChange() {
        var changes = 0
        let report = WindowsRegion.settled { changes += 1 }
        for _ in 0 ..< 10 { report() }
        let end = Date(timeIntervalSinceNow: 10)
        while changes == 0, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(changes, 1)
    }

    func testTheZoneThatTheHostTookFromTheSystemIsRepaired() throws {
        let before = TimeZone.current.identifier, shown = NSTimeZone.default, instant = Date(timeIntervalSince1970: 1_800_000_000)
        func use(_ name: String) {
            _ = _putenv_s("TZ", name)
            NSTimeZone.resetSystemTimeZone()
            _ = TimeZone.current
            _ = _putenv_s("TZ", "")
        }
        defer { NSTimeZone.default = shown; use(before) }
        for (name, usable, clock, repaired) in [("Etc/UTC", "GMT", "08:00", true), ("Asia/Kolkata", "Asia/Calcutta", "13:30", true),
                                              ("GMT", "Asia/Calcutta", "13:30", false), ("Europe/Berlin", "Europe/Berlin", "09:00", false)] {
            use(name)
            XCTAssertEqual(TimeZone.current.identifier, name)
            XCTAssertEqual(WindowsTimeZone.repairCurrent(), repaired)
            XCTAssertFalse(WindowsTimeZone.repairCurrent())
            XCTAssertEqual([TimeZone.current.identifier, NSTimeZone.default.identifier], [usable, usable])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "HH:mm"
            XCTAssertEqual(formatter.string(from: instant), clock)
            formatter.timeStyle = .short
            formatter.timeZone = NSTimeZone.local
            XCTAssertFalse(formatter.string(from: instant).isEmpty)
        }
    }
    #endif

    func testNamesKeepTheirDaylightRules() throws {
        let winter = Date(timeIntervalSince1970: 1_768_478_400), summer = Date(timeIntervalSince1970: 1_784_116_800)
        let berlin = try XCTUnwrap(WindowsTimeZone.zone(identifier: "Europe/Berlin", secondsFromGMT: 3600, ignoresDaylightTime: false, at: winter))
        XCTAssertEqual(berlin.secondsFromGMT(for: winter), 3600)
        XCTAssertEqual(berlin.secondsFromGMT(for: summer), 7200)
        XCTAssertEqual(WindowsTimeZone.zone(identifier: "Europe/Moscow", secondsFromGMT: nil, ignoresDaylightTime: false)?.identifier, "Europe/Moscow")
    }

    func testUnknownNamesAndZonesWithoutDaylightTimeUseTheOffsetOfWindows() {
        XCTAssertEqual(WindowsTimeZone.zone(identifier: "A/New_Zone", secondsFromGMT: 20_700, ignoresDaylightTime: false)?.secondsFromGMT(), 20_700)
        XCTAssertEqual(WindowsTimeZone.zone(identifier: nil, secondsFromGMT: 10_800, ignoresDaylightTime: false)?.secondsFromGMT(), 10_800)
        let fixed = WindowsTimeZone.zone(identifier: "Europe/Berlin", secondsFromGMT: 3600, ignoresDaylightTime: true)
        XCTAssertEqual(fixed?.secondsFromGMT(for: Date(timeIntervalSince1970: 1_784_116_800)), 3600)
        XCTAssertEqual(WindowsTimeZone.zone(identifier: "Europe/Moscow", secondsFromGMT: 14_400, ignoresDaylightTime: false)?.secondsFromGMT(), 14_400)
        XCTAssertNil(WindowsTimeZone.zone(identifier: nil, secondsFromGMT: nil, ignoresDaylightTime: false))
    }

    func testOnlyARealChangeIsReported() {
        let source = FakeTimeZoneSource("Europe/Moscow", 10_800)
        var zone = TimeZone(identifier: "GMT")!, reports = 0
        let subject = WindowsTimeZone(source: source, current: { zone }, apply: { zone = $0 }, changed: { reports += 1 })
        XCTAssertTrue(subject.refresh())
        XCTAssertEqual(zone.identifier, "Europe/Moscow")
        source.changes = [{ _ in }, { ($0.identifier, $0.secondsFromGMT) = ("Asia/Tokyo", 32_400) }, { _ in }]
        subject.follow()
        XCTAssertEqual(zone.identifier, "Asia/Tokyo")
        XCTAssertEqual(reports, 1)
    }

    #if os(Windows)
    func testFoundationShowsTheClockOfWindows() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["TZ"] != nil)
        WindowsTimeZone.start()
        var stamp = time_t(Date().timeIntervalSince1970), local = tm()
        XCTAssertEqual(localtime_s(&local, &stamp), 0)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(stamp)))
        XCTAssertEqual([parts.hour, parts.minute], [Int(local.tm_hour), Int(local.tm_min)])
        XCTAssertNil(ProcessInfo.processInfo.environment["TZ"])
    }
    #endif
}
