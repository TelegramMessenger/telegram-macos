import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class AccountConfigurationObservationTests: XCTestCase {
    private func configuration(_ ignored: [JSON], _ added: [JSON], revision: Double = 1) -> AppConfiguration {
        var value = AppConfiguration.defaultValue
        value.hash = 42
        value.data = .dictionary([
            "ignore_restriction_reasons": .array(ignored),
            "restriction_add_platforms": .array(added),
            "revision": .number(revision)
        ])
        return value
    }

    func testConfigurationCallbackCannotRestoreSupersededWalletOrContentSettings() {
        let updates = ValuePipe<PreferencesEntry?>()
        let wallet = ValuePromise<Bool>(ignoreRepeated: true)
        var flags: [Bool] = []
        let reader = wallet.get().start(next: { flags.append($0) })
        defer { reader.dispose() }
        var old = AppConfiguration.defaultValue
        old.data = .dictionary(["wallet_available": .bool(true), "ignore_restriction_reasons": .array([.string("old")])])
        let latest = configuration([.string("new")], [.string("macos")])
        var settings: [ContentSettings] = []
        let observer = LaunchAppConfiguration.observe(updates.signal(), initial: nil, walletAvailability: wallet, updateConfiguration: { value in
            if value.isWalletAvailable {
                updates.putNext(PreferencesEntry(latest))
            }
        }, updateContentSettings: { settings.append($0) })
        defer { observer.dispose() }
        updates.putNext(PreferencesEntry(old))
        XCTAssertEqual(flags, [false])
        XCTAssertEqual(settings, [ContentSettings(ignoreContentRestrictionReasons: ["new"], addContentRestrictionReasons: ["macos"])])
        updates.putNext(PreferencesEntry(latest))
        XCTAssertEqual(settings.count, 1)
    }

    func testWalletCallbackCanRemoveConfigurationBeforeContentDelivery() {
        let updates = ValuePipe<PreferencesEntry?>()
        let wallet = ValuePromise<Bool>(ignoreRepeated: true)
        let reader = wallet.get().start(next: { enabled in
            if enabled { updates.putNext(nil) }
        })
        defer { reader.dispose() }
        var old = AppConfiguration.defaultValue
        old.data = .dictionary(["wallet_available": .bool(true), "restriction_add_platforms": .array([.string("old")])])
        var settings: [ContentSettings] = []
        let observer = LaunchAppConfiguration.observe(updates.signal(), initial: nil, walletAvailability: wallet, updateConfiguration: { _ in }, updateContentSettings: { settings.append($0) })
        defer { observer.dispose() }
        updates.putNext(PreferencesEntry(old))
        XCTAssertEqual(settings, [.default])
        updates.putNext(PreferencesEntry(configuration([], [.string("new")])))
        XCTAssertEqual(settings, [.default, ContentSettings(ignoreContentRestrictionReasons: [], addContentRestrictionReasons: ["new"])])
    }

    func testWaitingObserversReleaseLaunchEntriesOnDisposal() {
        let updates = ValuePipe<PreferencesEntry?>()
        let entries = updates.signal()
        var entry = PreferencesEntry(configuration([], [.string("macos")]))
        weak var retained = entry
        var launch: LaunchAppConfiguration? = LaunchAppConfiguration(entry: entry)
        entry = nil
        func observe() -> Disposable {
            LaunchAppConfiguration.observe(entries, initial: launch, updateConfiguration: { _ in }, updateContentSettings: { _ in })
        }
        observe().dispose()
        let count = 128
        #if os(macOS)
        var before = malloc_statistics_t()
        var waiting = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        #endif
        let observers = (0..<count).map { _ in observe() }
        #if os(macOS)
        malloc_zone_statistics(nil, &waiting)
        #endif
        launch = nil
        XCTAssertNotNil(retained)
        observers.forEach { $0.dispose() }
        #if os(macOS)
        malloc_zone_statistics(nil, &after)
        #endif
        XCTAssertNil(retained)
        #if os(macOS)
        XCTAssertLessThan(Int(waiting.blocks_in_use) - Int(before.blocks_in_use), count * 8)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), count * 2)
        #endif
        withExtendedLifetime(updates) {}
    }

    func testOneSubscriptionThroughReplayChangesRemovalAndDisposal() throws {
        let first = configuration([.string("a"), .string("a")], [.string("b"), .string("c"), .string("b")])
        let renamed = configuration([.string("a")], [.string("b"), .string("c"), .string("b")], revision: 2)
        let changed = configuration([.string("d")], [.string("c"), .string("b"), .string("b")])
        var entry = PreferencesEntry(first)
        weak var retained = entry
        let replay = try PreferencesEntry(data: XCTUnwrap(entry).data)
        var starts = 0
        var stops = 0
        let updates = ValuePipe<PreferencesEntry?>()
        let entries = Signal<PreferencesEntry?, NoError> { subscriber in
            starts += 1
            let disposable = updates.signal().start(next: subscriber.putNext)
            return ActionDisposable {
                stops += 1
                disposable.dispose()
            }
        }
        var configurations: [AppConfiguration] = []
        var settings: [ContentSettings] = []
        let observer = LaunchAppConfiguration.observe(entries, initial: LaunchAppConfiguration(entry: entry), updateConfiguration: {
            configurations.append($0)
        }, updateContentSettings: {
            settings.append($0)
        })
        entry = nil
        XCTAssertEqual(starts, 1)
        XCTAssertNotNil(retained)
        updates.putNext(replay)
        XCTAssertNil(retained)
        updates.putNext(PreferencesEntry(renamed))
        updates.putNext(PreferencesEntry(changed))
        updates.putNext(nil)
        observer.dispose()
        updates.putNext(replay)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(configurations, [first, renamed, changed, .defaultValue])
        XCTAssertEqual(settings, [
            ContentSettings(ignoreContentRestrictionReasons: ["a"], addContentRestrictionReasons: ["b", "c", "b"]),
            ContentSettings(ignoreContentRestrictionReasons: ["d"], addContentRestrictionReasons: ["c", "b", "b"]),
            .default
        ])
    }

    func testChangedFirstDeliveryAndMalformedArraysRemainIndependent() {
        let previous = configuration([.string("old")], [.string("x")])
        let mixed = configuration([.string("new"), .number(1)], [.string("y")])
        let other = configuration([.string("new")], [.bool(false), .string("z")])
        let updates = ValuePipe<PreferencesEntry?>()
        var configurations: [AppConfiguration] = []
        var settings: [ContentSettings] = []
        let observer = LaunchAppConfiguration.observe(updates.signal(), initial: LaunchAppConfiguration(entry: PreferencesEntry(previous)), updateConfiguration: {
            configurations.append($0)
        }, updateContentSettings: {
            settings.append($0)
        })
        defer { observer.dispose() }
        updates.putNext(PreferencesEntry(mixed))
        updates.putNext(PreferencesEntry(other))
        updates.putNext(nil)
        XCTAssertEqual(configurations, [mixed, other, .defaultValue])
        XCTAssertEqual(settings, [
            ContentSettings(ignoreContentRestrictionReasons: [], addContentRestrictionReasons: ["y"]),
            ContentSettings(ignoreContentRestrictionReasons: ["new"], addContentRestrictionReasons: []),
            .default
        ])
    }

    func testRestrictionListsMatchTheOriginalStringArrayCast() {
        let inputs: [JSON] = [
            .null, .string("one"), .number(1), .bool(true), .dictionary(["key": .string("one")]),
            .array([]), .array([.string(""), .string("two"), .string("two"), .string("日本語")]),
            .array([.string("one"), .null]), .array([.array([.string("one")])]),
            .array([.string("one"), .dictionary(["key": .string("two")])])
        ]
        for input in inputs {
            var value = AppConfiguration.defaultValue
            value.data = .dictionary(["ignore_restriction_reasons": input, "restriction_add_platforms": input])
            let entry = PreferencesEntry(value)
            let expected = value.data?["restriction_add_platforms"] as? [String] ?? []
            var delivered: ContentSettings?
            let subscription = LaunchAppConfiguration.observe(
                .single(entry), initial: LaunchAppConfiguration(entry: entry),
                updateConfiguration: { _ in }, updateContentSettings: { delivered = $0 }
            )
            subscription.dispose()
            XCTAssertEqual(delivered?.ignoreContentRestrictionReasons, Set(expected))
            XCTAssertEqual(delivered?.addContentRestrictionReasons, expected)
        }
    }

    func testWalletAvailabilityWaitsForStoredConfigurationAndFollowsChanges() {
        func entry(_ flag: JSON, revision: Double = 1) -> PreferencesEntry? {
            var value = AppConfiguration.defaultValue
            value.data = .dictionary(["wallet_available": flag, "revision": .number(revision)])
            return PreferencesEntry(value)
        }
        let enabled = entry(.bool(true))
        let updates = ValuePipe<PreferencesEntry?>()
        let availability = ValuePromise<Bool>(ignoreRepeated: true)
        var values: [Bool] = []
        let listener = availability.get().start(next: { values.append($0) })
        defer { listener.dispose() }
        var starts = 0
        let entries = Signal<PreferencesEntry?, NoError> { subscriber in
            starts += 1
            return updates.signal().start(next: subscriber.putNext)
        }
        let observer = LaunchAppConfiguration.observe(
            entries,
            initial: LaunchAppConfiguration(entry: enabled),
            walletAvailability: availability,
            updateConfiguration: { _ in },
            updateContentSettings: { _ in }
        )
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(values.isEmpty)
        updates.putNext(enabled)
        updates.putNext(entry(.bool(true), revision: 2))
        updates.putNext(entry(.bool(false)))
        updates.putNext(entry(.number(1)))
        updates.putNext(entry(.string("true")))
        updates.putNext(enabled)
        updates.putNext(nil)
        observer.dispose()
        updates.putNext(enabled)
        XCTAssertEqual(values, [true, false, true, false])
    }

    func testWalletAvailabilityRequiresAnExplicitBoolean() {
        var configuration = AppConfiguration.defaultValue
        XCTAssertFalse(configuration.isWalletAvailable)
        for value: JSON in [.null, .bool(false), .number(1), .string("true"), .array([.bool(true)]), .dictionary([:]), .bool(true)] {
            configuration.data = .dictionary(["wallet_available": value])
            XCTAssertEqual(configuration.isWalletAvailable, value == .bool(true))
        }
    }

    func testWalletAvailabilityIgnoresUnrelatedLimitOverflow() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary([
            "wallet_available": .bool(true),
            "wallet_gasless_daily_transfers": .number(Double(Int32.max) + 1)
        ])
        XCTAssertTrue(configuration.isWalletAvailable)
    }
}
