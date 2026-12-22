import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsAccessibilityTests: XCTestCase {
    private final class SettingsSource: WindowsSettingsSource {
        var snapshot: WindowsSystemSettingsSnapshot
        var beforeObserving: (() -> Void)?
        private var handlers: [() -> Void] = []

        init(_ snapshot: WindowsSystemSettingsSnapshot = WindowsSystemSettingsSnapshot()) {
            self.snapshot = snapshot
        }

        func currentSettings() -> WindowsSystemSettingsSnapshot {
            snapshot
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            beforeObserving?()
            handlers.append(handler)
            return PlatformBlockObservation({})
        }

        func emitChange() {
            handlers.forEach { $0() }
        }
    }

    private final class AssistiveSource: WindowsAssistiveSource {
        var state: WindowsAssistiveState
        var beforeObserving: (() -> Void)?
        private var handlers: [() -> Void] = []
        var announcements: [String] = []
        var cancelledObservations = 0

        init(_ state: WindowsAssistiveState = WindowsAssistiveState()) {
            self.state = state
        }

        func currentAssistiveState() -> WindowsAssistiveState {
            state
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            beforeObserving?()
            handlers.append(handler)
            return PlatformBlockObservation { [weak self] in
                self?.cancelledObservations += 1
            }
        }

        func announce(_ text: String) {
            announcements.append(text)
        }

        func emitChange() {
            handlers.forEach { $0() }
        }
    }

    func testReadsChangesMadeWhileInstallingSourceObservers() {
        let settings = SettingsSource()
        settings.beforeObserving = { [weak settings] in settings?.snapshot.clientAreaAnimation = false }
        let assistive = AssistiveSource()
        assistive.beforeObserving = { [weak assistive] in assistive?.state.screenReaderEnabled = true }
        let appearance = WindowsAppearanceCenter(source: settings)
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: assistive)
        XCTAssertTrue(accessibility.reduceMotion)
        XCTAssertTrue(accessibility.voiceOverEnabled)
        accessibility.announce("Ready")
        XCTAssertEqual(assistive.announcements, ["Ready"])
    }

    func testForwardsDisplayOptionsFromAppearanceCenter() {
        let settings = SettingsSource(WindowsSystemSettingsSnapshot(clientAreaAnimation: false, enableTransparency: 0))
        let appearance = WindowsAppearanceCenter(source: settings, deliver: { $0() })
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: AssistiveSource(), deliver: { $0() })

        XCTAssertTrue(accessibility.reduceMotion)
        XCTAssertTrue(accessibility.reduceTransparency)

        var changes = 0
        let obs = accessibility.observeDisplayOptions { changes += 1 }

        settings.snapshot.enableTransparency = 1
        settings.emitChange()
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(accessibility.reduceMotion)
        XCTAssertFalse(accessibility.reduceTransparency)

        settings.emitChange()
        XCTAssertEqual(changes, 1)

        obs.cancel()
        settings.snapshot.clientAreaAnimation = true
        settings.emitChange()
        XCTAssertEqual(changes, 1)
        XCTAssertFalse(accessibility.reduceMotion)
    }

    func testDeduplicatesAssistiveTechnologyChangesAndCancelsCleanly() {
        let settings = SettingsSource()
        let appearance = WindowsAppearanceCenter(source: settings, deliver: { $0() })
        let assistive = AssistiveSource()
        var calls = 0

        do {
            let accessibility = WindowsAccessibility(appearance: appearance, assistive: assistive, deliver: { $0() })
            XCTAssertFalse(accessibility.voiceOverEnabled)
            XCTAssertFalse(accessibility.switchControlEnabled)

            let obs = accessibility.observeAssistiveTechnology { calls += 1 }
            assistive.emitChange()
            XCTAssertEqual(calls, 0)

            assistive.state.screenReaderEnabled = true
            assistive.emitChange()
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(accessibility.voiceOverEnabled)

            assistive.emitChange()
            XCTAssertEqual(calls, 1)

            obs.cancel()
            assistive.state.switchControlEnabled = true
            assistive.emitChange()
            XCTAssertEqual(calls, 1)
            XCTAssertTrue(accessibility.switchControlEnabled)
            XCTAssertEqual(assistive.cancelledObservations, 0)
        }

        XCTAssertEqual(assistive.cancelledObservations, 1)
    }

    func testAnnouncesOnlyWhenScreenReaderEnabledAndSanitizesText() {
        let appearance = WindowsAppearanceCenter(source: SettingsSource(), deliver: { $0() })
        let assistive = AssistiveSource()
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: assistive, maxAnnouncementUTF16Units: 6, deliver: { $0() })

        accessibility.announce("Hello")
        XCTAssertTrue(assistive.announcements.isEmpty)

        assistive.state.screenReaderEnabled = true
        accessibility.refresh()
        accessibility.announce("   \n\0  ")
        XCTAssertTrue(assistive.announcements.isEmpty)

        accessibility.announce("  hi\0there!  ")
        XCTAssertEqual(assistive.announcements, ["hither"])

        accessibility.announce("12345🦋")
        XCTAssertEqual(assistive.announcements, ["hither", "12345"])
    }

    func testCancellingObserverCanReleaseAnotherObservation() {
        let appearance = WindowsAppearanceCenter(source: SettingsSource(), deliver: { $0() })
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: AssistiveSource(), deliver: { $0() })
        let observation = accessibility.observeAssistiveTechnology { [other = accessibility.observeAssistiveTechnology({})] in
            other.cancel()
        }
        let cancelled = expectation(description: "nested observation cancelled")
        DispatchQueue.global().async {
            observation.cancel()
            cancelled.fulfill()
        }
        withExtendedLifetime(accessibility) {
            wait(for: [cancelled], timeout: 2)
        }
    }

    func testRemovesNullsBeforeTrimmingAndLimitingAnnouncements() {
        let appearance = WindowsAppearanceCenter(source: SettingsSource(), deliver: { $0() })
        let source = AssistiveSource(WindowsAssistiveState(screenReaderEnabled: true))
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: source, maxAnnouncementUTF16Units: 4)
        accessibility.announce("\0 \n \0")
        accessibility.announce("\0   test  \0")
        accessibility.announce("ok \0")
        accessibility.announce("abcx\0\u{301}")
        XCTAssertEqual(source.announcements, ["test", "ok", "abc"])
    }

    func testReadingOrderPrependsHeaderItems() {
        let appearance = WindowsAppearanceCenter(source: SettingsSource(), deliver: { $0() })
        let accessibility = WindowsAccessibility(appearance: appearance, assistive: AssistiveSource(), deliver: { $0() })

        let items = accessibility.readingOrder(["a", "b"], header: nil) as? [String]
        XCTAssertEqual(items, ["a", "b"])

        let ordered = accessibility.readingOrder(["a", "b"], header: (items: ["h1"], frame: .zero)) as? [String]
        XCTAssertEqual(ordered, ["h1", "a", "b"])
    }
}
