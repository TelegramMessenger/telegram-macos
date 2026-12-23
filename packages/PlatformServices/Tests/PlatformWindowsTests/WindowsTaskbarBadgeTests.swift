import PlatformWindows
import XCTest

final class WindowsTaskbarBadgeTests: XCTestCase {
    private final class Taskbar {
        private(set) var overlay: String?
        private(set) var calls = 0
        private var replies: [() -> Void] = []
        var whileSetting: (() -> Void)?
        var refusals = 0

        func set(_ overlay: WindowsTaskbarOverlay?, _ reply: @escaping (Bool) -> Void) {
            calls += 1
            guard refusals == 0 else {
                refusals -= 1
                return reply(false)
            }
            self.overlay = overlay?.text
            whileSetting?()
            replies.append { reply(true) }
        }

        func reply() {
            while !replies.isEmpty { replies.removeFirst()() }
        }

        func createButton() { overlay = nil }
    }

    private let taskbar = Taskbar()
    private lazy var badge = WindowsTaskbarBadge(describeUnread: { "\($0) unread" }, setOverlayIcon: taskbar.set)

    func testANewTaskbarButtonGetsTheBadge() {
        let announcements: [(WindowsTaskbarBadge) -> Void] = [{ $0.taskbarButtonCreated() }, { $0.update($0.label) }]
        for (label, announce) in zip(["5", "7"], announcements) {
            badge.update(label)
            taskbar.reply()
            taskbar.createButton()
            announce(badge)
            XCTAssertEqual(taskbar.overlay, label)
            taskbar.reply()
        }
        let calls = taskbar.calls
        badge.flush()
        XCTAssertEqual(taskbar.calls, calls)
        badge.update(nil)
        taskbar.reply()
        taskbar.createButton()
        badge.taskbarButtonCreated()
        XCTAssertNil(taskbar.overlay)
    }

    func testANewTaskbarButtonDoesNotWaitForTheReplyOfTheOldOne() {
        badge.update("5")
        taskbar.createButton()
        badge.taskbarButtonCreated()
        XCTAssertEqual(taskbar.overlay, "5")
        badge.update("6")
        taskbar.reply()
        XCTAssertEqual(taskbar.overlay, "6")
        XCTAssertEqual(taskbar.calls, 3)
    }

    func testARefusedBadgeIsSentAgainOnlyOnRequest() {
        taskbar.refusals = 2
        badge.update("5")
        XCTAssertEqual(taskbar.calls, 1)
        badge.taskbarButtonCreated()
        XCTAssertEqual(taskbar.calls, 2)
        XCTAssertNil(taskbar.overlay)
        badge.flush()
        XCTAssertEqual(taskbar.overlay, "5")
    }

    func testAButtonCreatedWhileTheBadgeIsSetGetsItToo() {
        taskbar.whileSetting = { [unowned self] in
            taskbar.whileSetting = nil
            taskbar.createButton()
            badge.taskbarButtonCreated()
        }
        badge.update("5")
        XCTAssertEqual(taskbar.overlay, "5")
    }
}
