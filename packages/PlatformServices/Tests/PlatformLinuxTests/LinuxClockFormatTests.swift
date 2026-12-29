#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxClockFormatTests: XCTestCase {
    private lazy var root = temporaryFolder("clock-")

    override func tearDown() {
        SystemLanguage.refresh()
        super.tearDown()
    }

    private func clock(_ desktop: String, _ locale: String, value: String) throws -> LinuxClockFormat? {
        try installSettingsFixture(value, in: root)
        return LinuxClockFormat(["XDG_CURRENT_DESKTOP": desktop, "LANG": locale, "PATH": root.path + "/bin:/usr/bin:/bin"], home: root.path)
    }

    private func time() -> String {
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: 15 * 3600 + 45 * 60))
    }

    private func asked() -> String { (try? String(contentsOfFile: root.path + "/asked", encoding: .utf8)) ?? "" }

    func testTheDesktopChoiceWinsOverTheLocaleAndIsFollowed() throws {
        let watched = try XCTUnwrap(clock("ubuntu:GNOME", "en_US.UTF-8", value: "'24h'"))
        XCTAssertEqual(asked(), "get org.gnome.desktop.interface clock-format\n")
        XCTAssertTrue(time().hasPrefix("15:45"), time())
        let changed = expectation(forNotification: NSLocale.currentLocaleDidChangeNotification, object: nil)
        try writeFixture("'12h'\n", to: "value", in: root)
        try writeFixture("changed", to: ".config/dconf/user", in: root)
        wait(for: [changed], timeout: 10)
        XCTAssertTrue(time().hasPrefix("3:45"), time())
        withExtendedLifetime(watched) {}
    }

    func testCinnamonKeepsItsChoiceAsAYesOrNo() throws {
        let watched = try XCTUnwrap(clock("X-Cinnamon", "de_DE.UTF-8", value: "false"))
        XCTAssertEqual(asked(), "get org.cinnamon.desktop.interface clock-use-24h\n")
        XCTAssertTrue(time().hasPrefix("3:45"), time())
        withExtendedLifetime(watched) {}
    }

    func testOtherDesktopsKeepTheLocale() throws {
        XCTAssertNil(try clock("KDE", "en_US.UTF-8", value: "'24h'"))
        XCTAssertEqual(asked(), "")
    }
}
#endif
