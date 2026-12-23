import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsStatusItemTests: XCTestCase {
    private final class Transport: WindowsTrayTransport {
        var additions: [WindowsTrayIconDescriptor] = []
        var replies: [(Bool) -> Void] = []
        var modifications: [WindowsTrayIconDescriptor] = []
        var removedIDs: [UInt32] = []
        var observers: [(WindowsTrayEvent) -> Void] = []
        var cancelledObservations = 0
        var eventOnObserve: WindowsTrayEvent?
        var onRemove: (() -> Void)?

        func add(_ item: WindowsTrayIconDescriptor, reply: @escaping (Bool) -> Void) {
            additions.append(item)
            replies.append(reply)
        }

        func modify(_ item: WindowsTrayIconDescriptor) {
            modifications.append(item)
        }

        func remove(id: UInt32) {
            removedIDs.append(id)
            onRemove?()
        }

        func observe(_ handler: @escaping (WindowsTrayEvent) -> Void) -> PlatformObservation {
            observers.append(handler)
            if let event = eventOnObserve { handler(event) }
            return PlatformBlockObservation { [weak self] in
                self?.cancelledObservations += 1
            }
        }

        func reply(at index: Int, accepted: Bool) {
            replies[index](accepted)
        }

        func send(_ event: WindowsTrayEvent) {
            observers.forEach { $0(event) }
        }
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

        func modify(_ item: WindowsTrayIconDescriptor) {
            if icon != nil { icon = item }
        }

        func remove(id: UInt32) { icon = nil }

        func observe(_ handler: @escaping (WindowsTrayEvent) -> Void) -> PlatformObservation {
            self.handler = handler
            return PlatformBlockObservation {}
        }

        func createTaskbar(keepingIcon: Bool) {
            if !keepingIcon { icon = nil }
            handler?(.taskbarCreated)
        }

        func reply() {
            while !replies.isEmpty { replies.removeFirst()() }
        }
    }

    private func sampleMenu() -> [PlatformStatusMenuItem] {
        [
            PlatformStatusMenuItem(id: "open", title: "Open"),
            .separator(id: "sep"),
            PlatformStatusMenuItem(
                id: "mute",
                title: "Mute",
                isChecked: true,
                children: [PlatformStatusMenuItem(id: "mute_1h", title: "1 hour")]
            ),
            PlatformStatusMenuItem(id: "disabled", title: "Disabled", isEnabled: false),
        ]
    }

    func testDisabledSubmenuIgnoresChildActions() throws {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 1, title: "Telegram", menu: sampleMenu())
        transport.reply(at: 0, accepted: true)
        var actions: [String] = []
        item.onMenuAction = { actions.append($0) }
        let child = PlatformStatusMenuItem(id: "mute_1h", title: "1 hour")
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", isEnabled: false, children: [child])])
        let old = try XCTUnwrap(transport.additions.first?.commands.first { $0.itemID == "mute_1h" })
        transport.send(.menuCommand(old.commandID))
        XCTAssertEqual(transport.modifications.last?.commands, [])
        transport.send(.menuItem("mute_1h"))
        XCTAssertEqual(actions, [])
        item.setMenu([PlatformStatusMenuItem(id: "mute", title: "Mute", children: [child])])
        transport.send(.menuItem("mute_1h"))
        XCTAssertEqual(actions, ["mute_1h"])
    }

    func testRegistersAndDispatchesActivationAndMenuCommands() {
        let transport = Transport()
        let item = WindowsStatusItem(
            transport: transport,
            id: 42,
            title: "Telegram",
            icon: PlatformStatusIcon(name: "tray_main", isTemplate: true),
            tooltip: "Telegram Desktop",
            menu: sampleMenu()
        )
        XCTAssertEqual(transport.additions.count, 1)
        XCTAssertEqual(transport.additions[0].id, 42)
        XCTAssertEqual(transport.additions[0].iconName, "tray_main")
        XCTAssertTrue(transport.additions[0].isTemplate)
        XCTAssertEqual(transport.additions[0].tooltip, "Telegram Desktop")
        XCTAssertEqual(transport.additions[0].commands.map(\.itemID), ["open", "mute", "mute_1h"])
        XCTAssertFalse(item.isAvailable)

        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)

        var activated = 0
        var secondary = 0
        var actions: [String] = []
        item.onActivate = { activated += 1 }
        item.onSecondaryActivate = { secondary += 1 }
        item.onMenuAction = { actions.append($0) }

        transport.send(.activated)
        transport.send(.secondaryActivated)
        let commandByItem = Dictionary(uniqueKeysWithValues: transport.additions[0].commands.map { ($0.itemID, $0.commandID) })
        transport.send(.menuCommand(commandByItem["open"]!))
        transport.send(.menuCommand(commandByItem["mute_1h"]!))
        transport.send(.menuCommand(999))
        transport.send(.menuItem("mute"))
        transport.send(.menuItem("disabled"))
        transport.send(.menuItem("sep"))
        transport.send(.menuItem("missing"))

        XCTAssertEqual(activated, 1)
        XCTAssertEqual(secondary, 1)
        XCTAssertEqual(actions, ["open", "mute_1h", "mute"])
    }

    func testTooltipSanitizesNulAndTruncatesAtUTF16Boundary() {
        let prefix = String(repeating: "a", count: 126)
        let raw = "T\0e" + prefix + "🦋"
        let sanitized = WindowsTrayTooltip.sanitize(raw)
        XCTAssertFalse(sanitized.contains("\0"))
        XCTAssertLessThanOrEqual(sanitized.utf16.count, WindowsTrayTooltip.maxUTF16Units)

        let boundary = String(repeating: "a", count: 126) + "🦋"
        XCTAssertEqual(WindowsTrayTooltip.sanitize(boundary), String(repeating: "a", count: 126))
        XCTAssertEqual(WindowsTrayTooltip.sanitize(nil), "")
        XCTAssertEqual(WindowsTrayTooltip.sanitize("hi\0there"), "hithere")
    }

    func testUpdatesOnlyWhenAvailableAndChangedAndDropsStaleMenuCommands() {
        let transport = Transport()
        let item = WindowsStatusItem(
            transport: transport,
            id: 7,
            title: "Telegram",
            icon: PlatformStatusIcon(name: "old"),
            tooltip: "one",
            menu: [PlatformStatusMenuItem(id: "first", title: "First")]
        )
        transport.reply(at: 0, accepted: true)
        let firstCommand = transport.additions[0].commands[0].commandID

        item.setIcon(PlatformStatusIcon(name: "new", isTemplate: false))
        item.setIcon(PlatformStatusIcon(name: "new", isTemplate: false))
        item.setTooltip("two\0!")
        item.setTooltip("two!")
        item.setMenu([PlatformStatusMenuItem(id: "second", title: "Second")])
        item.setMenu([PlatformStatusMenuItem(id: "second", title: "Second")])

        XCTAssertEqual(transport.modifications.count, 3)
        XCTAssertEqual(transport.modifications[0].iconName, "new")
        XCTAssertFalse(transport.modifications[0].isTemplate)
        XCTAssertEqual(transport.modifications[1].tooltip, "two!")
        XCTAssertEqual(transport.modifications[2].commands.map(\.itemID), ["second"])

        let secondCommand = transport.modifications[2].commands[0].commandID
        XCTAssertNotEqual(secondCommand, firstCommand)
        var actions: [String] = []
        item.onMenuAction = { actions.append($0) }
        transport.send(.menuCommand(firstCommand))
        transport.send(.menuItem("first"))
        XCTAssertTrue(actions.isEmpty)
        transport.send(.menuCommand(secondCommand))
        XCTAssertEqual(actions, ["second"])
    }

    func testTaskbarCreatedDuringObservationStartsOnlyOneRegistration() {
        let transport = Transport()
        transport.eventOnObserve = .taskbarCreated
        let item = WindowsStatusItem(transport: transport, id: 1, title: "Telegram")
        XCTAssertEqual(transport.additions.count, 1)
        item.setTooltip("ready")
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
        XCTAssertEqual(transport.modifications.map(\.tooltip), ["ready"])
    }

    func testShellLossDuringObservationWaitsForTheNextTaskbar() {
        let transport = Transport()
        transport.eventOnObserve = .shellLost
        let item = WindowsStatusItem(transport: transport, id: 1, title: "Telegram")
        XCTAssertTrue(transport.additions.isEmpty)
        item.setTooltip("waiting")
        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.map(\.tooltip), ["waiting"])
        transport.reply(at: 0, accepted: true)
        XCTAssertTrue(item.isAvailable)
    }

    func testOnlyTheFirstReplyResolvesEachRegistration() {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 1, title: "Telegram")
        transport.reply(at: 0, accepted: true)
        transport.reply(at: 0, accepted: false)
        XCTAssertTrue(item.isAvailable)
        transport.send(.shellLost)
        transport.send(.taskbarCreated)
        transport.reply(at: 1, accepted: false)
        transport.reply(at: 1, accepted: true)
        XCTAssertFalse(item.isAvailable)
    }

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

    func testTaskbarRestartReRegistersWithLatestPendingState() {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 1, title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        transport.reply(at: 0, accepted: false)
        XCTAssertFalse(item.isAvailable)

        item.setIcon(PlatformStatusIcon(name: "new"))
        XCTAssertTrue(transport.modifications.isEmpty)

        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.count, 2)
        XCTAssertEqual(transport.additions[1].iconName, "new")

        transport.reply(at: 1, accepted: true)
        XCTAssertTrue(item.isAvailable)
        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.count, 3)
        XCTAssertFalse(item.isAvailable)

        transport.send(.shellLost)
        XCTAssertFalse(item.isAvailable)
        item.setTooltip("after restart")
        XCTAssertTrue(transport.modifications.isEmpty)

        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.count, 4)
        XCTAssertEqual(transport.additions.last?.tooltip, "after restart")
    }

    func testRemovalDuringTaskbarRecreationCancelsReAdd() {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 3, title: "Telegram")
        transport.reply(at: 0, accepted: true)
        transport.onRemove = { [weak item] in item?.remove() }
        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.count, 1)
        XCTAssertFalse(item.isAvailable)
    }

    func testStaleRegistrationRepliesAreIgnoredAcrossShellRestarts() {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 9, title: "Telegram", icon: PlatformStatusIcon(name: "v1"))

        transport.send(.shellLost)
        item.setIcon(PlatformStatusIcon(name: "v2"))
        transport.reply(at: 0, accepted: true)
        XCTAssertFalse(item.isAvailable)
        XCTAssertTrue(transport.modifications.isEmpty)

        transport.send(.taskbarCreated)
        XCTAssertEqual(transport.additions.count, 2)
        XCTAssertEqual(transport.additions[1].iconName, "v2")
        transport.reply(at: 1, accepted: true)
        XCTAssertTrue(item.isAvailable)

        transport.reply(at: 0, accepted: false)
        XCTAssertTrue(item.isAvailable)

        item.setTooltip("still live")
        XCTAssertEqual(transport.modifications.count, 1)
        XCTAssertEqual(transport.modifications[0].tooltip, "still live")
    }

    func testPendingMutationsFlushOnceAcceptedAndNotWhenRejected() {
        let acceptedTransport = Transport()
        let accepted = WindowsStatusItem(transport: acceptedTransport, id: 1, title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        accepted.setIcon(PlatformStatusIcon(name: "new"))
        accepted.setTooltip("ready")
        XCTAssertTrue(acceptedTransport.modifications.isEmpty)
        acceptedTransport.reply(at: 0, accepted: true)
        XCTAssertEqual(acceptedTransport.modifications.count, 1)
        XCTAssertEqual(acceptedTransport.modifications[0].iconName, "new")
        XCTAssertEqual(acceptedTransport.modifications[0].tooltip, "ready")

        let rejectedTransport = Transport()
        let rejected = WindowsStatusItem(transport: rejectedTransport, id: 2, title: "Telegram", icon: PlatformStatusIcon(name: "old"))
        rejected.setIcon(PlatformStatusIcon(name: "new"))
        rejectedTransport.reply(at: 0, accepted: false)
        XCTAssertFalse(rejected.isAvailable)
        XCTAssertTrue(rejectedTransport.modifications.isEmpty)
    }

    func testInputRequiresAnActiveRegistration() throws {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 9, title: "Telegram", menu: sampleMenu())
        var actions: [String] = []
        item.onActivate = { actions.append("primary") }
        item.onSecondaryActivate = { actions.append("secondary") }
        item.onMenuAction = { actions.append($0) }
        let command = try XCTUnwrap(transport.additions.first?.commands.first)

        func sendInput() {
            transport.send(.activated)
            transport.send(.secondaryActivated)
            transport.send(.menuItem("open"))
            transport.send(.menuCommand(command.commandID))
        }

        sendInput()
        transport.reply(at: 0, accepted: true)
        transport.send(.shellLost)
        sendInput()
        transport.send(.taskbarCreated)
        sendInput()
        XCTAssertTrue(actions.isEmpty)
        transport.reply(at: 1, accepted: true)
        withExtendedLifetime(item) { sendInput() }
        XCTAssertEqual(actions, ["primary", "secondary", "open", "open"])
    }

    func testDeinitRemovesRegistrationOnce() {
        let transport = Transport()
        var item: WindowsStatusItem? = WindowsStatusItem(transport: transport, id: 9, title: "Telegram", menu: sampleMenu())
        transport.reply(at: 0, accepted: true)
        XCTAssertEqual(item?.isAvailable, true)
        item = nil
        XCTAssertEqual(transport.removedIDs, [9])
    }

    func testRepeatedRemovalIsIdempotentAndIgnoresLateEvents() {
        let transport = Transport()
        let item = WindowsStatusItem(transport: transport, id: 5, title: "Telegram", menu: sampleMenu())
        var actions = 0
        item.onMenuAction = { _ in actions += 1 }
        item.remove()
        item.remove()

        XCTAssertEqual(transport.removedIDs, [5])
        XCTAssertEqual(transport.cancelledObservations, 1)
        transport.reply(at: 0, accepted: true)
        transport.send(.menuItem("open"))
        transport.send(.taskbarCreated)
        item.setIcon(PlatformStatusIcon(name: "after"))
        XCTAssertFalse(item.isAvailable)
        XCTAssertEqual(actions, 0)
        XCTAssertEqual(transport.additions.count, 1)
        XCTAssertTrue(transport.modifications.isEmpty)
    }
}
