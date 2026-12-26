import Foundation
import PlatformServices
import XCTest

package struct StatusItemRecord: Equatable {
    package let iconName: String?
    package let tooltip: String
    package let menu: [PlatformStatusMenuItem]

    package init(iconName: String?, tooltip: String, menu: [PlatformStatusMenuItem]) {
        self.iconName = iconName
        self.tooltip = tooltip
        self.menu = menu
    }
}

package final class StatusItemLog<Descriptor, Event> {
    package var additions: [Descriptor] = []
    package var replies: [(Bool) -> Void] = []
    package var modifications: [Descriptor] = []
    package var removes = 0
    package var observers: [(Event) -> Void] = []
    package var cancelledObservations = 0
    package var eventOnObserve: Event?
    package var onRemove: (() -> Void)?

    package init() {}

    package func add(_ item: Descriptor, reply: @escaping (Bool) -> Void) {
        additions.append(item)
        replies.append(reply)
    }

    package func modify(_ item: Descriptor) { modifications.append(item) }

    package func remove() {
        removes += 1
        onRemove?()
    }

    package func observe(_ handler: @escaping (Event) -> Void) -> PlatformObservation {
        observers.append(handler)
        if let event = eventOnObserve { handler(event) }
        return PlatformBlockObservation { [weak self] in self?.cancelledObservations += 1 }
    }

    package func reply(at index: Int, accepted: Bool) { replies[index](accepted) }
    package func send(_ event: Event) { observers.forEach { $0(event) } }
}

package protocol StatusItemTransportSpy: AnyObject {
    var addedRecords: [StatusItemRecord] { get }
    var modifiedRecords: [StatusItemRecord] { get }
    var removeCount: Int { get }
    var cancelledObservations: Int { get }
    func reply(at index: Int, accepted: Bool)
    func sendActivated()
    func sendSecondaryActivated()
    func sendMenuItem(_ id: String)
    func sendShellAvailable()
    func sendShellLost()
}

package protocol StatusItemChecks: XCTestCase {
    associatedtype Transport: StatusItemTransportSpy
    associatedtype Descriptor: Equatable
    var replacesOnShellAvailable: Bool { get }
    func makeTransport() -> Transport
    func makeItem(transport: Transport, icon: PlatformStatusIcon?, tooltip: String?, menu: [PlatformStatusMenuItem]) -> DesktopStatusItem<Descriptor>
}

