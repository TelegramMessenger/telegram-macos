import DesktopTestFixtures
import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxStatusItemTests: XCTestCase, StatusItemChecks {
    let replacesOnShellAvailable = false

    final class Bus: StatusNotifierBus, StatusItemTransportSpy {
        let log = StatusItemLog<StatusNotifierItemDescriptor, StatusNotifierEvent>()
        var addedRecords: [StatusItemRecord] { log.additions.map { StatusItemRecord(iconName: $0.iconName, tooltip: $0.tooltip, menu: $0.menu) } }
        var modifiedRecords: [StatusItemRecord] { log.modifications.map { StatusItemRecord(iconName: $0.iconName, tooltip: $0.tooltip, menu: $0.menu) } }
        var removeCount: Int { log.removes }
        var cancelledObservations: Int { log.cancelledObservations }
        func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void) { log.add(item, reply: reply) }
        func update(_ item: StatusNotifierItemDescriptor) { log.modify(item) }
        func remove() { log.remove() }
        func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation { log.observe(handler) }
        func reply(at index: Int, accepted: Bool) { log.reply(at: index, accepted: accepted) }
        func sendActivated() { log.send(.activated) }
        func sendSecondaryActivated() { log.send(.secondaryActivated) }
        func sendMenuItem(_ id: String) { log.send(.menuItem(id)) }
        func sendShellAvailable() { log.send(.watcherAvailable) }
        func sendShellLost() { log.send(.watcherLost) }
    }

    func makeTransport() -> Bus { Bus() }

    func makeItem(transport: Bus, icon: PlatformStatusIcon?, tooltip: String?, menu: [PlatformStatusMenuItem]) -> DesktopStatusItem<StatusNotifierItemDescriptor> {
        LinuxStatusItem(bus: transport, id: "tg", title: "Telegram", icon: icon, tooltip: tooltip, menu: menu)
    }

    func testDisabledSubmenuIgnoresChildActions() throws { try checkDisabledSubmenu(childID: "children", childTitle: "1 hour") }

    func testRegistersAndHandlesActivationAndMenuClicks() {
        checkActivationAndMenu(icon: PlatformStatusIcon(name: "tg"), tooltip: "Telegram", childID: "children", childTitle: "Child",
                               expected: ["open", "children"])
    }

    func testUpdatesIconTooltipMenuOnlyWhenAvailableAndChanged() {
        checkUpdatesOnlyWhenAvailableAndChanged(initialTooltip: nil, newTooltip: "status", expectedTooltip: "status",
                                                initialMenu: [], newMenu: statusItemMenu())
    }

    func testNoTrayKeepsItemSilentAndPanelRestartRegistersAgain() { checkRestartReRegistersWithLatestPendingState() }
    func testLateAcceptanceAndOldRejectionAcrossRestarts() { checkStaleRegistrationRepliesAcrossRestarts() }
    func testOldReplyCannotResolvePendingRegistration() { checkOldReplyCannotResolveNewPendingRegistration() }
    func testOnlyTheFirstReplyResolvesEachRegistration() { checkOnlyFirstReplyResolvesEachRegistration() }
    func testRemovalInvalidatesPendingRegistration() { checkRepeatedRemovalIsIdempotentAndIgnoresEvents(acceptFirst: false) }
    func testChangeWhileRegistrationPendingUpdatesOnlyWhenAccepted() { checkPendingMutationsFlushOnlyWhenAccepted() }
    func testInputRequiresAnActiveRegistration() throws { try checkInputRequiresActiveRegistration(expected: ["primary", "secondary", "open"]) }
    func testDeinitRemovesRegistrationOnce() { checkDeinitRemovesRegistrationOnce() }
    func testRepeatedRemovalUnregistersOnceAndIgnoresEvents() { checkRepeatedRemovalIsIdempotentAndIgnoresEvents(acceptFirst: true) }

    func testClicksArePartOfThePlatformItem() {
        let bus = makeTransport()
        let item: PlatformStatusItem = makeItem(transport: bus, icon: nil, tooltip: nil, menu: [])
        var ran: [String] = []
        item.onActivate = { ran.append("activate") }
        item.onMenuAction = { ran.append($0) }
        item.setMenu(statusItemMenu())
        bus.reply(at: 0, accepted: true)
        XCTAssertEqual(bus.log.modifications.map(\.menu), [statusItemMenu()])
        bus.sendActivated()
        bus.sendMenuItem("open")
        bus.sendMenuItem("disabled")
        XCTAssertEqual(ran, ["activate", "open"])
        item.remove()
        bus.sendActivated()
        XCTAssertEqual(ran, ["activate", "open"])
        XCTAssertEqual(bus.removeCount, 1)
    }
}
