import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import CRT
#endif

private final class FakeTimeZoneSource: WindowsTimeZoneSource {
    var keyName: String?
    var secondsFromGMT: Int?
    var ignoresDaylightTime = false
    var changes: [(FakeTimeZoneSource) -> Void] = []

    init(_ keyName: String?, _ secondsFromGMT: Int?) {
        self.keyName = keyName
        self.secondsFromGMT = secondsFromGMT
    }

    func waitForChange() -> Bool {
        guard !changes.isEmpty else { return false }
        changes.removeFirst()(self)
        return true
    }
}

final class WindowsTimeZoneTests: XCTestCase {
    func testNoZoneOfWindowsHasAnameThatStopsAFormatter() throws {
        for (key, identifier) in WindowsTimeZoneNames.identifiers {
            let zone = try XCTUnwrap(WindowsTimeZone.zone(keyName: key, secondsFromGMT: nil, ignoresDaylightTime: false), key)
            XCTAssertNil(FoundationTimeZone.replacements[zone.identifier], key)
            XCTAssertEqual(zone.identifier, FoundationTimeZone.usableIdentifier(identifier), key)
        }
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "UTC", secondsFromGMT: 0, ignoresDaylightTime: false)?.identifier, "GMT")
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "India Standard Time", secondsFromGMT: 19_800, ignoresDaylightTime: false)?.identifier, "Asia/Calcutta")
    }

    #if os(Windows)
    /// What LoomDesktop does at its start (`SystemTimeZone.use`) for the "UTC" zone of Windows, and what `TelegramDesktop` repairs after it.
    func testTheZoneThatTheHostTookFromTheSystemIsRepaired() throws {
        let before = TimeZone.current.identifier
        func use(_ name: String) {
            _ = _putenv_s("TZ", name)
            NSTimeZone.resetSystemTimeZone()
            _ = TimeZone.current
            _ = _putenv_s("TZ", "")
        }
        defer { use(before) }
        use("Etc/UTC")
        XCTAssertEqual(TimeZone.current.identifier, "Etc/UTC")
        XCTAssertTrue(WindowsTimeZone.repairCurrent())
        XCTAssertEqual(TimeZone.current.identifier, "GMT")
        XCTAssertFalse(WindowsTimeZone.repairCurrent())
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.timeZone = NSTimeZone.local
        XCTAssertFalse(formatter.string(from: Date(timeIntervalSince1970: 1_800_000_000)).isEmpty)
        use("Europe/Berlin")
        XCTAssertFalse(WindowsTimeZone.repairCurrent())
        XCTAssertEqual(TimeZone.current.identifier, "Europe/Berlin")
    }
    #endif

    func testEveryNameOfWindowsIsAKnownZone() {
        XCTAssertEqual(WindowsTimeZoneNames.identifiers.count, 139)
        for (key, identifier) in WindowsTimeZoneNames.identifiers {
            XCTAssertNotNil(TimeZone(identifier: identifier), key)
        }
    }

    func testNamesKeepTheirDaylightRules() throws {
        let winter = Date(timeIntervalSince1970: 1_768_478_400), summer = Date(timeIntervalSince1970: 1_784_116_800)
        let berlin = try XCTUnwrap(WindowsTimeZone.zone(keyName: "W. Europe Standard Time", secondsFromGMT: 3600, ignoresDaylightTime: false, at: winter))
        XCTAssertEqual(berlin.secondsFromGMT(for: winter), 3600)
        XCTAssertEqual(berlin.secondsFromGMT(for: summer), 7200)
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "Russian Standard Time", secondsFromGMT: nil, ignoresDaylightTime: false)?.identifier, "Europe/Moscow")
    }

    func testUnknownNamesAndZonesWithoutDaylightTimeUseTheOffsetOfWindows() {
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "A New Standard Time", secondsFromGMT: 20_700, ignoresDaylightTime: false)?.secondsFromGMT(), 20_700)
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "RTZ 2 (зима)", secondsFromGMT: 10_800, ignoresDaylightTime: false)?.secondsFromGMT(), 10_800)
        let fixed = WindowsTimeZone.zone(keyName: "W. Europe Standard Time", secondsFromGMT: 3600, ignoresDaylightTime: true)
        XCTAssertEqual(fixed?.secondsFromGMT(for: Date(timeIntervalSince1970: 1_784_116_800)), 3600)
        XCTAssertEqual(WindowsTimeZone.zone(keyName: "Russian Standard Time", secondsFromGMT: 14_400, ignoresDaylightTime: false)?.secondsFromGMT(), 14_400)
        XCTAssertNil(WindowsTimeZone.zone(keyName: nil, secondsFromGMT: nil, ignoresDaylightTime: false))
    }

    func testOnlyARealChangeIsReported() {
        let source = FakeTimeZoneSource("Russian Standard Time", 10_800)
        var zone = TimeZone(identifier: "GMT")!, reports = 0
        let subject = WindowsTimeZone(source: source, current: { zone }, apply: { zone = $0 }, changed: { reports += 1 })
        XCTAssertTrue(subject.refresh())
        XCTAssertEqual(zone.identifier, "Europe/Moscow")
        source.changes = [{ _ in }, { ($0.keyName, $0.secondsFromGMT) = ("Tokyo Standard Time", 32_400) }, { _ in }]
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
