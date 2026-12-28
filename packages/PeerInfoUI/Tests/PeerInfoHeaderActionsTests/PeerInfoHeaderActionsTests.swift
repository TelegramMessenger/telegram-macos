import XCTest
import LoomCore
@testable import PeerInfoHeaderActions

final class PeerInfoHeaderActionsTests: XCTestCase {
    final class Reply {
        var values: [Value] = []
        var errors: [Value] = []
        lazy var token = LoomCallToken { [weak self] result in
            switch result {
            case let .success(value): self?.values.append(value)
            case let .failure(error): self?.errors.append(error.value)
            }
        }
        var call: LoomCall { LoomCall(token: token, send: { _, _ in }) }
    }

    final class Host {
        var events: [String] = []
        var waiting: Int?
        var completion: (() -> Void)?
        var confirm: ((Bool) -> Void)?
        lazy var state = PeerInfoHeaderActionState(perform: { [unowned self] call, body in
            self.events.append("perform")
            body()
            call.reply(.record(["id": .int(7), "link": .bool(false)]))
        }, wait: { [unowned self] call, id in
            self.waiting = id
            self.completion = { call.reply(.null) }
        }, cancel: { [unowned self] in self.events.append("cancel") }, opened: { [unowned self] in self.events.append("opened") }, selected: { [unowned self] in self.events.append($0) })
        func set(_ buttons: [LoomRecord], _ effects: [String: PeerInfoHeaderEffect], folders: ((@escaping ([PeerInfoHeaderFolder]) -> Void) -> Void)? = nil, sharing: ((String, Bool?) -> Void)? = nil, profile: AnyHashable = "profile") {
            _ = state.record(PeerInfoHeaderActionSet(buttons: buttons, effects: effects, tileHeight: nil, accent: "accent", folders: folders, sharing: sharing), layout: [:], profile: profile)
        }
        func effect(_ event: String) -> PeerInfoHeaderEffect {
            PeerInfoHeaderEffect(run: { [unowned self] in events.append(event) })
        }
        @discardableResult func ask(_ answer: Bool? = nil, run: @escaping (LoomCall) -> Void) -> Reply {
            let pending = PeerInfoHeaderPendingAction(confirm: { [unowned self] in if let answer { $0(answer) } else { confirm = $0 } }, run: run)
            set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: pending)])
            return request("confirmAction", [.int(0)])
        }
        @discardableResult func request(_ name: String, _ args: [Value] = []) -> Reply {
            let reply = Reply()
            state.request(name, args, reply.call)
            return reply
        }
    }

    private lazy var host = Host()
    private let invalidIndices: [[Value]] = [[], [.int(-1)], [.int(1)], [.string("invalid")], [.null], [.bool(true)]]

    func testRecordShapeAndButtonOrder() {
        let buttons: [LoomRecord] = [["action": .string("a")], ["action": .string("b")]]
        let record = host.state.record(PeerInfoHeaderActionSet(buttons: buttons, effects: [:], tileHeight: .int(12), accent: "red"), layout: ["column": .int(40), "actionInk": .string("ink")], profile: "profile")
        XCTAssertEqual(record, .record(["buttons": .list(buttons.map(Value.record)), "columnWidth": .int(40), "ink": .string("ink"), "accent": .string("red")]))
    }

    func testEmptyRecordUsesNullLayout() {
        XCTAssertEqual(host.state.record(.empty, layout: [:], profile: "profile"), .record(["buttons": .list([]), "columnWidth": .null, "ink": .null, "accent": .string("")]))
    }

    func testTapDispatchesSelectedEffectAndWorkReply() {
        host.set([["action": .string("a")], ["action": .string("b")]], ["a": host.effect("a"), "b": host.effect("b")])
        XCTAssertEqual(host.request("headerTap", [.int(1)]).values, [.record(["id": .int(7), "link": .bool(false)])])
        XCTAssertEqual(host.events, ["perform", "b"])
    }

    func testInvalidButtonIndicesAndUnknownEffectsDoNothing() {
        host.set([["action": .string("missing")], [:]], [:])
        for args: [Value] in [[], [.int(-1)], [.int(2)], [.int(Int.max)], [.string("0")], [.null], [.bool(true)], [.double(.infinity)], [.double(.nan)], [.list([])], [.int(0)], [.int(1)]] {
            XCTAssertEqual(host.request("headerTap", args).values, [.null])
            XCTAssertEqual(host.request("confirmAction", args).values, [.bool(false)])
        }
        XCTAssertEqual(host.events, [])
    }

    func testIndicesKeepLoomValueCoercion() {
        for value: Value in [.string("0"), .bool(false), .double(0.9)] {
            let host = Host()
            host.set([["action": .string("a"), "subItems": .list([.record(["action": .string("a")])])]], ["a": host.effect("a")])
            _ = host.request("headerTap", [value])
            host.state.menuOpened([value])
            _ = host.request("headerPick", [value])
            XCTAssertEqual(host.events, ["perform", "a", "opened", "perform", "a"])
        }
    }

    func testUnknownRequestRepliesNull() {
        XCTAssertEqual(host.request("unknown", [.int(0)]).values, [.null])
    }

    func testWaitUsesFirstOptionalIndexAndDeferredReply() {
        let reply = host.request("headerWait", [.int(7), .string("ignored")])
        XCTAssertEqual(host.waiting, 7)
        XCTAssertEqual(reply.values, [])
        host.completion?()
        XCTAssertEqual(reply.values, [.null])
        _ = host.request("headerWait", [.string("wrong")])
        XCTAssertNil(host.waiting)
    }

    func testMenuSelectionPreservesHolesAnalyticsAndOrder() {
        host.set([["subItems": .list([.null, .record(["action": .string("a"), "analytics": .string("selected")])])]], ["a": host.effect("action")])
        host.state.menuOpened([.int(0)])
        XCTAssertEqual(host.request("headerPick", [.int(1)]).values.count, 1)
        XCTAssertEqual(host.events, ["opened", "selected", "perform", "action"])
        _ = host.request("headerPick", [.int(1)])
        XCTAssertEqual(host.events.count, 4)
    }

    func testOpenedMenuKeepsItsSnapshotUntilAValidPick() {
        let changes: [(Host) -> Void] = [
            { [invalidIndices] host in
                for args in invalidIndices {
                    XCTAssertEqual(host.request("headerPick", args).values, [.null])
                }
            },
            { $0.state.menuOpened([.int(-1)]) },
            { $0.set([], ["a": $0.effect("new")]) }
        ]
        for change in changes {
            let host = Host()
            host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": host.effect("old")])
            host.state.menuOpened([.int(0)])
            change(host)
            _ = host.request("headerPick", [.int(0)])
            XCTAssertEqual(host.events, ["opened", "perform", "old"])
        }
    }

    func testMenuHoleStillUsesWorkAdapter() {
        host.set([["subItems": .list([.string("bad")])]], [:])
        host.state.menuOpened([.int(0)])
        _ = host.request("headerPick", [.int(0)])
        XCTAssertEqual(host.events, ["opened", "perform"])
    }

    func testConfirmationDefersReplyAndRunsExactlyOnce() {
        let reply = host.ask { [unowned host] call in host.events.append("run"); call.reply(.string("done")) }
        XCTAssertEqual(reply.values, [])
        host.confirm?(true)
        XCTAssertEqual(reply.values, [.bool(true)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.string("done")])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        XCTAssertEqual(host.events, ["run"])
    }

    func testDeclinedConfirmationCannotRun() {
        XCTAssertEqual(host.ask(false) { _ in XCTFail("declined") }.values, [.bool(false)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
    }

    func testInvalidRequestsDoNotConsumeConfirmedAction() {
        for (request, expected) in [("runAction", Value.string("failed")), ("confirmAction", .bool(false))] {
            let host = Host()
            host.ask(true) { $0.reply(.null) }
            for args in invalidIndices {
                let reply = host.request(request, args)
                XCTAssertEqual(request == "runAction" ? reply.errors : reply.values, [expected], request)
            }
            XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.null])
        }
    }

    func testDeferredConfirmationSurvivesSameProfileRecord() {
        let reply = host.ask { $0.reply(.string("original")) }
        host.set([], [:])
        host.confirm?(true)
        XCTAssertEqual(reply.values, [.bool(true)])
        host.set([], [:])
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.string("original")])
    }

    func testLateConfirmationCannotReviveAnInvalidatedAction() {
        let changes: [(accepted: Bool, interrupt: (Host, Reply) -> Void, expected: [Value])] = [
            (false, { host, _ in host.confirm?(false) }, [.bool(false)]),
            (false, { _, call in call.token.cancel() }, [])
        ] + boundaries.flatMap { boundary, _ in
            [false, true].map { accepted in
                (accepted, { host, _ in boundary(host) }, [.bool(accepted)])
            }
        }
        for scenario in changes {
            let host = Host()
            let reply = host.ask { _ in XCTFail("stale confirmation") }
            if scenario.accepted { host.confirm?(true) }
            scenario.interrupt(host, reply)
            host.confirm?(true)
            XCTAssertEqual(reply.values, scenario.expected)
            XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        }
    }

    func testOldCallbacksCannotAffectFreshRequestsAfterBoundary() {
        for (boundary, _) in boundaries {
            let host = Host()
            var confirms: [(Bool) -> Void] = [], loads: [([PeerInfoHeaderFolder]) -> Void] = []
            let old = PeerInfoHeaderPendingAction(confirm: { confirms.append($0) }, run: { _ in XCTFail("old action") })
            let new = PeerInfoHeaderPendingAction(confirm: { confirms.append($0) }, run: { $0.reply(.string("new")) })
            host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: old)], folders: { loads.append($0) })
            let oldConfirm = host.request("confirmAction", [.int(0)]), oldLoad = host.request("headerFolders")
            boundary(host)
            host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: new)], folders: { loads.append($0) })
            let newConfirm = host.request("confirmAction", [.int(0)]), newLoad = host.request("headerFolders")
            confirms[1](true)
            loads[1]([(title: "New", included: false, enabled: true, pick: { [unowned host] in host.events.append("new folder") })])
            confirms[0](true)
            loads[0]([(title: "Old", included: false, enabled: true, pick: { XCTFail("old folder") })])
            XCTAssertEqual(oldConfirm.values, [.bool(false)])
            XCTAssertEqual(oldLoad.values, [.list([])])
            XCTAssertEqual(newConfirm.values, [.bool(true)])
            XCTAssertEqual(newLoad.values, [.list([.record(["title": .string("New"), "included": .bool(false), "enabled": .bool(true)])])])
            XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.string("new")])
            _ = host.request("headerFolderPick", [.int(0)])
            XCTAssertTrue(host.events.contains("new folder"))
        }
    }

    func testSecondConfirmationReplacesAnAcceptedOrPendingAction() throws {
        for accepted in [false, true] {
            let host = Host()
            var oldAnswer, newAnswer: ((Bool) -> Void)?
            let result: Value = accepted ? .null : .string("new")
            let old = PeerInfoHeaderPendingAction(confirm: { if accepted { $0(true) } else { oldAnswer = $0 } }, run: { _ in XCTFail("replaced") })
            let new = PeerInfoHeaderPendingAction(confirm: { newAnswer = $0 }, run: { $0.reply(result) })
            host.set([["action": .string("a")], ["action": .string("b")]], ["a": PeerInfoHeaderEffect(run: {}, pending: old), "b": PeerInfoHeaderEffect(run: {}, pending: new)])
            let first = host.request("confirmAction", [.int(0)]), second = host.request("confirmAction", [.int(1)])
            XCTAssertEqual(first.values, [.bool(accepted)])
            if accepted { XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")]) }
            newAnswer?(true)
            if !accepted { try XCTUnwrap(oldAnswer)(true) }
            XCTAssertEqual(second.values, [.bool(true)])
            XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
            XCTAssertEqual(host.request("runAction", [.int(1)]).values, [result])
            newAnswer?(true)
            XCTAssertEqual(host.request("runAction", [.int(1)]).errors, [.string("failed")])
        }
    }

    private var boundaries: [(apply: (Host) -> Void, events: [String])] {
        [({ $0.state.clear() }, []), ({ $0.state.cancelPending() }, ["cancel"]), ({ $0.set([], [:], profile: "other") }, [])]
    }

    func testBoundaryDiscardsOpenedMenu() {
        for (boundary, _) in boundaries {
            let host = Host()
            host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { XCTFail("stale menu") })])
            host.state.menuOpened([.int(0)])
            boundary(host)
            XCTAssertEqual(host.request("headerPick", [.int(0)]).values, [.null])
        }
    }

    func testRunFailureAlsoConsumesConfirmedAction() {
        var runs = 0
        host.ask(true) { runs += 1; $0.fail(.string("adapter-error")) }
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("adapter-error")])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        XCTAssertEqual(runs, 1)
    }

    func testNoFolderLoaderRepliesEmptyList() {
        XCTAssertEqual(host.request("headerFolders").values, [.list([])])
    }

    func testFolderReplyShapeOrderAndSinglePick() {
        host.set([], [:], folders: { [unowned host] in $0([(title: "First", included: true, enabled: true, pick: { [unowned host] in host.events.append("first") }), (title: "Second", included: false, enabled: false, pick: { [unowned host] in host.events.append("second") })]) })
        XCTAssertEqual(host.request("headerFolders").values, [.list([.record(["title": .string("First"), "included": .bool(true), "enabled": .bool(true)]), .record(["title": .string("Second"), "included": .bool(false), "enabled": .bool(false)])])])
        _ = host.request("headerFolderPick", [.int(1)])
        _ = host.request("headerFolderPick", [.int(1)])
        XCTAssertEqual(host.events, ["second"])
    }

    func testInvalidFolderPickClearsCurrentChoices() {
        for args in invalidIndices {
            let host = Host()
            host.set([], [:], folders: { $0([(title: "A", included: false, enabled: true, pick: { XCTFail("cleared") })]) })
            _ = host.request("headerFolders")
            XCTAssertEqual(host.request("headerFolderPick", args).values, [.null])
            _ = host.request("headerFolderPick", [.int(0)])
        }
    }

    func testDeferredFolderResponsesKeepNewestRequest() {
        var replies: [([PeerInfoHeaderFolder]) -> Void] = []
        host.set([], [:], folders: { replies.append($0) })
        let first = host.request("headerFolders"), second = host.request("headerFolders")
        XCTAssertEqual(first.values, [.list([])])
        replies[1]([(title: "B", included: false, enabled: true, pick: { [unowned host] in host.events.append("B") })])
        replies[0]([(title: "A", included: false, enabled: true, pick: { XCTFail("stale response") })])
        replies[1]([(title: "C", included: false, enabled: true, pick: { XCTFail("duplicate response") })])
        _ = host.request("headerFolderPick", [.int(0)])
        XCTAssertEqual(first.values, [.list([])])
        XCTAssertEqual(second.values, [.list([.record(["title": .string("B"), "included": .bool(false), "enabled": .bool(true)])])])
        XCTAssertEqual(host.events, ["B"])
    }

    func testFoldersSurviveOnlyAnUpdateOfTheSameProfile() {
        let item: Value = .record(["title": .string("A"), "included": .bool(false), "enabled": .bool(true)])
        let full: [Value] = [.list([item])]
        let changes: [(loaded: Bool, change: (Host, Reply) -> Void, expected: [Value], events: [String])] = [
            (false, { host, _ in host.set([], [:]) }, full, ["A"]),
            (false, { _, call in call.token.cancel() }, [], [])
        ] + boundaries.flatMap { boundary, events in
            [false, true].map { loaded in
                (loaded, { host, _ in boundary(host) }, loaded ? full : [.list([])], events)
            }
        }
        for scenario in changes {
            let host = Host()
            var reply: (([PeerInfoHeaderFolder]) -> Void)?
            let choices: [PeerInfoHeaderFolder] = [(title: "A", included: false, enabled: true, pick: { [unowned host] in host.events.append("A") })]
            host.set([], [:], folders: { reply = $0 })
            let call = host.request("headerFolders")
            if scenario.loaded { reply?(choices) }
            scenario.change(host, call)
            reply?(choices)
            XCTAssertEqual(host.request("headerFolderPick", [.int(0)]).values, [.null])
            XCTAssertEqual(call.values, scenario.expected)
            XCTAssertEqual(host.events, scenario.events)
        }
    }

    func testFolderPickConsumesSnapshotBeforeEffect() {
        host.set([], [:], folders: { [unowned host] in $0([(title: "A", included: false, enabled: true, pick: { [unowned host] in
            host.events.append("A")
            if host.events.count == 1 { _ = host.request("headerFolderPick", [.int(0)]) }
        })]) })
        _ = host.request("headerFolders")
        _ = host.request("headerFolderPick", [.int(0)])
        XCTAssertEqual(host.events, ["A"])
    }

    func testSharingAcceptsOnlyStringAndBoolOrNull() {
        var changes: [String] = []
        host.set([], [:], sharing: { changes.append("\($0):\(String(describing: $1))") })
        for args: [Value] in [[], [.string("p")], [.int(1), .bool(true)], [.string("p"), .string("true")], [.string("p"), .int(1)], [.string("p"), .bool(true), .null]] { host.state.sharing(args) }
        XCTAssertEqual(changes, [])
        host.state.sharing([.string("p"), .bool(true)])
        host.state.sharing([.string("p"), .bool(false)])
        host.state.sharing([.string("p"), .null])
        XCTAssertEqual(changes, ["p:Optional(true)", "p:Optional(false)", "p:nil"])
    }

    func testClearAndCancellationKeepExistingDistinctSemantics() {
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: { XCTFail("cleared") })])
        host.state.clear()
        XCTAssertEqual(host.request("headerTap", [.int(0)]).values, [.null])
        host.state.cancelPending()
        XCTAssertEqual(host.events, ["cancel"])
    }
}
