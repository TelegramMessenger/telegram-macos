import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxStatusItemTests: XCTestCase {
    private final class Bus: StatusNotifierBus {
        var registrations: [StatusNotifierItemDescriptor] = []
        var replies: [(Bool) -> Void] = []
        var updates: [StatusNotifierItemDescriptor] = []
        var removes = 0
        var repliesImmediately = false
        var observers: [(StatusNotifierEvent) -> Void] = []
        var accept = true

        func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void) {
            registrations.append(item)
            if repliesImmediately { return reply(accept) }
            replies.append(reply)
        }

        func update(_ item: StatusNotifierItemDescriptor) {
            updates.append(item)
        }

        func remove() {
            removes += 1
        }

        func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation {
            observers.append(handler)
            return PlatformBlockObservation({})
        }

        func acceptLast() {
            replies.removeFirst()(accept)
        }

        func send(_ event: StatusNotifierEvent) {
            observers.forEach { $0(event) }
        }
    }

    private func menu() -> [PlatformStatusMenuItem] {
        [
            PlatformStatusMenuItem(id: "open", title: "Open"),
            .separator(id: "sep"),
            PlatformStatusMenuItem(id: "mute", title: "Mute", isChecked: true, children: [PlatformStatusMenuItem(id: "children", title: "Child")]),
            PlatformStatusMenuItem(id: "disabled", title: "Disabled", isEnabled: false),
        ]
    }

    func testDisabledSubmenuIgnoresChildActions() {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", menu: menu())
        bus.acceptLast()
        var actions: [String] = []
        item.onMenuAction = { actions.append($0) }
        let child = PlatformStatusMenuItem(id: "children", title: "1 hour")
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", isEnabled: false, children: [child])])
        bus.send(.menuItem("children"))
        XCTAssertEqual(actions, [])
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", children: [child])])
        bus.send(.menuItem("children"))
        XCTAssertEqual(actions, ["children"])
    }

    func testRegistersAndHandlesActivationAndMenuClicks() {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "org.telegram.desktop", title: "Telegram", icon: PlatformStatusIcon(name: "tg"), tooltip: "Telegram", menu: menu())
        XCTAssertEqual(bus.registrations.count, 1)
        XCTAssertEqual(bus.registrations[0].iconName, "tg")
        XCTAssertEqual(bus.registrations[0].tooltip, "Telegram")
        XCTAssertFalse(item.isAvailable)
        bus.acceptLast()
        XCTAssertTrue(item.isAvailable)

        var activated = 0, secondary = 0, actions: [String] = []
        item.onActivate = { activated += 1 }
        item.onSecondaryActivate = { secondary += 1 }
        item.onMenuAction = { actions.append($0) }
        bus.send(.activated)
        bus.send(.secondaryActivated)
        bus.send(.menuItem("open"))
        bus.send(.menuItem("children"))
        bus.send(.menuItem("disabled"))
        bus.send(.menuItem("missing"))
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(secondary, 1)
        XCTAssertEqual(actions, ["open", "children"])
    }

    func testUpdatesIconTooltipMenuOnlyWhenAvailableAndChanged() {
        let bus = Bus()
        bus.repliesImmediately = true
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        XCTAssertTrue(item.isAvailable)
        item.setIcon(PlatformStatusIcon(name: "new"))
        XCTAssertEqual(bus.updates.count, 1)
        XCTAssertEqual(bus.updates.last?.iconName, "new")
        item.setIcon(PlatformStatusIcon(name: "new"))
        XCTAssertEqual(bus.updates.count, 1)
        item.setTooltip("status")
        XCTAssertEqual(bus.updates.last?.tooltip, "status")
        item.setMenu(menu())
        XCTAssertEqual(bus.updates.last?.menu, menu())
        XCTAssertEqual(bus.updates.count, 3)
    }

    func testNoTrayKeepsItemSilentAndPanelRestartRegistersAgain() {
        let bus = Bus()
        bus.accept = false
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        bus.acceptLast()
        XCTAssertFalse(item.isAvailable)
        item.setIcon(PlatformStatusIcon(name: "new"))
        XCTAssertTrue(bus.updates.isEmpty)
        XCTAssertEqual(bus.registrations.count, 1)

        bus.accept = true
        bus.send(.watcherAvailable)
        XCTAssertEqual(bus.registrations.count, 2)
        XCTAssertEqual(bus.registrations.last?.iconName, "new")
        bus.acceptLast()
        XCTAssertTrue(item.isAvailable)
        bus.send(.watcherAvailable)
        XCTAssertEqual(bus.registrations.count, 2)

        bus.send(.watcherLost)
        XCTAssertFalse(item.isAvailable)
        item.setTooltip("later")
        XCTAssertEqual(bus.updates.count, 0)
        bus.send(.watcherAvailable)
        XCTAssertEqual(bus.registrations.count, 3)
        XCTAssertEqual(bus.registrations.last?.tooltip, "later")
    }

    func testLateAcceptanceCannotRestoreALostWatcher() throws {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram")
        bus.send(.watcherLost)
        item.setTooltip("offline")
        try XCTUnwrap(bus.replies.popLast())(true)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(bus.updates.isEmpty)

        bus.send(.watcherAvailable)
        XCTAssertEqual(bus.registrations.count, 2)
        XCTAssertEqual(bus.registrations.last?.tooltip, "offline")
    }

    func testOldReplyCannotResolvePendingRegistration() throws {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram")
        let oldReply = try XCTUnwrap(bus.replies.popLast())
        bus.send(.watcherAvailable)
        item.setTooltip("latest")
        oldReply(true)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(bus.updates.isEmpty)
        try XCTUnwrap(bus.replies.popLast())(true)
        XCTAssertTrue(item.isAvailable)
        XCTAssertEqual(bus.updates.map(\.tooltip), ["latest"])
    }

    func testOldRejectionCannotUndoNewRegistration() throws {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram")
        let oldReply = try XCTUnwrap(bus.replies.popLast())
        bus.send(.watcherLost)
        bus.send(.watcherAvailable)
        try XCTUnwrap(bus.replies.popLast())(true)
        oldReply(false)
        XCTAssertTrue(item.isAvailable)
        item.setTooltip("online")
        XCTAssertEqual(bus.updates.last?.tooltip, "online")
    }

    func testRemovalInvalidatesPendingRegistration() throws {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram")
        item.setTooltip("pending")
        item.remove()
        try XCTUnwrap(bus.replies.popLast())(true)
        bus.send(.watcherAvailable)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(bus.updates.isEmpty)
        XCTAssertEqual(bus.registrations.count, 1)
    }

    func testChangeWhileRegistrationPendingUpdatesAfterAccept() {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        item.setIcon(PlatformStatusIcon(name: "new"))
        bus.acceptLast()
        XCTAssertEqual(bus.updates.count, 1)
        XCTAssertEqual(bus.updates.last?.iconName, "new")
        XCTAssertTrue(item.isAvailable)
    }

    func testInputRequiresAnActiveRegistration() {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", menu: menu())
        var actions: [String] = []
        item.onActivate = { actions.append("primary") }
        item.onSecondaryActivate = { actions.append("secondary") }
        item.onMenuAction = { actions.append($0) }

        func sendInput() {
            bus.send(.activated)
            bus.send(.secondaryActivated)
            bus.send(.menuItem("open"))
        }

        sendInput()
        bus.acceptLast()
        bus.send(.watcherLost)
        sendInput()
        bus.send(.watcherAvailable)
        sendInput()
        XCTAssertTrue(actions.isEmpty)
        bus.acceptLast()
        withExtendedLifetime(item) { sendInput() }
        XCTAssertEqual(actions, ["primary", "secondary", "open"])
    }

    func testDeinitRemovesRegistrationOnce() {
        let bus = Bus()
        var item: LinuxStatusItem? = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", menu: menu())
        bus.acceptLast()
        XCTAssertEqual(item?.isAvailable, true)
        item = nil
        XCTAssertEqual(bus.removes, 1)
    }

    func testRepeatedRemovalUnregistersOnceAndIgnoresEvents() {
        let bus = Bus()
        let item = LinuxStatusItem(bus: bus, id: "tg", title: "Telegram", menu: menu())
        bus.acceptLast()
        var actions = 0
        item.onMenuAction = { _ in actions += 1 }
        item.remove()
        item.remove()
        XCTAssertEqual(bus.removes, 1)
        bus.send(.menuItem("open"))
        bus.send(.watcherAvailable)
        item.setIcon(PlatformStatusIcon(name: "after"))
        XCTAssertEqual(actions, 0)
        XCTAssertEqual(bus.registrations.count, 1)
        XCTAssertTrue(bus.updates.isEmpty)
    }

    func testClicksArePartOfThePlatformItem() {
        let bus = Bus()
        let item: PlatformStatusItem = LinuxStatusItem(bus: bus, id: "telegram", title: "Telegram")
        var ran: [String] = []
        item.onActivate = { ran.append("activate") }
        item.onMenuAction = { ran.append($0) }
        item.setMenu(menu())
        bus.acceptLast()
        XCTAssertEqual(bus.updates.map(\.menu), [menu()])
        bus.send(.activated)
        bus.send(.menuItem("open"))
        bus.send(.menuItem("disabled"))
        XCTAssertEqual(ran, ["activate", "open"])
        item.remove()
        bus.send(.activated)
        XCTAssertEqual(ran, ["activate", "open"])
        XCTAssertEqual(bus.removes, 1)
    }
}
