import DesktopTestFixtures
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsStatusItemTests: XCTestCase, StatusItemChecks {
    let replacesOnShellAvailable = true

    final class Transport: WindowsTrayTransport, StatusItemTransportSpy {
        let log = StatusItemLog<WindowsTrayIconDescriptor, WindowsTrayEvent>()
        var removedIDs: [UInt32] = []
        var addedRecords: [StatusItemRecord] { log.additions.map { StatusItemRecord(iconName: $0.iconName, tooltip: $0.tooltip, menu: $0.menu) } }
        var modifiedRecords: [StatusItemRecord] { log.modifications.map { StatusItemRecord(iconName: $0.iconName, tooltip: $0.tooltip, menu: $0.menu) } }
        var removeCount: Int { log.removes }
        var cancelledObservations: Int { log.cancelledObservations }
        func add(_ item: WindowsTrayIconDescriptor, reply: @escaping (Bool) -> Void) { log.add(item, reply: reply) }
        func modify(_ item: WindowsTrayIconDescriptor) { log.modify(item) }
        func remove(id: UInt32) { removedIDs.append(id); log.remove() }
        func observe(_ handler: @escaping (WindowsTrayEvent) -> Void) -> PlatformObservation { log.observe(handler) }
        func reply(at index: Int, accepted: Bool) { log.reply(at: index, accepted: accepted) }
        func sendActivated() { log.send(.activated) }
        func sendSecondaryActivated() { log.send(.secondaryActivated) }
        func sendMenuItem(_ id: String) { log.send(.menuItem(id)) }
        func sendShellAvailable() { log.send(.taskbarCreated) }
        func sendShellLost() { log.send(.shellLost) }
    }

    private final class Explorer: WindowsTrayTransport {
        private(set) var icon: WindowsTrayIconDescriptor?
        private var replies: [() -> Void] = []
        private var handler: ((WindowsTrayEvent) -> Void)?

        func add(_ item: WindowsTrayIconDescriptor, reply: @escaping (Bool) -> Void) {
            let accepted = icon == nil
            if accepted { icon = item }
            replies.append { reply(accepted) }
        }

        func modify(_ item: WindowsTrayIconDescriptor) { if icon != nil { icon = item } }
        func remove(id: UInt32) { icon = nil }
        func observe(_ handler: @escaping (WindowsTrayEvent) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation {}
        }

        func createTaskbar(keepingIcon: Bool) {
            if !keepingIcon { icon = nil }
            handler?(.taskbarCreated)
        }

        func reply() { while !replies.isEmpty { replies.removeFirst()() } }
    }

    func makeTransport() -> Transport { Transport() }

    func makeItem(transport: Transport, icon: PlatformStatusIcon?, tooltip: String?, menu: [PlatformStatusMenuItem]) -> DesktopStatusItem<WindowsTrayIconDescriptor> {
        WindowsStatusItem(transport: transport, id: 9, title: "Telegram", icon: icon, tooltip: tooltip, menu: menu)
    }

    func testDisabledSubmenuIgnoresChildActions() throws {
        try checkDisabledSubmenu(childID: "mute_1h", childTitle: "1 hour") { transport in
            let old = try XCTUnwrap(transport.log.additions.first?.commands.first { $0.itemID == "mute_1h" })
            transport.log.send(.menuCommand(old.commandID))
            XCTAssertEqual(transport.log.modifications.last?.commands, [])
        }
    }

    func testRegistersAndDispatchesActivationAndMenuCommands() {
        var commandByItem: [String: UInt32] = [:]
        checkActivationAndMenu(
            icon: PlatformStatusIcon(name: "tray_main", isTemplate: true),
            tooltip: "Telegram Desktop",
            childID: "mute_1h",
            childTitle: "1 hour",
            customItem: { transport, icon, tooltip, menu in
                WindowsStatusItem(transport: transport, id: 42, title: "Telegram", icon: icon, tooltip: tooltip, menu: menu)
            },
            beforeReply: { transport in
                XCTAssertEqual(transport.log.additions[0].id, 42)
                XCTAssertTrue(transport.log.additions[0].isTemplate)
                XCTAssertEqual(transport.log.additions[0].commands.map(\.itemID), ["open", "mute", "mute_1h"])
                commandByItem = Dictionary(uniqueKeysWithValues: transport.log.additions[0].commands.map { ($0.itemID, $0.commandID) })
            },
            extra: { transport in
                transport.log.send(.menuCommand(commandByItem["open"]!))
                transport.log.send(.menuCommand(commandByItem["mute_1h"]!))
                transport.log.send(.menuCommand(999))
                transport.sendMenuItem("mute")
            },
            expected: ["open", "mute_1h", "open", "mute_1h", "mute"]
        )
    }

    func testTooltipSanitizesNulAndTruncatesAtUTF16Boundary() {
        let raw = "T\0e" + String(repeating: "a", count: 126) + "🦋"
        let sanitized = WindowsTrayTooltip.sanitize(raw)
        XCTAssertFalse(sanitized.contains("\0"))
        XCTAssertLessThanOrEqual(sanitized.utf16.count, WindowsTrayTooltip.maxUTF16Units)
        XCTAssertEqual(WindowsTrayTooltip.sanitize(String(repeating: "a", count: 126) + "🦋"), String(repeating: "a", count: 126))
        XCTAssertEqual(WindowsTrayTooltip.sanitize(nil), "")
        XCTAssertEqual(WindowsTrayTooltip.sanitize("hi\0there"), "hithere")
    }

    func testUpdatesOnlyWhenAvailableAndChangedAndDropsStaleMenuCommands() {
        checkUpdatesOnlyWhenAvailableAndChanged(
            initialTooltip: "one",
            newTooltip: "two\0!",
            expectedTooltip: "two!",
            initialMenu: [PlatformStatusMenuItem(id: "first", title: "First")],
            newMenu: [PlatformStatusMenuItem(id: "second", title: "Second")]
        ) { transport, item in
            XCTAssertFalse(transport.log.modifications[0].isTemplate)
            let firstCommand = transport.log.additions[0].commands[0].commandID
            let secondCommand = transport.log.modifications[2].commands[0].commandID
            XCTAssertEqual(transport.log.modifications[2].commands.map(\.itemID), ["second"])
            XCTAssertNotEqual(secondCommand, firstCommand)
            var actions: [String] = []
            item.onMenuAction = { actions.append($0) }
            transport.log.send(.menuCommand(firstCommand))
            transport.sendMenuItem("first")
            XCTAssertTrue(actions.isEmpty)
            transport.log.send(.menuCommand(secondCommand))
            XCTAssertEqual(actions, ["second"])
        }
    }

    func testTaskbarCreatedDuringObservationStartsOnlyOneRegistration() {
        let transport = makeTransport()
        transport.log.eventOnObserve = .taskbarCreated
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: [])
        XCTAssertEqual(transport.log.additions.count, 1)
        item.setTooltip("ready")
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
        XCTAssertEqual(transport.log.modifications.map(\.tooltip), ["ready"])
    }

    func testShellLossDuringObservationWaitsForTheNextTaskbar() {
        let transport = makeTransport()
        transport.log.eventOnObserve = .shellLost
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: [])
        XCTAssertTrue(transport.log.additions.isEmpty)
        item.setTooltip("waiting")
        transport.sendShellAvailable()
        XCTAssertEqual(transport.log.additions.map(\.tooltip), ["waiting"])
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
    }

    func testOnlyTheFirstReplyResolvesEachRegistration() { checkOnlyFirstReplyResolvesEachRegistration() }

    func testEveryTaskbarMessageLeavesOneWorkingIcon() {
        for (isRegistered, messages) in [(true, [false]), (true, [true]), (true, [false, true]), (false, [true])] {
            let explorer = Explorer()
            let item = WindowsStatusItem(transport: explorer, id: 1, title: "Telegram", tooltip: "before")
            if isRegistered { explorer.reply() }
            messages.forEach(explorer.createTaskbar)
            item.setTooltip("after")
            explorer.reply()
            XCTAssertTrue(item.isAvailable)
            XCTAssertEqual(explorer.icon?.tooltip, "after")
        }
    }

    func testTaskbarRestartReRegistersWithLatestPendingState() { checkRestartReRegistersWithLatestPendingState() }

    func testRemovalDuringTaskbarRecreationCancelsReAdd() {
        let transport = makeTransport()
        let item = makeItem(transport: transport, icon: nil, tooltip: nil, menu: [])
        transport.reply(at: 0, accepted: true)
        transport.log.onRemove = { [weak item] in item?.remove() }
        transport.sendShellAvailable()
        XCTAssertEqual(transport.log.additions.count, 1)
        XCTAssertFalse(item.isAvailable)
    }

    func testStaleRegistrationRepliesAreIgnoredAcrossShellRestarts() { checkStaleRegistrationRepliesAcrossRestarts() }
    func testOldReplyCannotResolvePendingRegistration() { checkOldReplyCannotResolveNewPendingRegistration() }
    func testPendingMutationsFlushOnceAcceptedAndNotWhenRejected() { checkPendingMutationsFlushOnlyWhenAccepted() }

    func testInputRequiresAnActiveRegistration() throws {
        try checkInputRequiresActiveRegistration(extraInput: { transport in
            let command = try XCTUnwrap(transport.log.additions.first?.commands.first)
            transport.log.send(.menuCommand(command.commandID))
        }, expected: ["primary", "secondary", "open", "open"])
    }

    func testDeinitRemovesRegistrationOnce() {
        checkDeinitRemovesRegistrationOnce { XCTAssertEqual($0.removedIDs, [9]) }
    }

    func testRepeatedRemovalIsIdempotentAndIgnoresLateEvents() {
        checkRepeatedRemovalIsIdempotentAndIgnoresEvents(acceptFirst: false) { XCTAssertEqual($0.removedIDs, [9]) }
    }
}