package extension StatusItemChecks {
    func statusItemMenu(childID: String = "children", childTitle: String = "Child") -> [PlatformStatusMenuItem] {
        [
            PlatformStatusMenuItem(id: "open", title: "Open"),
            .separator(id: "sep"),
            PlatformStatusMenuItem(id: "mute", title: "Mute", isChecked: true, children: [PlatformStatusMenuItem(id: childID, title: childTitle)]),
            PlatformStatusMenuItem(id: "disabled", title: "Disabled", isEnabled: false),
        ]
    }

    func checkDisabledSubmenu(childID: String, childTitle: String, afterDisable: ((Transport) throws -> Void)? = nil) throws {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: statusItemMenu(childID: childID, childTitle: childTitle))
        transport.reply(at: 0, accepted: true)
        var actions: [String] = []
        item.onMenuAction = { actions.append($0) }
        let child = PlatformStatusMenuItem(id: childID, title: childTitle)
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", isEnabled: false, children: [child])])
        try afterDisable?(transport)
        transport.sendMenuItem(childID)
        XCTAssertEqual(actions, [])
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", children: [child])])
        transport.sendMenuItem(childID)
        XCTAssertEqual(actions, [childID])
    }

    func checkActivationAndMenu(icon: PlatformStatusIcon, tooltip: String, childID: String, childTitle: String,
                                customItem: ((Transport, PlatformStatusIcon, String, [PlatformStatusMenuItem]) -> DesktopStatusItem<Descriptor>)? = nil,
                                beforeReply: ((Transport) -> Void)? = nil,
                                extra: ((Transport) -> Void)? = nil, expected: [String]) {
        let transport = makeTransport()
        let menu = statusItemMenu(childID: childID, childTitle: childTitle)
        let item = customItem?(transport, icon, tooltip, menu) ?? makeItem(transport: transport, icon: icon, tooltip: tooltip, menu: menu)
        XCTAssertEqual(transport.addedRecords.count, 1)
        XCTAssertEqual(transport.addedRecords[0], StatusItemRecord(iconName: icon.name, tooltip: tooltip, menu: menu))
        beforeReply?(transport)
        XCTAssertFalse(item.isAvailable)
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
        var activated = 0, secondary = 0, actions: [String] = []
        item.onActivate = { activated += 1 }
        item.onSecondaryActivate = { secondary += 1 }
        item.onMenuAction = { actions.append($0) }
        transport.sendActivated()
        transport.sendSecondaryActivated()
        transport.sendMenuItem("open")
        transport.sendMenuItem(childID)
        extra?(transport)
        transport.sendMenuItem("disabled")
        transport.sendMenuItem("sep")
        transport.sendMenuItem("missing")
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(secondary, 1)
        XCTAssertEqual(actions, expected)
    }

    func checkUpdatesOnlyWhenAvailableAndChanged(initialTooltip: String?, newTooltip: String, expectedTooltip: String,
                                                 initialMenu: [PlatformStatusMenuItem], newMenu: [PlatformStatusMenuItem],
                                                 afterUpdates: ((Transport, PlatformStatusItem) -> Void)? = nil) {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: PlatformStatusIcon(name: "old"), tooltip: initialTooltip, menu: initialMenu)
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
        item.setIcon(PlatformStatusIcon(name: "new", isTemplate: false))
        item.setIcon(PlatformStatusIcon(name: "new", isTemplate: false))
        item.setTooltip(newTooltip)
        item.setTooltip(expectedTooltip)
        item.setMenu(newMenu)
        item.setMenu(newMenu)
        XCTAssertEqual(transport.modifiedRecords.count, 3)
        XCTAssertEqual(transport.modifiedRecords[0].iconName, "new")
        XCTAssertEqual(transport.modifiedRecords[1].tooltip, expectedTooltip)
        XCTAssertEqual(transport.modifiedRecords[2].menu, newMenu)
        afterUpdates?(transport, item)
    }

    func checkRestartReRegistersWithLatestPendingState() {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: PlatformStatusIcon(name: "old"), tooltip: nil, menu: [])
        transport.reply(at: 0, accepted: false)
        XCTAssertFalse(item.isAvailable)
        item.setIcon(PlatformStatusIcon(name: "new"))
        XCTAssertTrue(transport.modifiedRecords.isEmpty)
        XCTAssertEqual(transport.addedRecords.count, 1)
        transport.sendShellAvailable()
        XCTAssertEqual(transport.addedRecords.count, 2)
        XCTAssertEqual(transport.addedRecords[1].iconName, "new")
        transport.reply(at: 1, accepted: true)
        XCTAssertTrue(item.isAvailable)
        transport.sendShellAvailable()
        XCTAssertEqual(transport.addedRecords.count, replacesOnShellAvailable ? 3 : 2)
        XCTAssertEqual(item.isAvailable, !replacesOnShellAvailable)
        transport.sendShellLost()
        XCTAssertFalse(item.isAvailable)
        item.setTooltip("after restart")
        XCTAssertTrue(transport.modifiedRecords.isEmpty)
        transport.sendShellAvailable()
        XCTAssertEqual(transport.addedRecords.count, replacesOnShellAvailable ? 4 : 3)
        XCTAssertEqual(transport.addedRecords.last?.tooltip, "after restart")
    }

    func checkStaleRegistrationRepliesAcrossRestarts() {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: PlatformStatusIcon(name: "v1"), tooltip: nil, menu: [])
        transport.sendShellLost()
        item.setIcon(PlatformStatusIcon(name: "v2"))
        transport.reply(at: 0, accepted: true)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(transport.modifiedRecords.isEmpty)
        transport.sendShellAvailable()
        XCTAssertEqual(transport.addedRecords.count, 2)
        XCTAssertEqual(transport.addedRecords[1].iconName, "v2")
        transport.reply(at: 1, accepted: true)
        XCTAssertTrue(item.isAvailable)
        transport.reply(at: 0, accepted: false)
        XCTAssertTrue(item.isAvailable)
        item.setTooltip("still live")
        XCTAssertEqual(transport.modifiedRecords.map(\.tooltip), ["still live"])
    }

    func checkOldReplyCannotResolveNewPendingRegistration() {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: [])
        transport.sendShellLost()
        transport.sendShellAvailable()
        item.setTooltip("latest")
        transport.reply(at: 0, accepted: true)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(transport.modifiedRecords.isEmpty)
        transport.reply(at: 1, accepted: true)
        XCTAssertTrue(item.isAvailable)
        XCTAssertEqual(transport.modifiedRecords.map(\.tooltip), ["latest"])
    }

    func checkOnlyFirstReplyResolvesEachRegistration() {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: [])
        transport.reply(at: 0, accepted: true)
        transport.reply(at: 0, accepted: false)
        XCTAssertTrue(item.isAvailable)
        transport.sendShellLost()
        transport.sendShellAvailable()
        transport.reply(at: 1, accepted: false)
        transport.reply(at: 1, accepted: true)
        XCTAssertFalse(item.isAvailable)
    }

    func checkPendingMutationsFlushOnlyWhenAccepted() {
        let acceptedTransport = makeTransport()
        let accepted = makeItem(transport: acceptedTransport, icon: PlatformStatusIcon(name: "old"), tooltip: nil, menu: [])
        accepted.setIcon(PlatformStatusIcon(name: "new"))
        accepted.setTooltip("ready")
        XCTAssertTrue(acceptedTransport.modifiedRecords.isEmpty)
        acceptedTransport.reply(at: 0, accepted: true)
        XCTAssertEqual(acceptedTransport.modifiedRecords.count, 1)
        XCTAssertEqual(acceptedTransport.modifiedRecords[0].iconName, "new")
        XCTAssertEqual(acceptedTransport.modifiedRecords[0].tooltip, "ready")
        XCTAssertTrue(accepted.isAvailable)

        let rejectedTransport = makeTransport()
        let rejected = makeItem(transport: rejectedTransport, icon: PlatformStatusIcon(name: "old"), tooltip: nil, menu: [])
        rejected.setIcon(PlatformStatusIcon(name: "new"))
        rejectedTransport.reply(at: 0, accepted: false)
        XCTAssertFalse(rejected.isAvailable)
        XCTAssertTrue(rejectedTransport.modifiedRecords.isEmpty)
    }

    func checkInputRequiresActiveRegistration(extraInput: ((Transport) throws -> Void)? = nil, expected: [String]) throws {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: statusItemMenu())
        var actions: [String] = []
        item.onActivate = { actions.append("primary") }
        item.onSecondaryActivate = { actions.append("secondary") }
        item.onMenuAction = { actions.append($0) }
        func sendInput() throws {
            transport.sendActivated()
            transport.sendSecondaryActivated()
            transport.sendMenuItem("open")
            try extraInput?(transport)
        }
        try sendInput()
        transport.reply(at: 0, accepted: true)
        transport.sendShellLost()
        try sendInput()
        transport.sendShellAvailable()
        try sendInput()
        XCTAssertTrue(actions.isEmpty)
        transport.reply(at: 1, accepted: true)
        try withExtendedLifetime(item) { try sendInput() }
        XCTAssertEqual(actions, expected)
    }

    func checkDeinitRemovesRegistrationOnce(afterRemove: ((Transport) -> Void)? = nil) {
        let transport = makeTransport()
        var item: DesktopStatusItem<Descriptor>? = makeItem(transport: transport, icon: nil, tooltip: nil, menu: statusItemMenu())
        transport.reply(at: 0, accepted: true)
        XCTAssertEqual(item?.isAvailable, true)
        item = nil
        XCTAssertEqual(transport.removeCount, 1)
        XCTAssertEqual(transport.cancelledObservations, 1)
        afterRemove?(transport)
    }

    func checkRepeatedRemovalIsIdempotentAndIgnoresEvents(acceptFirst: Bool, afterRemove: ((Transport) -> Void)? = nil) {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: statusItemMenu())
        if acceptFirst { transport.reply(at: 0, accepted: true) } else { item.setTooltip("pending") }
        var actions = 0
        item.onMenuAction = { _ in actions += 1 }
        item.remove()
        item.remove()
        XCTAssertEqual(transport.removeCount, 1)
        XCTAssertEqual(transport.cancelledObservations, 1)
        afterRemove?(transport)
        if !acceptFirst { transport.reply(at: 0, accepted: true) }
        transport.sendMenuItem("open")
        transport.sendShellAvailable()
        item.setIcon(PlatformStatusIcon(name: "after"))
        XCTAssertFalse(item.isAvailable)
        XCTAssertEqual(actions, 0)
        XCTAssertEqual(transport.addedRecords.count, 1)
        XCTAssertTrue(transport.modifiedRecords.isEmpty)
    }
}
