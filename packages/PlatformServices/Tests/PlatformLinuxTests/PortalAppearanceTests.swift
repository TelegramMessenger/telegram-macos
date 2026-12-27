import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class PortalAppearanceTests: XCTestCase {
    private final class Bus: PortalAppearanceBus {
        var pending: [(PortalAppearanceSnapshot?) -> Void] = []
        var observers: [(PortalAppearanceSignal) -> Void] = []

        func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) {
            pending.append(reply)
        }

        func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
            observers.append(handler)
            return PlatformBlockObservation({})
        }

        func reply(_ snapshot: PortalAppearanceSnapshot?) {
            let callback = pending.removeFirst()
            callback(snapshot)
        }

        func send(_ signal: PortalAppearanceSignal) {
            observers.forEach { $0(signal) }
        }
    }

    private func make(_ bus: Bus, deliver: @escaping (@escaping () -> Void) -> Void = { $0() }) -> PortalAppearance {
        PortalAppearance(bus: bus, themeFiles: nil, deliver: deliver)
    }

    private func change(_ bus: Bus, _ snapshot: PortalAppearanceSnapshot?) {
        bus.send(.changed)
        bus.reply(snapshot)
    }

    private let accent = PortalRGB(red: 0.2, green: 0.4, blue: 0.6)

    func testMissingPortalAndKeysKeepDefaults() {
        let bus = Bus()
        let appearance = make(bus)
        XCTAssertEqual(bus.pending.count, 1)
        XCTAssertEqual(appearance.effectiveAppearance, .unknown)
        XCTAssertNil(appearance.accentColorValue)
        XCTAssertNil(appearance.platformAccentColor)
        XCTAssertFalse(appearance.reduceMotion)

        var notifications = 0
        let appearanceToken = appearance.observeAppearance { notifications += 1 }
        let displayToken = appearance.observeDisplayOptions { notifications += 1 }
        defer { appearanceToken.cancel(); displayToken.cancel() }
        bus.reply(nil)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertNil(appearance.accentColorValue)
        XCTAssertFalse(appearance.reduceMotion)

        change(bus, PortalAppearanceSnapshot())
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertNil(appearance.accentColorValue)
        XCTAssertFalse(appearance.reduceMotion)
    }

    func testMapsValues() {
        let bus = Bus()
        let appearance = make(bus)
        bus.reply(nil)
        var appearanceChanges = 0, displayChanges = 0
        let appearanceToken = appearance.observeAppearance { appearanceChanges += 1 }
        let displayToken = appearance.observeDisplayOptions { displayChanges += 1 }
        defer { appearanceToken.cancel(); displayToken.cancel() }

        change(bus, PortalAppearanceSnapshot(colorScheme: 1, accentColor: accent, enableAnimations: false))
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertEqual(appearance.accentColorValue, accent)
        let platform = appearance.platformAccentColor
        XCTAssertEqual(platform?.red ?? 0, 0.2, accuracy: 1e-12)
        XCTAssertEqual(platform?.green ?? 0, 0.4, accuracy: 1e-12)
        XCTAssertEqual(platform?.blue ?? 0, 0.6, accuracy: 1e-12)
        XCTAssertEqual(platform?.alpha ?? 0, 1, accuracy: 1e-12)
        XCTAssertTrue(appearance.reduceMotion)
        XCTAssertEqual(appearanceChanges, 1)
        XCTAssertEqual(displayChanges, 1)

        change(bus, PortalAppearanceSnapshot(colorScheme: 2, accentColor: accent, enableAnimations: true))
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertFalse(appearance.reduceMotion)
        XCTAssertEqual(appearanceChanges, 2)
        XCTAssertEqual(displayChanges, 2)

        change(bus, PortalAppearanceSnapshot(colorScheme: 0))
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertNil(appearance.accentColorValue)
        XCTAssertEqual(appearanceChanges, 3)
        XCTAssertEqual(appearance.reduceMotion, false)
        XCTAssertEqual(displayChanges, 2)
    }

    func testUnknownSchemesAndOutOfRangeColorsMeanNoPreference() {
        for color in [PortalRGB(red: -0.1, green: 0.5, blue: 0.5), PortalRGB(red: 1.2, green: 0.5, blue: 0.5), PortalRGB(red: .nan, green: 0.5, blue: 0.5)] {
            let bus = Bus()
            let appearance = make(bus)
            bus.reply(PortalAppearanceSnapshot(colorScheme: 1, accentColor: accent))
            var changes = 0
            let token = appearance.observeAppearance { changes += 1 }
            defer { token.cancel() }

            change(bus, PortalAppearanceSnapshot(colorScheme: 1, accentColor: color))
            XCTAssertEqual(appearance.effectiveAppearance, .dark)
            XCTAssertNil(appearance.accentColorValue)
            XCTAssertNil(appearance.platformAccentColor)
            XCTAssertEqual(changes, 1)

            change(bus, PortalAppearanceSnapshot(colorScheme: 7, accentColor: color))
            XCTAssertEqual(appearance.effectiveAppearance, .light)
            XCTAssertEqual(changes, 2)
        }
    }

    func testCancellingAnObserverCanReleaseAnotherObservation() {
        let bus = Bus()
        let appearance = make(bus)
        bus.reply(nil)

        func makeObserver() -> PlatformObservation? {
            let nested = appearance.observeAppearance {}
            return appearance.observeAppearance { withExtendedLifetime(nested) {} }
        }

        let observer = makeObserver()
        let cancelled = expectation(description: "nested appearance observation cancelled")
        DispatchQueue.global().async {
            observer?.cancel()
            cancelled.fulfill()
        }
        withExtendedLifetime(appearance) {
            wait(for: [cancelled], timeout: 2)
        }
    }

    func testNotifiesOncePerRealChangeAndHonorsCancellation() {
        let bus = Bus()
        let appearance = make(bus)
        bus.reply(nil)
        var first = 0, second = 0, display = 0
        let token = appearance.observeAppearance { first += 1 }
        let secondToken = appearance.observeAppearance { second += 1 }
        defer { secondToken.cancel() }
        let displayToken = appearance.observeDisplayOptions { display += 1 }

        change(bus, PortalAppearanceSnapshot(colorScheme: 1, accentColor: accent, enableAnimations: false))
        XCTAssertEqual([first, second, display], [1, 1, 1])
        change(bus, PortalAppearanceSnapshot(colorScheme: 1, accentColor: accent, enableAnimations: false))
        XCTAssertEqual([first, second, display], [1, 1, 1])

        change(bus, PortalAppearanceSnapshot(colorScheme: 1, accentColor: PortalRGB(red: 0.7, green: 0.4, blue: 0.6), enableAnimations: false))
        XCTAssertEqual([first, second, display], [2, 2, 1])

        token.cancel()
        displayToken.cancel()
        change(bus, PortalAppearanceSnapshot(colorScheme: 2, accentColor: accent, enableAnimations: true))
        XCTAssertEqual([first, second, display], [2, 3, 1])
    }

    func testCancellingAnAppearanceCallbackReleasesItsDisplayObservation() {
        let bus = Bus()
        let appearance = make(bus)
        let token = appearance.observeAppearance { [display = appearance.observeDisplayOptions({ XCTFail("Cancelled display callback") })] in
            display.cancel()
            XCTFail("Cancelled appearance callback")
        }
        let cancelled = expectation(description: "Both tokens cancelled")
        DispatchQueue.global().async {
            token.cancel()
            cancelled.fulfill()
        }
        guard XCTWaiter.wait(for: [cancelled], timeout: 2) == .completed else { return XCTFail("Cancellation stalled") }
        withExtendedLifetime(appearance) {
            bus.reply(PortalAppearanceSnapshot(colorScheme: 1, enableAnimations: false))
        }
    }

    func testCancellationBeforeQueuedDeliverySkipsTheHandler() {
        let bus = Bus()
        var queued: [() -> Void] = []
        let appearance = make(bus, deliver: { queued.append($0) })
        bus.reply(nil)
        var first = 0, second = 0
        let token = appearance.observeAppearance { first += 1 }
        let secondToken = appearance.observeAppearance { second += 1 }
        defer { secondToken.cancel() }
        change(bus, PortalAppearanceSnapshot(colorScheme: 1))
        XCTAssertEqual(queued.count, 1)
        token.cancel()
        queued.removeFirst()()
        XCTAssertEqual([first, second], [0, 1])
    }

    func testRestartRereadsAndIgnoresStaleReplies() {
        let bus = Bus()
        let appearance = make(bus)
        bus.reply(nil)
        var changes = 0
        let changesToken = appearance.observeAppearance { changes += 1 }
        defer { changesToken.cancel() }

        bus.send(.invalidated)
        bus.send(.changed)
        XCTAssertEqual(bus.pending.count, 2)

        bus.reply(PortalAppearanceSnapshot(colorScheme: 2))
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertEqual(changes, 0)
        bus.reply(PortalAppearanceSnapshot(colorScheme: 1, accentColor: accent, enableAnimations: false))
        XCTAssertEqual(appearance.effectiveAppearance, .dark)
        XCTAssertEqual(appearance.accentColorValue, accent)
        XCTAssertEqual(changes, 1)

        bus.send(.invalidated)
        XCTAssertEqual(bus.pending.count, 1)
        bus.reply(PortalAppearanceSnapshot(colorScheme: 0))
        XCTAssertEqual(appearance.effectiveAppearance, .light)
        XCTAssertNil(appearance.accentColorValue)
        XCTAssertEqual(changes, 2)
    }
}
