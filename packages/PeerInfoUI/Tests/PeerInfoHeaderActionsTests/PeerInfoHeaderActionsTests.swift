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
        @discardableResult func request(_ name: String, _ args: [Value] = []) -> Reply {
            let reply = Reply()
            state.request(name, args, reply.call)
            return reply
        }
    }

    func testRecordShapeAndButtonOrder() {
        let host = Host(), buttons: [LoomRecord] = [["action": .string("a")], ["action": .string("b")]]
        let record = host.state.record(PeerInfoHeaderActionSet(buttons: buttons, effects: [:], tileHeight: .int(12), accent: "red"), layout: ["column": .int(40), "actionInk": .string("ink")], profile: "profile")
        XCTAssertEqual(record, .record(["buttons": .list(buttons.map(Value.record)), "columnWidth": .int(40), "ink": .string("ink"), "accent": .string("red")]))
    }

    func testEmptyRecordUsesNullLayout() {
        let host = Host()
        XCTAssertEqual(host.state.record(.empty, layout: [:], profile: "profile"), .record(["buttons": .list([]), "columnWidth": .null, "ink": .null, "accent": .string("")]))
    }

    func testTapDispatchesSelectedEffectAndWorkReply() {
        let host = Host()
        host.set([["action": .string("a")], ["action": .string("b")]], ["a": PeerInfoHeaderEffect(run: { host.events.append("a") }), "b": PeerInfoHeaderEffect(run: { host.events.append("b") })])
        XCTAssertEqual(host.request("headerTap", [.int(1)]).values, [.record(["id": .int(7), "link": .bool(false)])])
        XCTAssertEqual(host.events, ["perform", "b"])
    }

    func testInvalidButtonIndicesAndUnknownEffectsDoNothing() {
        let host = Host()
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
            host.set([["action": .string("a"), "subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { host.events.append("a") })])
            _ = host.request("headerTap", [value])
            host.state.menuOpened([value])
            _ = host.request("headerPick", [value])
            XCTAssertEqual(host.events, ["perform", "a", "opened", "perform", "a"])
        }
    }

    func testUnknownRequestRepliesNull() {
        XCTAssertEqual(Host().request("unknown", [.int(0)]).values, [.null])
    }

    func testWaitUsesFirstOptionalIndexAndDeferredReply() {
        let host = Host(), reply = host.request("headerWait", [.int(7), .string("ignored")])
        XCTAssertEqual(host.waiting, 7)
        XCTAssertEqual(reply.values, [])
        host.completion?()
        XCTAssertEqual(reply.values, [.null])
        _ = host.request("headerWait", [.string("wrong")])
        XCTAssertNil(host.waiting)
    }

    func testMenuSelectionPreservesHolesAnalyticsAndOrder() {
        let host = Host()
        host.set([["subItems": .list([.null, .record(["action": .string("a"), "analytics": .string("selected")])])]], ["a": PeerInfoHeaderEffect(run: { host.events.append("action") })])
        host.state.menuOpened([.int(0)])
        XCTAssertEqual(host.request("headerPick", [.int(1)]).values.count, 1)
        XCTAssertEqual(host.events, ["opened", "selected", "perform", "action"])
        _ = host.request("headerPick", [.int(1)])
        XCTAssertEqual(host.events.count, 4)
    }

    func testInvalidMenuPickDoesNotConsumeMenu() {
        let host = Host()
        host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { host.events.append("a") })])
        host.state.menuOpened([.int(0)])
        for args: [Value] in [[], [.int(-1)], [.int(1)], [.string("invalid")], [.null], [.bool(true)]] { XCTAssertEqual(host.request("headerPick", args).values, [.null]) }
        _ = host.request("headerPick", [.int(0)])
        XCTAssertEqual(host.events, ["opened", "perform", "a"])
    }

    func testMenuHoleStillUsesWorkAdapter() {
        let host = Host()
        host.set([["subItems": .list([.string("bad")])]], [:])
        host.state.menuOpened([.int(0)])
        _ = host.request("headerPick", [.int(0)])
        XCTAssertEqual(host.events, ["opened", "perform"])
    }

    func testInvalidOpenDoesNotReplacePreviousMenu() {
        let host = Host()
        host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { host.events.append("a") })])
        host.state.menuOpened([.int(0)])
        host.state.menuOpened([.int(-1)])
        _ = host.request("headerPick", [.int(0)])
        XCTAssertEqual(host.events, ["opened", "perform", "a"])
    }

    func testOpenedMenuKeepsEffectSnapshotAcrossSameProfileRecord() {
        let host = Host()
        host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { host.events.append("old") })])
        host.state.menuOpened([.int(0)])
        host.set([], ["a": PeerInfoHeaderEffect(run: { host.events.append("new") })])
        _ = host.request("headerPick", [.int(0)])
        XCTAssertEqual(host.events, ["opened", "perform", "old"])
    }

    func testConfirmationDefersReplyAndRunsExactlyOnce() {
        let host = Host()
        var confirm: ((Bool) -> Void)?
        let pending = PeerInfoHeaderPendingAction(confirm: { confirm = $0 }, run: { call in host.events.append("run"); call.reply(.string("done")) })
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: pending)])
        let reply = host.request("confirmAction", [.int(0)])
        XCTAssertEqual(reply.values, [])
        confirm?(true)
        XCTAssertEqual(reply.values, [.bool(true)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.string("done")])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        XCTAssertEqual(host.events, ["run"])
    }

    func testDeclinedConfirmationCannotRun() {
        let host = Host()
        let pending = PeerInfoHeaderPendingAction(confirm: { $0(false) }, run: { _ in XCTFail("declined") })
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: pending)])
        XCTAssertEqual(host.request("confirmAction", [.int(0)]).values, [.bool(false)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
    }

    func testMismatchedRunIndexDoesNotConsumeConfirmedAction() {
        let host = Host()
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { $0(true) }, run: { $0.reply(.null) }))])
        _ = host.request("confirmAction", [.int(0)])
        for args: [Value] in [[], [.int(1)], [.int(-1)], [.string("invalid")], [.null], [.bool(true)]] { XCTAssertEqual(host.request("runAction", args).errors, [.string("failed")]) }
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.null])
    }

    func testInvalidConfirmationPreservesPreviouslyConfirmedAction() {
        let host = Host()
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { $0(true) }, run: { $0.reply(.null) }))])
        _ = host.request("confirmAction", [.int(0)])
        XCTAssertEqual(host.request("confirmAction", [.int(-1)]).values, [.bool(false)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.null])
    }

    func testDeferredConfirmationSurvivesSameProfileRecord() {
        let host = Host()
        var confirm: ((Bool) -> Void)?
        let pending = PeerInfoHeaderPendingAction(confirm: { confirm = $0 }, run: { $0.reply(.string("original")) })
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: pending)])
        let reply = host.request("confirmAction", [.int(0)])
        host.set([], [:])
        confirm?(true)
        XCTAssertEqual(reply.values, [.bool(true)])
        host.set([], [:])
        XCTAssertEqual(host.request("runAction", [.int(0)]).values, [.string("original")])
    }

    func testBoundaryInvalidatesDeferredAndAcceptedConfirmations() {
        for boundary in boundaries {
            for accepted in [false, true] {
                let host = Host()
                var confirm: ((Bool) -> Void)?
                let pending = PeerInfoHeaderPendingAction(confirm: { confirm = $0 }, run: { _ in XCTFail("stale confirmation") })
                host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: pending)])
                let reply = host.request("confirmAction", [.int(0)])
                if accepted { confirm?(true) }
                boundary(host)
                confirm?(true)
                XCTAssertEqual(reply.values, [.bool(accepted)])
                XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
            }
        }
    }

    func testOldCallbacksCannotAffectFreshRequestsAfterBoundary() {
        for boundary in boundaries {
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
            loads[1]([(title: "New", included: false, enabled: true, pick: { host.events.append("new folder") })])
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

    func testSupersededConfirmationCannotReplaceNewerOne() {
        let host = Host()
        var callbacks: [(Bool) -> Void] = []
        let old = PeerInfoHeaderPendingAction(confirm: { callbacks.append($0) }, run: { _ in XCTFail("old") })
        let new = PeerInfoHeaderPendingAction(confirm: { callbacks.append($0) }, run: { $0.reply(.string("new")) })
        host.set([["action": .string("a")], ["action": .string("b")]], ["a": PeerInfoHeaderEffect(run: {}, pending: old), "b": PeerInfoHeaderEffect(run: {}, pending: new)])
        let first = host.request("confirmAction", [.int(0)]), second = host.request("confirmAction", [.int(1)])
        XCTAssertEqual(first.values, [.bool(false)])
        callbacks[1](true)
        callbacks[0](true)
        XCTAssertEqual(second.values, [.bool(true)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        XCTAssertEqual(host.request("runAction", [.int(1)]).values, [.string("new")])
        callbacks[1](true)
        XCTAssertEqual(host.request("runAction", [.int(1)]).errors, [.string("failed")])
    }

    func testDeclinedOrCancelledCallCannotBecomeConfirmed() {
        for cancelled in [false, true] {
            let host = Host()
            var confirm: ((Bool) -> Void)?
            host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { confirm = $0 }, run: { _ in XCTFail("not confirmed") }))])
            let reply = host.request("confirmAction", [.int(0)])
            if cancelled { reply.token.cancel() } else { confirm?(false) }
            confirm?(true)
            XCTAssertEqual(reply.values, cancelled ? [] : [.bool(false)])
            XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        }
    }

    private var boundaries: [(Host) -> Void] {
        [{ $0.state.clear() }, { $0.state.cancelPending() }, { $0.set([], [:], profile: "other") }]
    }

    func testBoundaryDiscardsOpenedMenu() {
        for boundary in boundaries {
            let host = Host()
            host.set([["subItems": .list([.record(["action": .string("a")])])]], ["a": PeerInfoHeaderEffect(run: { XCTFail("stale menu") })])
            host.state.menuOpened([.int(0)])
            boundary(host)
            XCTAssertEqual(host.request("headerPick", [.int(0)]).values, [.null])
        }
    }

    func testRunFailureAlsoConsumesConfirmedAction() {
        let host = Host()
        var runs = 0
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { $0(true) }, run: { runs += 1; $0.fail(.string("adapter-error")) }))])
        _ = host.request("confirmAction", [.int(0)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("adapter-error")])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        XCTAssertEqual(runs, 1)
    }

    func testNextValidConfirmationReplacesPreviousOne() {
        let host = Host()
        var done: ((Bool) -> Void)?
        host.set([["action": .string("a")], ["action": .string("b")]], ["a": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { $0(true) }, run: { _ in XCTFail("replaced") })), "b": PeerInfoHeaderEffect(run: {}, pending: PeerInfoHeaderPendingAction(confirm: { done = $0 }, run: { $0.reply(.null) }))])
        _ = host.request("confirmAction", [.int(0)])
        _ = host.request("confirmAction", [.int(1)])
        XCTAssertEqual(host.request("runAction", [.int(0)]).errors, [.string("failed")])
        done?(true)
        XCTAssertEqual(host.request("runAction", [.int(1)]).values, [.null])
    }

    func testNoFolderLoaderRepliesEmptyList() {
        XCTAssertEqual(Host().request("headerFolders").values, [.list([])])
    }

    func testFolderReplyShapeOrderAndSinglePick() {
        let host = Host()
        host.set([], [:], folders: { $0([(title: "First", included: true, enabled: true, pick: { host.events.append("first") }), (title: "Second", included: false, enabled: false, pick: { host.events.append("second") })]) })
        XCTAssertEqual(host.request("headerFolders").values, [.list([.record(["title": .string("First"), "included": .bool(true), "enabled": .bool(true)]), .record(["title": .string("Second"), "included": .bool(false), "enabled": .bool(false)])])])
        _ = host.request("headerFolderPick", [.int(1)])
        _ = host.request("headerFolderPick", [.int(1)])
        XCTAssertEqual(host.events, ["second"])
    }

    func testInvalidFolderPickClearsCurrentChoices() {
        for args: [Value] in [[], [.int(-1)], [.int(1)], [.string("invalid")], [.null], [.bool(true)]] {
            let host = Host()
            host.set([], [:], folders: { $0([(title: "A", included: false, enabled: true, pick: { XCTFail("cleared") })]) })
            _ = host.request("headerFolders")
            XCTAssertEqual(host.request("headerFolderPick", args).values, [.null])
            _ = host.request("headerFolderPick", [.int(0)])
        }
    }

    func testDeferredFolderResponsesKeepNewestRequest() {
        let host = Host()
        var replies: [([PeerInfoHeaderFolder]) -> Void] = []
        host.set([], [:], folders: { replies.append($0) })
        let first = host.request("headerFolders"), second = host.request("headerFolders")
        XCTAssertEqual(first.values, [.list([])])
        replies[1]([(title: "B", included: false, enabled: true, pick: { host.events.append("B") })])
        replies[0]([(title: "A", included: false, enabled: true, pick: { XCTFail("stale response") })])
        replies[1]([(title: "C", included: false, enabled: true, pick: { XCTFail("duplicate response") })])
        _ = host.request("headerFolderPick", [.int(0)])
        XCTAssertEqual(first.values, [.list([])])
        XCTAssertEqual(second.values, [.list([.record(["title": .string("B"), "included": .bool(false), "enabled": .bool(true)])])])
        XCTAssertEqual(host.events, ["B"])
    }

    func testBoundaryDiscardsLoadedAndDeferredFolders() {
        for boundary in boundaries {
            for loaded in [false, true] {
                let host = Host()
                var reply: (([PeerInfoHeaderFolder]) -> Void)?
                let choices: [PeerInfoHeaderFolder] = [(title: "A", included: false, enabled: true, pick: { XCTFail("stale folder") })]
                host.set([], [:], folders: { reply = $0 })
                let call = host.request("headerFolders")
                if loaded { reply?(choices) }
                boundary(host)
                reply?(choices)
                _ = host.request("headerFolderPick", [.int(0)])
                XCTAssertEqual(call.values.count, 1)
                if !loaded { XCTAssertEqual(call.values, [.list([])]) }
            }
        }
    }

    func testFolderResponseAfterSameProfileRecordRemainsValid() {
        let host = Host()
        var reply: (([PeerInfoHeaderFolder]) -> Void)?
        host.set([], [:], folders: { reply = $0 })
        let call = host.request("headerFolders")
        host.set([], [:])
        reply?([(title: "A", included: false, enabled: true, pick: { host.events.append("A") })])
        _ = host.request("headerFolderPick", [.int(0)])
        XCTAssertEqual(call.values.count, 1)
        XCTAssertEqual(host.events, ["A"])
    }

    func testCancelledFolderCallCannotInstallChoices() {
        let host = Host()
        var reply: (([PeerInfoHeaderFolder]) -> Void)?
        host.set([], [:], folders: { reply = $0 })
        let call = host.request("headerFolders")
        call.token.cancel()
        reply?([(title: "A", included: false, enabled: true, pick: { XCTFail("cancelled folder") })])
        XCTAssertEqual(call.values, [])
        XCTAssertEqual(host.request("headerFolderPick", [.int(0)]).values, [.null])
    }

    func testFolderPickConsumesSnapshotBeforeEffect() {
        let host = Host()
        host.set([], [:], folders: { $0([(title: "A", included: false, enabled: true, pick: {
            host.events.append("A")
            if host.events.count == 1 { _ = host.request("headerFolderPick", [.int(0)]) }
        })]) })
        _ = host.request("headerFolders")
        _ = host.request("headerFolderPick", [.int(0)])
        XCTAssertEqual(host.events, ["A"])
    }

    func testSharingAcceptsOnlyStringAndBoolOrNull() {
        let host = Host()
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
        let host = Host()
        host.set([["action": .string("a")]], ["a": PeerInfoHeaderEffect(run: { XCTFail("cleared") })])
        host.state.clear()
        XCTAssertEqual(host.request("headerTap", [.int(0)]).values, [.null])
        host.state.cancelPending()
        XCTAssertEqual(host.events, ["cancel"])
    }
}
