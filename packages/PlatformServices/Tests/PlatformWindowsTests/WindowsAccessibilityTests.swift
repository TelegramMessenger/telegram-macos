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

    private final class Node: PlatformAccessibilityNode {
        let label: String?
        let role: PlatformAccessibilityRole
        let screenFrame: CGRect
        let parent: Any? = nil
        var children: [Any]?

        init(_ label: String?, _ role: PlatformAccessibilityRole = .group, screenFrame: CGRect = .zero, children: [Any]? = nil) {
            self.label = label
            self.role = role
            self.screenFrame = screenFrame
            self.children = children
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

    private func labels(_ elements: [Any]) -> [String] {
        elements.map { ($0 as? Node)?.label ?? "?" }
    }

    func testReadingOrderFollowsTheWindowInBothDirections() {
        let previous = Platform.current
        let application = HeadlessWindows()
        Platform.install(Platform.headless(windows: application))
        defer { Platform.install(previous) }
        let bounds = WindowsRect(left: 0, top: 0, right: 2880, bottom: 1620)
        let screen = WindowsDisplayLayout([WindowsMonitor(devicePath: "main", bounds: bounds, workArea: bounds, dpi: 144, refreshRate: 60, isPrimary: true)])
        func frame(left: Int, top: Int, right: Int, bottom: Int) -> CGRect {
            screen.frame(of: WindowsRect(left: left, top: top, right: right, bottom: bottom)) ?? .zero
        }
        let back = Node("back", screenFrame: frame(left: 11, top: 13, right: 71, bottom: 55))
        let title = Node("title", screenFrame: frame(left: 91, top: 16, right: 451, bottom: 52))
        let badge = Node("badge", screenFrame: frame(left: 405, top: 22, right: 435, bottom: 46))
        let menu = Node("menu", screenFrame: frame(left: 469, top: 13, right: 529, bottom: 55))
        let list = Node("list", screenFrame: frame(left: 0, top: 67, right: 541, bottom: 818))
        let header = (items: [menu, back] as [Any], frame: frame(left: 0, top: 0, right: 541, bottom: 67))
        let accessibility = WindowsAccessibility(appearance: WindowsAppearanceCenter(source: SettingsSource()), assistive: AssistiveSource())
        for (isRightToLeft, expected) in [(false, ["back", "title", "badge", "menu", "list"]), (true, ["menu", "title", "badge", "back", "list"])] {
            application.applicationIsRightToLeft = isRightToLeft
            XCTAssertEqual(labels(accessibility.readingOrder([list, menu, badge, title, back], header: nil)), expected)
            XCTAssertEqual(labels(accessibility.readingOrder([list, badge, title], header: header)), expected)
        }
    }

    func testAuditReportsEachUnlabeledNodeOnce() {
        let window = Node("Chats")
        let photo = Node(nil, .image)
        window.children = [photo, Node(nil, .button, children: [window, photo]), Node("Back", .button), Node(nil, .staticText)]
        let accessibility = WindowsAccessibility(appearance: WindowsAppearanceCenter(source: SettingsSource()), assistive: AssistiveSource())
        XCTAssertEqual(accessibility.audit(window), [
            "unlabeledImage: Node(Chats) > Node",
            "unlabeledControl: Node(Chats) > Node",
            "emptyText: Node(Chats) > Node",
        ])
    }
}
