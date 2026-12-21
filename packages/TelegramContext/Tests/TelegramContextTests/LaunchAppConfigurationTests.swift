import Postbox
import TelegramCore
import XCTest
@testable import TelegramContext

final class LaunchAppConfigurationTests: XCTestCase {
    private func configuration(_ number: Double) -> AppConfiguration {
        var value = AppConfiguration.defaultValue
        value.hash = 42
        value.data = .dictionary(["limit": .number(number)])
        return value
    }

    private func read(_ entry: PreferencesEntry?, reusing launch: inout LaunchAppConfiguration?) -> AppConfiguration {
        LaunchAppConfiguration.takeMatching(entry, from: &launch) ?? entry?.get(AppConfiguration.self) ?? .defaultValue
    }

    func testOnlyTheFirstMatchingEntryReusesTheDecodedValue() throws {
        let original = try XCTUnwrap(PreferencesEntry(configuration(12)))
        let replay = PreferencesEntry(data: original.data)
        var launch: LaunchAppConfiguration? = LaunchAppConfiguration(entry: original)
        XCTAssertEqual(LaunchAppConfiguration.takeMatching(replay, from: &launch), configuration(12))
        XCTAssertNil(LaunchAppConfiguration.takeMatching(replay, from: &launch))
        launch = LaunchAppConfiguration(entry: original)
        XCTAssertNil(LaunchAppConfiguration.takeMatching(PreferencesEntry(configuration(34)), from: &launch))
        XCTAssertNil(LaunchAppConfiguration.takeMatching(replay, from: &launch))
    }

    func testMatchingReplayReleasesLaunchEntryAndAcceptsLaterChanges() throws {
        let first = configuration(12)
        let changed = configuration(34)
        var original = PreferencesEntry(first)
        weak var retainedEntry = original
        let replay = try PreferencesEntry(data: XCTUnwrap(original).data)
        var launch: LaunchAppConfiguration? = LaunchAppConfiguration(entry: original)
        original = nil
        XCTAssertEqual(launch?.value, first)
        XCTAssertEqual(read(replay, reusing: &launch), first)
        XCTAssertNil(launch)
        XCTAssertNil(retainedEntry)
        XCTAssertEqual(read(PreferencesEntry(changed), reusing: &launch), changed)
        XCTAssertEqual(read(nil, reusing: &launch), .defaultValue)
        XCTAssertEqual(read(replay, reusing: &launch), first)
    }

    func testFirstUpdateWithSameHashAndLengthReplacesLaunchConfiguration() throws {
        let first = configuration(12)
        let changed = configuration(34)
        let entry = try XCTUnwrap(PreferencesEntry(first))
        let update = try XCTUnwrap(PreferencesEntry(changed))
        XCTAssertEqual(entry.data.count, update.data.count)
        var launch: LaunchAppConfiguration? = LaunchAppConfiguration(entry: entry)
        XCTAssertEqual(read(update, reusing: &launch), changed)
        XCTAssertNil(launch)
    }

    func testMissingEntriesAndInheritedConfiguration() {
        let inherited = configuration(55)
        var launch: LaunchAppConfiguration? = LaunchAppConfiguration(entry: nil)
        XCTAssertNil(launch?.value)
        XCTAssertEqual(read(PreferencesEntry(inherited), reusing: &launch), inherited)
        launch = LaunchAppConfiguration(entry: PreferencesEntry(inherited))
        XCTAssertEqual(read(nil, reusing: &launch), .defaultValue)
        XCTAssertNil(launch)
        launch = LaunchAppConfiguration(value: inherited)
        XCTAssertEqual(launch?.value, inherited)
        XCTAssertEqual(read(nil, reusing: &launch), .defaultValue)
        XCTAssertNil(launch)
    }
}
