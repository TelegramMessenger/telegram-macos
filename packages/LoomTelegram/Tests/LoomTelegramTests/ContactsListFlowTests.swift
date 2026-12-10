import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ContactsListFlowTests: XCTestCase {
    private enum LegacyBehavior {
        static let lifecycle = "Subscribe to contacts and presences on appearance and dispose on disappearance."
        static let rows = "Show visible contacts once each, excluding the account itself, in last-seen or localized name order. Update rows when contacts, presences, hidden chats or appearance change."
        static let selection = "Peer locations select the corresponding row. A cleared location deselects, and a thread leaves selection alone."
        static let validation = "A pending navigation action can reject a contact and present its own error. An accepted contact runs the action's acceptance callback."
        static let open = "A new contact refreshes the global location and opens its chat. Selecting the same contact invokes a pending action on that chat."
        static let keyboard = "Option-arrow and Control-Tab choose contacts in list order, validate before opening, and reveal the selected row at the legacy viewport edge."
        static let lastSeen = "Last seen minutes advance every minute while the list is visible, online ends when its time passes, and fresh contacts restart the clock."
    }

    func testLastSeenAdvancesEveryMinuteAndFreshDataRestartsTheClock() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publishPresences(now: 10_000, ["42": 10_000 - 90, "17": 10_000 + 30])
        XCTAssertEqual(screen.status("42"), "last seen 1 minutes ago")
        XCTAssertEqual(screen.status("17"), "online")
        XCTAssertEqual(screen.tickArguments.last?[2], .int(10_000))
        XCTAssertEqual(screen.tickArguments.last?[3], .bool(true))

        screen.tick(1)
        XCTAssertEqual(screen.status("42"), "last seen 2 minutes ago", LegacyBehavior.lastSeen)
        XCTAssertEqual(screen.status("17"), "just now")

        screen.tick(59)
        XCTAssertEqual(screen.status("42"), "last seen 1 hours ago")

        screen.publishPresences(now: 20_000, ["42": 20_000 - 150])
        XCTAssertEqual(screen.tickArguments.last?[2], .int(20_000))
        XCTAssertEqual(screen.status("42"), "last seen 2 minutes ago")

        screen.setVisible(false)
        XCTAssertEqual(screen.tickArguments.last?[3], .bool(false))
    }

    func testContactSubscriptionGatesOnVisibilityAndRetainsRowsUntilFreshDataArrives() throws {
        let screen = try Screen()
        XCTAssertEqual(screen.subscriptions, [false])
        XCTAssertEqual(screen.rowIDs, [])
        XCTAssertEqual(screen.ready, .bool(false))

        screen.setVisible(true)
        screen.publish(["42", "17"])
        XCTAssertEqual(screen.subscriptions, [false, true])
        XCTAssertEqual(screen.rowIDs, ["42", "17"])
        XCTAssertEqual(screen.ready, .bool(true))

        screen.setVisible(false)
        try screen.tap("42")
        XCTAssertEqual(screen.stops, 1, LegacyBehavior.lifecycle)
        XCTAssertEqual(screen.rowIDs, ["42", "17"])
        XCTAssertTrue(screen.calls.isEmpty)

        screen.setVisible(true)
        screen.publish([])
        XCTAssertEqual(screen.subscriptions, [false, true, false, true])
        XCTAssertEqual(screen.rowIDs, [])
        XCTAssertEqual(screen.ready, .bool(true))
    }

    func testPresenceAndNameOrderUpdatesAndRemovedContactsReplaceTheList() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17", "5"], statuses: ["Online", "Recently", "Yesterday"])
        XCTAssertEqual(screen.rowIDs, ["42", "17", "5"])
        XCTAssertEqual(screen.status("42"), "Online")

        screen.publish(["17", "42", "5"], statuses: ["Online", "Last seen just now", "Yesterday"])
        XCTAssertEqual(screen.rowIDs, ["17", "42", "5"])
        XCTAssertEqual(screen.status("42"), "Last seen just now")

        screen.publish(["5", "42"])
        XCTAssertEqual(screen.rowIDs, ["5", "42"], LegacyBehavior.rows)
        XCTAssertNil(screen.status("17"))
    }

    func testGlobalPeerSelectsAndClearsWithoutOpeningOrInvokingAnything() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17"])
        screen.selectGlobally("17")
        XCTAssertEqual(screen.selected, "17")
        XCTAssertEqual(screen.foreground("17"), .token("accentText"))
        XCTAssertTrue(screen.calls.isEmpty)

        screen.selectGlobally("")
        XCTAssertEqual(screen.selected, "", LegacyBehavior.selection)
        XCTAssertEqual(screen.foreground("17"), .token("text"))
        XCTAssertTrue(screen.calls.isEmpty)
    }

    func testThreadKeepsLocalSelectionAndRepeatedGlobalLocationRestoresIt() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17"])
        screen.selectGlobally("17")
        try screen.tap("42")
        try screen.accept()
        XCTAssertEqual(screen.selected, "42")

        screen.selectGlobally(nil, thread: true)
        XCTAssertEqual(screen.selected, "42", LegacyBehavior.selection)

        screen.selectGlobally("17")
        XCTAssertEqual(screen.selected, "17")
        try screen.tap("42")
        try screen.accept()
        screen.selectGlobally("17")
        XCTAssertEqual(screen.selected, "17")
    }

    func testClickWaitsForModalValidationThenRefreshesGlobalSelectionAndOpensChat() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17"])
        try screen.tap("42")
        XCTAssertEqual(screen.calls, [.validate(["42"], "")])
        XCTAssertEqual(screen.selected, "")

        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["42"], ""), .refresh, .open("42")], LegacyBehavior.open)
        XCTAssertEqual(screen.selected, "42")
    }

    func testRejectedContactLeavesExistingSelectionAndDoesNotNavigate() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17"])
        screen.selectGlobally("17")
        try screen.tap("42")
        screen.reject()
        XCTAssertEqual(screen.calls, [.validate(["42"], "")], LegacyBehavior.validation)
        XCTAssertEqual(screen.selected, "17")
    }

    func testAlreadySelectedContactInvokesPendingActionWithoutOpeningSecondChat() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["17"])
        screen.selectGlobally("17")
        try screen.tap("17")
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["17"], ""), .reselect])
        XCTAssertEqual(screen.selected, "17")
    }

    func testKeyboardSelectionWrapsOrClampsAndRevealsOnlyAcceptedContacts() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17", "5"])
        screen.move(-1, wraps: true)
        XCTAssertTrue(screen.calls.isEmpty)

        screen.move(1, wraps: true)
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["42", "17", "5"], "top"), .refresh, .open("42"), .reveal("42", "top")], LegacyBehavior.keyboard)
        XCTAssertEqual(screen.selected, "42")

        screen.calls.removeAll()
        screen.move(-1, wraps: true)
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["5", "17", "42"], "bottom"), .refresh, .open("5"), .reveal("5", "bottom")])
        XCTAssertEqual(screen.selected, "5")

        screen.calls.removeAll()
        screen.move(1, wraps: false)
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["5"], "top"), .reselect, .reveal("5", "top")])

        screen.calls.removeAll()
        screen.move(-1, wraps: false)
        screen.reject()
        XCTAssertEqual(screen.calls, [.validate(["17", "42"], "bottom")])
        XCTAssertEqual(screen.selected, "5")

        screen.calls.removeAll()
        screen.selectGlobally("")
        screen.move(-1, wraps: false)
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["5", "17", "42"], "bottom"), .refresh, .open("5"), .reveal("5", "bottom")])
    }

    func testNavigationReplyAfterLeavingTabDoesNotOpenAChat() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42"])
        try screen.tap("42")
        screen.setVisible(false)
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["42"], "")])
        XCTAssertEqual(screen.selected, "")
    }

    func testKeyboardValidationCanSkipARejectedContact() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17", "5"])
        screen.move(1, wraps: true)
        try screen.accept(candidate: 1)
        XCTAssertEqual(screen.calls, [.validate(["42", "17", "5"], "top"), .refresh, .open("17"), .reveal("17", "top")])
        XCTAssertEqual(screen.selected, "17")
    }

    func testRemovedContactCannotOpenFromAStaleValidation() throws {
        let screen = try Screen()
        screen.setVisible(true)
        screen.publish(["42", "17"])
        try screen.tap("42")
        screen.publish(["17"])
        try screen.accept()
        XCTAssertEqual(screen.calls, [.validate(["42"], "")])
        XCTAssertEqual(screen.selected, "")
    }

    private final class Screen {
        enum Call: Equatable {
            case validate([String], String)
            case refresh
            case open(String)
            case reselect
            case reveal(String, String)
        }

        private final class Fixture {
            var subscriptions: [Bool] = []
            var stops = 0
            var rows: ((Value) -> Void)?
            var selection: ((Value) -> Void)?
            var selectionRevision = 0
            var validation: (arguments: [Value], call: LoomCall)?
            var calls: [Call] = []
            var tickArguments: [[Value]] = []
            var tick: ((Value) -> Void)?
        }

        private let fixture = Fixture()
        private let runtime: LoomRuntime

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/contacts.list.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let fixture = self.fixture
            libraries.implementSource("contactsList.rows") { args, _, update in
                let visible = args[0].isTruthy
                fixture.subscriptions.append(visible)
                guard visible else { return {} }
                fixture.rows = update
                return {
                    fixture.stops += 1
                    fixture.rows = nil
                }
            }
            libraries.implementSource("contactsList.selection") { _, _, update in
                fixture.selection = update
                return { fixture.selection = nil }
            }
            libraries.implementAction("contactsList.validate") { args, call in
                fixture.calls.append(.validate(args[0].asList?.map(\.text) ?? [], args[2].text))
                fixture.validation = (args, call)
            }
            libraries.implementSource("time.tick") { args, call, update in
                fixture.tickArguments.append(args)
                if call.previous?[2] != args[2] { update(.int(0)) }
                fixture.tick = args[3].isTruthy ? update : nil
                return { fixture.tick = nil }
            }
            libraries.implementAction("contactsList.refreshSelection") { _, _ in fixture.calls.append(.refresh) }
            libraries.implementAction("contactsList.reselect") { _, _ in fixture.calls.append(.reselect) }
            libraries.implementAction("navigate.chat") { args, _ in fixture.calls.append(.open(args[0].text)) }
            libraries.implementAction("ui.revealMinimal") { args, _ in
                fixture.calls.append(.reveal(args[0].text, args[1].text))
            }
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let strings = [
                "Peer.Status.online": "online", "Peer.Status.justNow": "just now",
                "Peer.Status.minAgo_other": "last seen %d minutes ago", "LastSeen.HoursAgo_other": "last seen %d hours ago",
            ]
            runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        var subscriptions: [Bool] { fixture.subscriptions }
        var tickArguments: [[Value]] { fixture.tickArguments }

        func tick(_ minute: Int) {
            fixture.tick?(.int(minute))
            _ = runtime.flush()
        }

        func publishPresences(now: Int, _ presenceTimes: [String: Int]) {
            let items: [Value] = presenceTimes.keys.sorted().map { id in
                .record([
                    "id": .string(id), "title": .string("Contact \(id)"), "avatar": .string("peer:\(id)"),
                    "presence": .string("present"), "presenceTime": .int(presenceTimes[id]!), "formattedDate": .null,
                    "isScam": .bool(false), "isFake": .bool(false), "isVerified": .bool(false),
                    "isPremium": .bool(false), "hasEmojiStatus": .bool(false), "hasVerificationIcon": .bool(false),
                ])
            }
            fixture.rows?(.record(["ready": .bool(true), "items": .list(items), "now": .int(now), "offlineAccent": .bool(false)]))
            _ = runtime.flush()
        }
        var stops: Int { fixture.stops }
        var selected: String? { runtime.value(of: "selection")?.asString }
        var ready: Value? {
            guard case let .record(data)? = runtime.value(of: "data") else { return nil }
            return data["ready"]
        }
        var calls: [Call] {
            get { fixture.calls }
            set { fixture.calls = newValue }
        }
        var rowIDs: [String] { elements(in: runtime.root).compactMap { $0.style.id.isEmpty ? nil : $0.style.id } }

        func setVisible(_ value: Bool) {
            runtime.set("visible", .bool(value))
            _ = runtime.flush()
        }

        func publish(_ ids: [String], statuses: [String] = []) {
            let items: [Value] = ids.enumerated().map { index, id in
                .record([
                    "id": .string(id), "title": .string("Contact \(id)"), "avatar": .string("peer:\(id)"),
                    "presence": .null, "presenceTime": .null,
                    "formattedDate": .string(index < statuses.count ? statuses[index] : "Recently"),
                    "isScam": .bool(false), "isFake": .bool(false), "isVerified": .bool(false),
                    "isPremium": .bool(false), "hasEmojiStatus": .bool(false), "hasVerificationIcon": .bool(false),
                ])
            }
            fixture.rows?(.record(["ready": .bool(true), "items": .list(items), "now": .int(0), "offlineAccent": .bool(false)]))
            _ = runtime.flush()
        }

        func selectGlobally(_ id: String?, thread: Bool = false) {
            fixture.selectionRevision += 1
            fixture.selection?(.record(["revision": .int(fixture.selectionRevision), "thread": .bool(thread),
                                        "peer": id.flatMap { $0.isEmpty ? nil : Value.string($0) } ?? .null]))
            _ = runtime.flush()
        }

        func move(_ direction: Int, wraps: Bool) {
            XCTAssertTrue(runtime.handle("moveSelection", [.int(direction), .bool(wraps)]))
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func accept(candidate: Int = 0) throws {
            let pending = try XCTUnwrap(fixture.validation)
            fixture.validation = nil
            let ids = try XCTUnwrap(pending.arguments[0].asList)
            pending.call.send(pending.arguments[1].text, [ids[candidate], pending.arguments[2]])
            let reply = XCTestExpectation(description: "Navigation validation delivered")
            DispatchQueue.main.async { reply.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [reply], timeout: 1), .completed)
            _ = runtime.flush()
        }

        func reject() {
            XCTAssertNotNil(fixture.validation)
            fixture.validation = nil
        }

        func status(_ id: String) -> String? { text(in: id).last?.style.text }
        func foreground(_ id: String) -> ColorRef? { text(in: id).first?.style.foreground }

        private func text(in id: String) -> [Element] {
            element(id).map { elements(in: $0).filter { $0.kind == .text } } ?? []
        }

        private func element(_ id: String) -> Element? {
            elements(in: runtime.root).first { $0.style.id == id }
        }

        private func elements(in root: Element) -> [Element] {
            for index in 0..<root.rowCount {
                _ = runtime.realize(root, row: index)
            }
            return [root] + root.children.flatMap { elements(in: $0) }
        }
    }
}
