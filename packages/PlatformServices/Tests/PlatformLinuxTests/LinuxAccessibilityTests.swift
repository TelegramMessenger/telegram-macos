import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxAccessibilityTests: XCTestCase {
    private final class Source: LinuxAccessibilitySource {
        var state: LinuxAccessibilityState
        var beforeObserving: (() -> Void)?
        private var handlers: [() -> Void] = []
        var announcements: [String] = []
        var cancelled = 0

        init(_ state: LinuxAccessibilityState = LinuxAccessibilityState()) {
            self.state = state
        }

        func currentState() -> LinuxAccessibilityState {
            state
        }

        func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            beforeObserving?()
            handlers.append(handler)
            return PlatformBlockObservation { [weak self] in
                self?.cancelled += 1
            }
        }

        func announce(_ text: String) {
            announcements.append(text)
        }

        func emitChange() {
            handlers.forEach { $0() }
        }
    }

    func testReadsChangesMadeWhileInstallingSourceObserver() {
        let source = Source()
        source.beforeObserving = { [weak source] in
            source?.state = LinuxAccessibilityState(reduceMotion: true, screenReaderEnabled: true)
        }
        let accessibility = LinuxAccessibility(source: source)
        XCTAssertTrue(accessibility.reduceMotion)
        XCTAssertTrue(accessibility.voiceOverEnabled)
        accessibility.announce("Ready")
        XCTAssertEqual(source.announcements, ["Ready"])
    }

    func testNotifiesDisplayAndAssistiveChannelsIndependently() {
        let source = Source()
        var displayCalls = 0
        var assistiveCalls = 0

        do {
            let accessibility = LinuxAccessibility(source: source, deliver: { $0() })
            let displayObs = accessibility.observeDisplayOptions { displayCalls += 1 }
            let assistiveObs = accessibility.observeAssistiveTechnology { assistiveCalls += 1 }

            source.emitChange()
            XCTAssertEqual(displayCalls, 0)
            XCTAssertEqual(assistiveCalls, 0)

            source.state.reduceMotion = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 0)
            XCTAssertTrue(accessibility.reduceMotion)

            source.state.screenReaderEnabled = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)
            XCTAssertTrue(accessibility.voiceOverEnabled)

            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)

            displayObs.cancel()
            assistiveObs.cancel()
            source.state.reduceTransparency = true
            source.state.switchControlEnabled = true
            source.emitChange()
            XCTAssertEqual(displayCalls, 1)
            XCTAssertEqual(assistiveCalls, 1)
            XCTAssertEqual(source.cancelled, 0)
        }

        XCTAssertEqual(source.cancelled, 1)
    }

    func testAnnouncesOnlyWhenScreenReaderEnabledAndSanitizes() {
        let source = Source()
        let accessibility = LinuxAccessibility(source: source, maxAnnouncementUTF16Units: 6, deliver: { $0() })

        accessibility.announce("Hello")
        XCTAssertTrue(source.announcements.isEmpty)

        source.state.screenReaderEnabled = true
        accessibility.refresh()
        accessibility.announce("  \t\0  ")
        XCTAssertTrue(source.announcements.isEmpty)

        accessibility.announce("  hi\0there!  ")
        accessibility.announce("12345🦋")
        XCTAssertEqual(source.announcements, ["hither", "12345"])
    }

    func testCancellingObserverCanReleaseAnotherObservation() {
        let accessibility = LinuxAccessibility(source: Source(), deliver: { $0() })
        let observation = accessibility.observeAssistiveTechnology { [other = accessibility.observeDisplayOptions({})] in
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
        let source = Source(LinuxAccessibilityState(screenReaderEnabled: true))
        let accessibility = LinuxAccessibility(source: source, maxAnnouncementUTF16Units: 4)
        accessibility.announce("\0 \n \0")
        accessibility.announce("\0   test  \0")
        accessibility.announce("ok \0")
        accessibility.announce("abcx\0\u{301}")
        XCTAssertEqual(source.announcements, ["test", "ok", "abc"])
    }

    func testReadingOrderPrependsHeader() {
        let accessibility = LinuxAccessibility(source: Source(), deliver: { $0() })
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: nil) as? [String], ["a", "b"])
        XCTAssertEqual(accessibility.readingOrder(["a", "b"], header: (items: ["h"], frame: .zero)) as? [String], ["h", "a", "b"])
    }
}
