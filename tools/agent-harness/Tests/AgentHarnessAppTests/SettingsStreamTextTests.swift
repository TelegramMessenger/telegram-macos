import XCTest
@testable import AgentHarnessApp

@MainActor
final class SettingsStreamTextTests: XCTestCase {
    func testNumbersThatChangeAreTicks() {
        XCTAssertTrue(SettingsStreamText.ticks("43.0 MB of 214.9 MB", "51.2 MB of 214.9 MB"))
        XCTAssertTrue(SettingsStreamText.ticks("Download the computer · 1.21 GB of 6.50 GB · 12.4 MB/s", "Download the computer · 1.38 GB of 6.50 GB · 12.9 MB/s"))
        XCTAssertTrue(SettingsStreamText.ticks("Installing · 42% · about 5 min", "Installing · 43% · about 4 min"))
        XCTAssertTrue(SettingsStreamText.ticks("9 MB", "10 MB"))
        XCTAssertTrue(SettingsStreamText.ticks("0:59", "1:00"))
    }

    func testWordingChangesAreNotTicks() {
        XCTAssertFalse(SettingsStreamText.ticks("43.0 MB", "43.0 MB"))
        XCTAssertFalse(SettingsStreamText.ticks("", ""))
        XCTAssertFalse(SettingsStreamText.ticks("Downloading", "Unpacking"))
        XCTAssertFalse(SettingsStreamText.ticks("12.4 MB/s", "980 KB/s"))
        XCTAssertFalse(SettingsStreamText.ticks("Downloading", "Downloading 5%"))
        XCTAssertFalse(SettingsStreamText.ticks("about 5 min", "5 min"))
    }

    func testTheRevealStartsAtTheFirstChangedWord() {
        XCTAssertEqual(SettingsStreamText.entry("Installing dependencies", "Installing the agent"), 11)
        XCTAssertEqual(SettingsStreamText.entry("Installing", "Installing the agent"), 10)
        XCTAssertEqual(SettingsStreamText.entry("Downloading", "Unpacking"), 0)
    }
}
