import Foundation
import PlatformServices
import WidgetEngineContract
import WidgetEngineCore
import XCTest

final class WidgetHelperTests: XCTestCase {
    private let ended = WidgetEngineCallback.died("the widget engine process ended")
    private let loaded = WidgetEngineCallback.signal(.loaded)
    private let batch = WidgetValidatorRequest(call: .binary, flag: true, words: operations(1, words: 2), strings: Data())

    func testOneWidgetFromOpenToClose() {
        let ops = operations(1, words: 2)
        let lab = WidgetHelperLab { engine, html in
            engine.outbox.emit(.binaryOps(words: ops, strings: Data(html.utf8), canvas: nil))
            engine.note(engine.outbox.query("{\"kind\":\"size\"}"))
            engine.outbox.emit(.request(id: 1, data: "ping", wallet: false))
            engine.outbox.emit(.signal(.loaded))
        }
        let session = lab.open(.engine(features: "b,a", backend: "nova")) { [unowned lab] session, callback in
            switch callback {
            case let .query(id, json): lab.client.send(.answer(query: id, "answer to \(json)"), to: session)
            case let .request(id, _, _): lab.client.send(.message(.answer(request: id, answered: true, result: "pong", failure: nil)), to: session)
            default: break
            }
        }
        lab.client.send(.message(.activationEvent("tap", gesture: 1)), to: session)
        lab.start("<p>", in: session, .small.with { $0.canQuery = true })
        waitUntil { lab.callbacks(session).last == loaded }
        lab.client.send(.call(id: 7, .morph("<b>")), to: session)
        lab.client.send(.call(id: 8, .evaluate("1")), to: session)
        lab.client.send(.message(.event("{}")), to: session)
        waitUntil { lab.callbacks(session).count == 6 && lab.engines[0].log.count == 4 }
        XCTAssertEqual(lab.callbacks(session), [
            .binaryOps(words: ops, strings: Data("<p>".utf8), canvas: nil), .query(id: 1, "{\"kind\":\"size\"}"),
            .request(id: 1, data: "ping", wallet: false), loaded, .morphed(call: 7, true), .evaluated(call: 8, "1"),
        ])
        lab.client.close(session)
        lab.client.send(.message(.event("late")), to: session)
        waitUntil { lab.engines[0].log.last == "close" }
        XCTAssertEqual(lab.engines[0].features, ["a", "b"])
        XCTAssertEqual(lab.engines[0].log, ["tap 1", "answer to {\"kind\":\"size\"}", "answer 1 true pong -", "event {}", "close"])
        XCTAssertEqual(lab.callbacks(session).count, 6)
        XCTAssertEqual(lab.launches, 1)
    }

    func testOneValidatorBatchNextToAWidget() {
        let done = expectation(description: "replies"), closed = expectation(description: "closed"), refused = expectation(description: "refused")
        done.expectedFulfillmentCount = 2
        let lab = WidgetHelperLab(onValidatorClose: { closed.fulfill() }), widget = lab.open()
        lab.start(in: widget)
        let session = lab.open(WidgetHelperLab.validator)
        var replies: [WidgetValidatorReply?] = []
        for request in [WidgetValidatorRequest(call: .policy, text: "strict"), batch] {
            lab.client.validate(request, in: session) {
                replies.append($0)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(replies, [WidgetValidatorReply(nodes: 3), WidgetValidatorReply(text: "dark 16", nodes: 3)])
        waitUntil { lab.callbacks(widget) == [loaded] }
        lab.client.close(session)
        lab.client.validate(batch, in: session) {
            XCTAssertNil($0)
            refused.fulfill()
        }
        wait(for: [closed, refused], timeout: 5)
        XCTAssertEqual(lab.callbacks(session), [])
        XCTAssertEqual(lab.launches, 1)
    }

    func testASessionKeepsTheRoleItWasOpenedWith() {
        let lab = WidgetHelperLab(), widget = lab.open(), validator = lab.open(WidgetHelperLab.validator)
        waitUntil { lab.engines.count == 1 }
        lab.client.validate(batch, in: widget) { XCTAssertNil($0) }
        lab.client.send(.message(.event("{}")), to: validator)
        waitUntil { [widget, validator].allSatisfy { lab.callbacks($0) == [ended] } }
        let session = lab.open()
        waitUntil { lab.engines.count == 2 }
        for role in [WidgetHelperLab.engine, WidgetHelperLab.validator] {
            let again = IsolatedWriter.payload([session, WidgetEngineInput.open(role, client: 1)])
            XCTAssertEqual(lab.submit(.widgetSend, again), .failure(.rejected(.malformedInput)))
        }
        lab.start(in: session)
        waitUntil { lab.callbacks(session) == [loaded] && lab.engines[0].log == ["close"] }
        XCTAssertEqual(lab.engines.count, 2)
        XCTAssertEqual(lab.launches, 1)
    }

    func testRefusedOpeningsEndTheSessionWithTheirReason() {
        let open = WidgetHelperLab(), exposed = WidgetHelperLab(sandboxed: false), native = WidgetHelperLab(validatorBackend: "native")
        let openings: [(lab: WidgetHelperLab, role: WidgetRole, reason: String)] = [
            (exposed, WidgetHelperLab.engine, "the widget engine service is not sandboxed"),
            (exposed, WidgetHelperLab.validator, "the widget validator service is not sandboxed"),
            (native, WidgetHelperLab.validator, "the widget validator service runs only nova"),
            (open, .engine(features: "", backend: "boxed"), "unknown widget engine backend"),
            (open, .engine(features: "", backend: "native"), "the widget engine service runs only nova"),
            (open, .engine(features: String(repeating: "f", count: 4097), backend: "nova"), "invalid widget options"),
        ]
        for opening in openings {
            let session = opening.lab.open(opening.role)
            waitUntil { opening.lab.callbacks(session) == [.died(opening.reason)] }
        }
        XCTAssertTrue(open.engines.isEmpty && exposed.engines.isEmpty)
    }

    func testMalformedConfigurationsNeverStartAWidget() {
        let long = String(repeating: "x", count: 129)
        let changes: [(inout WidgetEngineConfiguration) -> Void] = [
            { $0.width = 4097 }, { $0.height = .nan }, { $0.scale = 0.5 }, { $0.theme = long }, { $0.locale = long }, { $0.cpuQuota = -1 },
            { $0.memoryLimitBytes = 0 }, { $0.maximumTimers = 4097 }, { $0.contentSafeArea = [0] }, { $0.chatType = "secret" },
            { $0.features = Set((0 ... 256).map(String.init)) }, { $0.features = [String(repeating: "x", count: 4097)] },
            { $0.localStorage = ["": String(repeating: "x", count: (1 << 20) + 1)] },
            { $0.publicData = String(repeating: "x", count: (1 << 20) + 1) }, { $0.viewerUsername = String(repeating: "x", count: 4097) },
        ]
        let lab = WidgetHelperLab(), trusting = WidgetHelperLab(helper: WidgetHelperLab.unchecked())
        for change in changes {
            let session = lab.open()
            lab.start(in: session, .small.with(change))
            waitUntil { lab.callbacks(session) == [.died("invalid widget options")] }
            let other = trusting.open()
            trusting.start(in: other, .small.with(change))
            waitUntil { trusting.callbacks(other) == [ended] }
        }
        let session = trusting.open()
        waitUntil { trusting.engines.count == changes.count + 1 }
        let start = IsolatedWriter.payload([session, WidgetEngineInput.message(.start(html: "", config: .small))])
        let truncated: [Data] = (0 ..< start.count).map { start.prefix($0) }, extended: Data = start + Data([0])
        for bytes in truncated + [extended] {
            XCTAssertEqual(trusting.submit(.widgetSend, bytes), .failure(.rejected(.malformedInput)))
        }
        XCTAssertTrue((lab.engines + trusting.engines).allSatisfy { $0.configuration == nil })
        XCTAssertEqual(trusting.submit(.widgetSend, start), .success(Data()))
        waitUntil { trusting.callbacks(session) == [loaded] }
        XCTAssertEqual(trusting.engines.last?.configuration, .small)
    }

    func testRequestsOverTheirLimitsAreNotSent() {
        let lab = WidgetHelperLab(), value = String(repeating: "x", count: 1 << 20)
        func themed(_ count: Int) -> WidgetEngineConfiguration {
            .small.with { $0.themeParameters = Dictionary(uniqueKeysWithValues: (0 ..< count).map { ("\($0)", value) }) }
        }
        let large = lab.open()
        lab.start(in: large, themed(15))
        waitUntil { lab.callbacks(large) == [loaded] }
        let session = lab.open()
        lab.start(in: session, themed(16))
        waitUntil { lab.callbacks(session) == [.died("invalid widget options")] && lab.engines.last?.log == ["close"] }
        XCTAssertEqual(lab.engines.map(\.html), ["", nil])
        let validator = lab.open(WidgetHelperLab.validator)
        lab.client.validate(WidgetValidatorRequest(call: .warm, texts: Array(repeating: "", count: 4097)), in: validator) { XCTAssertNil($0) }
        waitUntil { lab.callbacks(validator) == [.died("invalid widget options")] }
        XCTAssertEqual(lab.received(.widgetValidate), 0)
    }

    func testExcessOperationsEndTheSessionOnBothSides() {
        let tooMany = "[" + String(repeating: "0,", count: 200_000) + "0]"
        for ops in [WidgetEngineCallback.binaryOps(words: operations(200_001, words: 400_002), strings: Data(), canvas: nil), .ops(tooMany, canvas: nil)] {
            let lab = WidgetHelperLab { [loaded] engine, _ in [loaded, ops, loaded].forEach(engine.outbox.emit) }
            let session = lab.open()
            lab.start(in: session)
            waitUntil { lab.callbacks(session) == [loaded, .died("the widget callback payload was too large")] && lab.engines[0].log == ["close"] }

            let hostile = WidgetHelperLab()
            hostile.forge([loaded, ops])
            let victim = hostile.open()
            waitUntil { hostile.callbacks(victim) == [ended] }
        }
    }

    func testRepliesForAnotherSessionNeverReachTheHost() {
        let lab = WidgetHelperLab(), closed = lab.open()
        waitUntil { lab.engines.count == 1 }
        lab.client.close(closed)
        waitUntil { lab.engines[0].log == ["close"] }
        lab.forge([loaded], for: [closed, 99])
        let session = lab.open()
        lab.start(in: session)
        waitUntil { lab.callbacks(session) == [loaded] }
        XCTAssertEqual(lab.callbacks(closed), [])

        lab.forge(.widgetValidate) { _ in IsolatedWriter.payload([session, WidgetValidatorXPCInterface.encode(WidgetValidatorReply())]) }
        let validator = lab.open(WidgetHelperLab.validator)
        lab.client.validate(batch, in: validator) { XCTAssertNil($0) }
        waitUntil { lab.callbacks(validator) == [ended] }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(lab.launches, 1)
    }

    func testValidatorRepliesOutsideTheirLimitsNeverReachTheHost() {
        let deep = String(repeating: "[", count: 25) + String(repeating: "]", count: 25), long = "[" + String(repeating: "0,", count: 200_000) + "0]"
        let forged = [
            WidgetValidatorReply(text: deep), WidgetValidatorReply(text: long), WidgetValidatorReply(text: "[]", canvasIds: [1], canvasKeys: [0]),
            WidgetValidatorReply(canvasIds: [1, 2], canvasKeys: [0]), WidgetValidatorReply(canvasIds: [1]), WidgetValidatorReply(nodes: -1),
            WidgetValidatorReply(nodes: 1_000_001), WidgetValidatorReply(cpuMs: .infinity), WidgetValidatorReply(cpuMs: -1),
        ]
        for reply in forged {
            let lab = WidgetHelperLab(), session = lab.open(WidgetHelperLab.validator)
            lab.forge(.widgetValidate) { _ in IsolatedWriter.payload([session, WidgetValidatorXPCInterface.encode(reply)]) }
            lab.client.validate(batch, in: session) { XCTAssertNil($0) }
            waitUntil { lab.callbacks(session) == [ended] }
        }
        let lab = WidgetHelperLab(), session = lab.open(WidgetHelperLab.validator), done = expectation(description: "reply")
        let query = WidgetValidatorReply(text: "(min-width: 1px)) {", nodes: 1_000_000, cpuMs: 1)
        lab.forge(.widgetValidate) { _ in IsolatedWriter.payload([session, WidgetValidatorXPCInterface.encode(query)]) }
        lab.client.validate(WidgetValidatorRequest(call: .rewriteMediaQuery, text: "a"), in: session) {
            XCTAssertEqual($0, query)
            done.fulfill()
        }
        waitForExpectations(timeout: 5)
    }

    func testAClientThatGoesAwayClosesItsWidgets() {
        var limits = IsolatedLimits()
        limits.maximumRequests = 4
        let lab = WidgetHelperLab(limits: limits), kept = lab.open()
        waitUntil { lab.engines.count == 1 }
        var client: WidgetIsolatedClient? = WidgetIsolatedClient { [service = lab.service] in service }
        for _ in 0 ..< 8 { _ = client?.open(WidgetHelperLab.engine) { XCTFail("\($0) \($1)") } }
        waitUntil { lab.engines.count == 9 && lab.received(.widgetEvents) >= 2 }
        client = nil
        waitUntil { lab.engines.dropFirst().allSatisfy { $0.log == ["close"] } }
        XCTAssertEqual(lab.callbacks(kept), [])
        XCTAssertEqual(lab.engines[0].log, [])
    }

    func testOnlyAThemeChangeMayAnswerWithMoreThanItWasSent() {
        for (call, isAllowed) in [(WidgetValidatorRequest.Call.setTheme, true), (.ops, false), (.binary, false)] {
            let lab = WidgetHelperLab(), done = expectation(description: "reply")
            lab.client.validate(WidgetValidatorRequest(call: call, text: "3000000"), in: lab.open(WidgetHelperLab.validator)) {
                XCTAssertEqual($0 != nil, isAllowed, "\(call)")
                done.fulfill()
            }
            waitForExpectations(timeout: 5)
        }
    }

    func testCallbacksTheAppDidNotAllowNeverReachTheHost() {
        let link = WidgetEngineCallback.bridge(.openLink, ["https://example.com"]), chat = WidgetEngineCallback.bridge(.openTelegramLink, ["https://t.me/a"])
        let copy = WidgetEngineCallback.copyText("text"), haptic = WidgetEngineCallback.bridge(.haptic, ["selection"])
        let storage = WidgetEngineCallback.storage(local: ["k": "v"], session: nil)
        let question = WidgetEngineCallback.request(id: 1, data: "d", wallet: false), card = WidgetEngineCallback.request(id: 1, data: "d", wallet: true)
        let payment = WidgetEngineCallback.wallet(id: 1, .signData, validUntil: nil, fields: [:], messages: [], data: "d")
        let small = WidgetEngineConfiguration.small, queries = small.with { $0.canQuery = true }
        let background = small.with { ($0.canQuery, $0.canQueryInBackground, $0.hasWallet) = (true, true, true) }
        let wallet = small.with { ($0.canQuery, $0.hasWallet) = (true, true) }, lenient = small.with { $0.isStrict = false }
        let preview = small.with { ($0.canQuery, $0.canQueryInBackground, $0.hasWallet, $0.isStrict, $0.isPreview) = (true, true, true, false, true) }
        let cases: [(configuration: WidgetEngineConfiguration, gestures: [Int], callbacks: [WidgetEngineCallback], isAllowed: Bool)] = [
            (small, [], [link], false), (small, [], [chat], false), (small, [], [copy], false), (small, [1], [link], true), (small, [1], [chat], true),
            (small, [1], [link, copy], false), (small, [1, 1], [link, copy], false), (small, [1, 2], [link, copy], true),
            (lenient, [], [link, copy, chat], true), (small, [1], [question], false), (queries, [], [question], false), (queries, [1], [question], true),
            (queries, [1], [link, question], false), (background, [], [question], true), (queries, [1], [card], false), (background, [], [card], false),
            (wallet, [1], [card], true), (small, [1], [payment], false), (queries, [1], [payment], false), (wallet, [], [payment], false),
            (wallet, [1], [link, payment], true), (small, [], [haptic, storage], true), (preview, [1], [haptic], false), (preview, [1], [storage], false),
            (preview, [1], [link], false), (preview, [1], [copy], false), (preview, [1], [question], false), (preview, [1], [card], false),
            (preview, [1], [payment], false),
        ]
        for (index, item) in cases.enumerated() {
            let lab = WidgetHelperLab { [loaded] engine, _ in (item.callbacks + [loaded]).forEach(engine.outbox.emit) }
            let session = lab.open()
            for gesture in item.gestures { lab.client.send(.message(.activationEvent("{}", gesture: gesture)), to: session) }
            lab.start(in: session, item.configuration)
            waitUntil { lab.callbacks(session).last == (item.isAllowed ? loaded : ended) }
            XCTAssertEqual(lab.callbacks(session).contains(item.callbacks[item.callbacks.count - 1]), item.isAllowed, "\(index)")
        }
    }

    func testCallbacksBeforeTheStartAndForAValidatorNeverReachTheHost() {
        for callback in [WidgetEngineCallback.bridge(.openLink, ["https://example.com"]), .bridge(.haptic, ["selection"]), .storage(local: [:], session: nil)] {
            let lab = WidgetHelperLab()
            lab.forge([callback])
            let session = lab.open()
            lab.client.send(.message(.activationEvent("{}", gesture: 1)), to: session)
            waitUntil { lab.callbacks(session) == [ended] }
        }
        let lab = WidgetHelperLab()
        lab.forge([loaded])
        let validator = lab.open(WidgetHelperLab.validator)
        waitUntil { lab.callbacks(validator) == [ended] }
    }

    func testCallbacksMustContinueTheirSession() {
        func batch(_ first: Int, _ callbacks: WidgetEngineCallback...) -> WidgetCallbackBatch {
            WidgetIsolatedPayload.batches(WidgetIsolatedPayload.encode([(1, first, callbacks.map(\.record))]))![0]
        }
        func query(_ id: Int) -> WidgetEngineCallback { .query(id: id, "{}") }
        func request(_ id: Int) -> WidgetEngineCallback { .request(id: id, data: "a", wallet: false) }
        func answer(_ id: Int) -> WidgetEngineInput { .message(.answer(request: id, answered: true, result: nil, failure: nil)) }
        var ledger = WidgetCallbackLedger()
        func assertAccepts(_ inputs: [(WidgetEngineInput, Bool)], line: UInt = #line) {
            for (index, input) in inputs.enumerated() { XCTAssertEqual(ledger.accept(input.0), input.1, "\(index)", line: line) }
        }
        func assertRefuses(_ batches: WidgetCallbackBatch..., line: UInt = #line) {
            for (index, batch) in batches.enumerated() {
                var copy = ledger
                XCTAssertFalse(copy.accept(batch), "\(index)", line: line)
            }
        }
        let configuration = WidgetEngineConfiguration.small.with { ($0.canQuery, $0.canQueryInBackground) = (true, true) }
        assertAccepts([(.open(WidgetHelperLab.engine, client: 1), true), (.message(.start(html: "", config: configuration)), true)])
        XCTAssertTrue(ledger.accept(batch(1, loaded, query(1), request(1))))
        assertRefuses(batch(1, loaded), batch(3, loaded), batch(5, loaded), batch(4, query(2)), batch(4, request(2)))
        assertRefuses(batch(4, .morphed(call: 1, true)), batch(4, loaded, .evaluated(call: 1, nil)))
        assertAccepts([(.answer(query: 2, ""), false), (.answer(query: 1, ""), true), (.answer(query: 1, ""), false)])
        assertAccepts([(answer(2), false), (answer(1), true), (answer(1), false)])
        assertRefuses(batch(4, query(1)), batch(4, query(3)), batch(4, request(1)), batch(4, request(3)))
        assertAccepts([(.call(id: 1, .morph("")), true), (.call(id: 1, .morph("")), false), (.call(id: 1, .evaluate("")), true), (.call(id: 1, .evaluate("")), false)])
        XCTAssertTrue(ledger.accept(batch(4, .morphed(call: 1, false), .evaluated(call: 1, nil), query(2), request(2))))
        assertRefuses(batch(8, .morphed(call: 1, false)), batch(8, .evaluated(call: 1, nil)))
    }

    func testNothingArrivesAfterShutdown() {
        let late: [WidgetEngineCallback] = [loaded, .died("again"), .bridge(.openLink, ["https://example.com"])]
        let lab = WidgetHelperLab { engine, reason in ([.died(reason)] + late).forEach(engine.outbox.emit) }
        let stopped = lab.open()
        lab.start("limit", in: stopped)
        waitUntil { lab.engines.first?.log == ["close"] }
        let closed = lab.open()
        waitUntil { lab.engines.count == 2 }
        lab.client.close(closed)
        late.forEach(lab.engines[1].outbox.emit)
        for session in [stopped, closed] {
            lab.client.send(.message(.event("late")), to: session)
            lab.client.send(.call(id: 1, .morph("")), to: session)
        }
        waitUntil { lab.engines[1].log == ["close"] }
        let engine = lab.engines[1]
        DispatchQueue(label: "late query").async { engine.note(engine.outbox.query("{}")) }
        waitUntil { engine.log == ["close", "{\"error\":\"dead\"}"] }
        XCTAssertEqual(lab.callbacks(stopped), [.died("limit")])
        XCTAssertEqual(lab.callbacks(closed), [])
        XCTAssertEqual(lab.engines[0].log, ["close"])
    }

    func testAHelperSendsNothingAfterTheEndOfAWidget() {
        let lab = WidgetHelperLab { [loaded] engine, _ in
            [.died("limit"), loaded, .died("again")].forEach(engine.outbox.emit)
            engine.note(engine.outbox.query("{}"))
        }
        for input in [WidgetEngineInput.open(WidgetHelperLab.engine, client: 1), .message(.start(html: "", config: .small))] {
            XCTAssertEqual(lab.submit(.widgetSend, IsolatedWriter.payload([7, input])), .success(Data()))
        }
        waitUntil { lab.engines.first?.log == ["{\"error\":\"dead\"}"] }
        let reply = try? lab.submit(.widgetEvents, IsolatedWriter.payload([1])).get()
        XCTAssertEqual(reply.flatMap(WidgetIsolatedPayload.batches)?.map(\.callbacks), [[.died("limit")]])
    }

    func testAQuestionEndsWithItsWidget() {
        let lab = WidgetHelperLab { engine, _ in for _ in 0 ..< 2 { engine.note(engine.outbox.query("{}")) } }
        func send(_ input: WidgetEngineInput) { XCTAssertEqual(lab.submit(.widgetSend, IsolatedWriter.payload([7, input])), .success(Data())) }
        func heard() -> [[WidgetEngineCallback]]? {
            (try? lab.submit(.widgetEvents, IsolatedWriter.payload([1])).get()).flatMap(WidgetIsolatedPayload.batches)?.map(\.callbacks)
        }
        send(.open(WidgetHelperLab.engine, client: 1))
        send(.message(.start(html: "", config: .small)))
        XCTAssertEqual(heard(), [[.query(id: 1, "{}")]])
        send(.answer(query: 1, "answer"))
        XCTAssertEqual(heard(), [[.query(id: 2, "{}")]])
        lab.engines.first?.outbox.emit(.died("limit"))
        waitUntil { lab.engines.first?.log == ["answer", "{\"error\":\"dead\"}"] }
    }

    func testClosingDropsTheReplyOnItsWayAndTheRequestsBehindIt() {
        let entered = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0), done = expectation(description: "replies")
        done.expectedFulfillmentCount = 2
        let lab = WidgetHelperLab(onBatch: {
            entered.signal()
            goOn.wait()
        })
        let session = lab.open(WidgetHelperLab.validator)
        for _ in 0 ..< 2 {
            lab.client.validate(batch, in: session) {
                XCTAssertNil($0)
                done.fulfill()
            }
        }
        entered.wait()
        lab.client.close(session)
        goOn.signal()
        waitForExpectations(timeout: 5)
        waitUntil { lab.received(.widgetSend) == 2 }
        XCTAssertEqual(lab.received(.widgetValidate), 1)
    }

    func testAQueryIsAnsweredOnceAndOnlyWithinItsLimit() {
        let lab = WidgetHelperLab { engine, _ in
            engine.note(engine.outbox.query("\"" + String(repeating: "x", count: 1 << 20) + "\""))
            for _ in 0 ..< 2 { engine.note(engine.outbox.query("{}")) }
        }
        let session = lab.open()
        lab.start(in: session)
        waitUntil { lab.callbacks(session) == [.query(id: 1, "{}")] }
        let other = IsolatedWriter.payload([session, WidgetEngineInput.answer(query: 2, "for another query")])
        XCTAssertEqual(lab.submit(.widgetSend, other), .success(Data()))
        for answer in ["first", "again"] { lab.client.send(.answer(query: 1, answer), to: session) }
        waitUntil { lab.callbacks(session) == [.query(id: 1, "{}"), .query(id: 2, "{}")] }
        lab.client.send(.answer(query: 2, "second"), to: session)
        waitUntil { lab.engines[0].log == ["{\"error\":\"invalid query\"}", "first", "second"] }
    }

    func testSessionsOfOneHelperStayApart() {
        let lab = WidgetHelperLab { [loaded] engine, html in
            engine.outbox.emit(loaded)
            if html == "asks" { engine.note(engine.outbox.query("{}")) }
        }
        let first = lab.open(), second = lab.open()
        lab.start("asks", in: first)
        lab.start(in: second)
        waitUntil { lab.callbacks(first) == [loaded, .query(id: 1, "{}")] && lab.callbacks(second) == [loaded] }
        let asking = lab.engines.first { $0.log.isEmpty && $0.html == "asks" }
        lab.client.send(.answer(query: 1, "for the other widget"), to: second)
        lab.client.send(.message(.event("b")), to: second)
        waitUntil { lab.engines.contains { $0.log == ["event b"] } }
        lab.client.close(first)
        waitUntil { asking?.log.sorted() == ["close", "{\"error\":\"dead\"}"] }
        lab.client.send(.message(.event("c")), to: second)
        waitUntil { lab.engines.contains { $0.log == ["event b", "event c"] } }
        XCTAssertEqual(lab.callbacks(second), [loaded])
        XCTAssertEqual(lab.launches, 1)
    }

    func testTwoClientsOfOneHelperStayApart() {
        let lab = WidgetHelperLab { [loaded] engine, html in
            for _ in 0 ..< (Int(html) ?? 1) {
                engine.outbox.emit(loaded)
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        let other = WidgetIsolatedClient { [service = lab.service] in service }, heard = expectation(description: "loaded")
        heard.expectedFulfillmentCount = 50
        let first = lab.open(), second = other.open(WidgetHelperLab.engine) { [loaded] in
            XCTAssertEqual($1, loaded)
            heard.fulfill()
        }
        lab.start(in: first)
        waitUntil { lab.callbacks(first) == [loaded] }
        other.send(.message(.start(html: "50", config: .small)), to: second)
        waitForExpectations(timeout: 10)
        other.close(second)
        waitUntil { lab.engines.contains { $0.html == "50" && $0.log == ["close"] } }
        XCTAssertEqual(lab.callbacks(first), [loaded])
        XCTAssertEqual(lab.launches, 1)
    }

    func testManyClientsLeaveRoomForNewWidgets() {
        let lab = WidgetHelperLab(), kept = lab.open()
        var others: [WidgetIsolatedClient] = []
        for _ in 0 ..< 10 {
            let client = WidgetIsolatedClient { [service = lab.service] in service }, heard = expectation(description: "loaded")
            let widget = client.open(WidgetHelperLab.engine) { [loaded] in if $1 == loaded { heard.fulfill() } }
            client.send(.message(.start(html: "", config: .small)), to: widget)
            wait(for: [heard], timeout: 10)
            others.append(client)
        }
        XCTAssertEqual(lab.engines.flatMap(\.log), [])
        others.removeAll()
        waitUntil { lab.engines.filter { $0.log == ["close"] }.count == 10 }
        waitUntil {
            let asked = lab.received(.widgetEvents)
            Thread.sleep(forTimeInterval: 0.2)
            return lab.received(.widgetEvents) - asked < 3
        }
        XCTAssertEqual(lab.callbacks(kept), [])
        XCTAssertEqual(lab.launches, 1)
    }

    func testALostHelperEndsItsSessionsOnce() {
        let lab = WidgetHelperLab(), alone = lab.open()
        waitUntil { lab.received(.widgetEvents) == 1 }
        lab.crash()
        waitUntil { lab.callbacks(alone) == [ended] }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(lab.launches, 1)
        let lost = [lab.open(), lab.open()]
        waitUntil { lab.engines.count == 3 && lab.received(.widgetEvents) == 2 }
        lab.crash()
        waitUntil { lost.allSatisfy { lab.callbacks($0) == [ended] } }
        let next = lab.open()
        lab.start(in: next)
        waitUntil { lab.callbacks(next) == [loaded] }
        let stale = IsolatedWriter.payload([lost[0], WidgetEngineInput.message(.event("stale"))])
        XCTAssertEqual(lab.submit(.widgetSend, stale), .failure(.rejected(.malformedInput)))
        XCTAssertEqual(lost.map(lab.callbacks), [[ended], [ended]])
        XCTAssertEqual(lab.launches, 3)
        XCTAssertTrue(IsolatedHelper.widgetEngine.completesInOrder)
    }

    func testACallThatTakesTooLongEndsTheHelper() {
        let goOn = DispatchSemaphore(value: 0), lab = WidgetHelperLab(helper: WidgetHelperLab.unchecked(timeLimit: 1), onBatch: { goOn.wait() })
        let widget = lab.open(), validator = lab.open(WidgetHelperLab.validator)
        lab.client.validate(batch, in: validator) { XCTAssertNil($0) }
        waitUntil { [widget, validator].allSatisfy { lab.callbacks($0) == [ended] } }
        goOn.signal()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual([widget, validator].map(lab.callbacks), [[ended], [ended]])
        XCTAssertEqual(lab.launches, 1)
    }

    func testAWidgetClosedWhileItsLossIsReportedHearsNothing() {
        let lab = WidgetHelperLab()
        var sessions: [Int] = []
        let closeOthers = { [ended] (session: Int, callback: WidgetEngineCallback) in
            if callback == ended { sessions.filter { $0 != session }.forEach(lab.client.close) }
        }
        sessions = (0 ..< 4).map { _ in lab.open(onCallback: closeOthers) }
        sessions.forEach { lab.start(in: $0) }
        waitUntil { sessions.allSatisfy { lab.callbacks($0) == [loaded] } }
        lab.crash()
        waitUntil { sessions.contains { lab.callbacks($0) == [loaded, ended] } }
        let done = expectation(description: "every loss is reported")
        lab.client.validate(batch, in: sessions[0]) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(sessions.flatMap(lab.callbacks).filter { $0 == ended }.count, 1)
    }

    func testARefusedWaitingRequestEndsTheWidgetsWhoseCallbacksItLost() {
        let lab = WidgetHelperLab(), session = lab.open()
        waitUntil { lab.received(.widgetEvents) == 1 }
        lab.answerWaitingRequest(.failure(.internalError))
        waitUntil { lab.callbacks(session) == [ended] && lab.engines[0].log == ["close"] }
        XCTAssertEqual(lab.launches, 1)
    }

    func testAWidgetThatStillWaitsToOpenGetsTheNextHelper() {
        let entered = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let lab = WidgetHelperLab(helper: WidgetHelperLab.unchecked(concurrency: 2), onBatch: {
            entered.signal()
            goOn.wait()
        })
        let validator = lab.open(WidgetHelperLab.validator)
        lab.client.validate(batch, in: validator) { XCTAssertNil($0) }
        entered.wait()
        let widget = lab.open()
        lab.start(in: widget)
        lab.crash()
        goOn.signal()
        waitUntil { lab.callbacks(widget) == [loaded] && lab.callbacks(validator) == [ended] }
        XCTAssertEqual(lab.launches, 2)
        lab.crash()
        waitUntil { lab.callbacks(widget) == [loaded, ended] }
    }

    func testTheHelperStopsAfterItsLastWidget() {
        var limits = IsolatedLimits()
        limits.idleTime = 0.1
        let lab = WidgetHelperLab(limits: limits), session = lab.open()
        Thread.sleep(forTimeInterval: 0.3)
        lab.start(in: session)
        waitUntil { lab.callbacks(session) == [loaded] }
        XCTAssertEqual(lab.launches, 1)
        lab.client.close(session)
        Thread.sleep(forTimeInterval: 1)
        let next = lab.open()
        lab.start(in: next)
        waitUntil { lab.callbacks(next) == [loaded] }
        XCTAssertEqual(lab.launches, 2)
    }

    func testAHelperThatKeepsEndingIsNotStartedAgain() {
        let lab = WidgetHelperLab()
        for round in 1 ... 8 {
            let session = lab.open()
            waitUntil { lab.received(.widgetEvents) == round }
            lab.crash()
            waitUntil { lab.callbacks(session) == [ended] }
        }
        let session = lab.open()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(lab.launches, 8)
        XCTAssertEqual(lab.callbacks(session), [])
    }

    func testAFloodEndsItsWidgetOnly() {
        let large = WidgetEngineCallback.binaryOps(words: operations(0, words: 0), strings: Data(count: 20 << 20), canvas: nil)
        for flood in [Array(repeating: loaded, count: 4096), [loaded, large, large]] {
            let flooded = DispatchSemaphore(value: 0)
            let lab = WidgetHelperLab { engine, _ in
                flood.forEach(engine.outbox.emit)
                flooded.signal()
            }
            let quiet = lab.open()
            let session = lab.open { [unowned lab] session, _ in if lab.callbacks(session).count == 1 { flooded.wait() } }
            lab.start(in: session)
            waitUntil { lab.callbacks(session).last == .died("the widget engine callback budget was exceeded") }
            XCTAssertLessThan(lab.callbacks(session).dropLast().count, flood.count)
            lab.client.send(.message(.event("alive")), to: quiet)
            waitUntil { lab.engines.contains { $0.log == ["event alive"] } }
            XCTAssertEqual(lab.callbacks(quiet), [])
        }
    }

    func testAWidgetMayDrawMoreThanTheBudgetOverTime() {
        let large = WidgetEngineCallback.binaryOps(words: operations(0, words: 0), strings: Data(count: 20 << 20), canvas: nil)
        let lab = WidgetHelperLab { engine, _ in
            for _ in 0 ..< 3 {
                engine.outbox.emit(large)
                engine.note(engine.outbox.query("{}"))
            }
        }
        let session = lab.open { [unowned lab] session, callback in
            if case let .query(id, _) = callback { lab.client.send(.answer(query: id, "drawn"), to: session) }
        }
        lab.start(in: session)
        waitUntil { lab.engines.first?.log == ["drawn", "drawn", "drawn"] }
        XCTAssertEqual(lab.callbacks(session), (1 ... 3).flatMap { [large, .query(id: $0, "{}")] })
    }

    func testLargeBatchesOfTwoWidgetsShareNoReply() {
        let large = WidgetEngineCallback.binaryOps(words: operations(0, words: 0), strings: Data(count: 20 << 20), canvas: nil)
        let emitted = DispatchSemaphore(value: 0)
        let lab = WidgetHelperLab { [loaded] engine, html in
            engine.outbox.emit(html.isEmpty ? loaded : large)
            emitted.signal()
        }
        let widgets = [lab.open(), lab.open()]
        let first = lab.open { _, _ in for _ in 0 ... widgets.count { emitted.wait() } }
        lab.start(in: first)
        for widget in widgets { lab.start("large", in: widget) }
        waitUntil { widgets.allSatisfy { lab.callbacks($0) == [large] } }
        XCTAssertEqual(lab.callbacks(first), [loaded])
    }

    func testAFullReplyStaysWithinItsLimit() {
        let large = WidgetEngineCallback.binaryOps(words: operations(0, words: 0), strings: Data(count: (32 << 20) - 136), canvas: nil)
        let log = WidgetEngineCallback.log(level: "", String(repeating: "x", count: 4000)), small = WidgetEngineCallback.log(level: "", "").record.count
        let left = IsolatedOperation.widgetEvents.maximumReplyBytes - large.record.count - 4 - 16 * (log.record.count + 4) - 4 - small
        let callbacks = [large] + Array(repeating: log, count: 16) + [.log(level: "", String(repeating: "x", count: left))]
        let lab = WidgetHelperLab { engine, _ in
            callbacks.forEach(engine.outbox.emit)
            engine.note("done")
        }
        for input in [WidgetEngineInput.open(WidgetHelperLab.engine, client: 1), .message(.start(html: "", config: .small))] {
            XCTAssertEqual(lab.submit(.widgetSend, IsolatedWriter.payload([7, input])), .success(Data()))
        }
        waitUntil { lab.engines.first?.log == ["done"] }
        let replies = (0 ..< 2).compactMap { _ in try? lab.submit(.widgetEvents, IsolatedWriter.payload([1])).get() }
        XCTAssertEqual(replies.compactMap(WidgetIsolatedPayload.batches).flatMap { $0.flatMap(\.callbacks) }, callbacks)
    }

    func testAHelperTakesALimitedNumberOfSessions() {
        let lab = WidgetHelperLab(), widget = lab.open(), validators = (0 ..< 255).map { _ in lab.open(WidgetHelperLab.validator) }
        let done = expectation(description: "open")
        done.expectedFulfillmentCount = validators.count
        for validator in validators { lab.client.validate(batch, in: validator) { if $0 != nil { done.fulfill() } } }
        waitForExpectations(timeout: 20)
        waitUntil { lab.engines.count == 1 }
        let excess = lab.open()
        waitUntil { lab.callbacks(excess) == [ended] }
        lab.client.close(widget)
        waitUntil { lab.engines[0].log == ["close"] }
        let next = lab.open()
        lab.start(in: next)
        waitUntil { lab.callbacks(next) == [loaded] }
        XCTAssertTrue(validators.allSatisfy { lab.callbacks($0).isEmpty })
    }

    func testAQuietWidgetOutlivesItsWaitingRequests() {
        let lab = WidgetHelperLab(helper: WidgetHelperLab.unchecked(timeLimit: 1.5), script: { [loaded] engine, _ in
            for _ in 0 ..< 20 {
                engine.outbox.emit(loaded)
                Thread.sleep(forTimeInterval: 0.1)
            }
        })
        let other = WidgetIsolatedClient { [service = lab.service] in service }, heard = expectation(description: "loaded")
        heard.expectedFulfillmentCount = 20
        let quiet = lab.open(), busy = other.open(WidgetHelperLab.engine) { _, _ in heard.fulfill() }
        other.send(.message(.start(html: "", config: .small)), to: busy)
        wait(for: [heard], timeout: 10)
        other.close(busy)
        waitUntil { lab.engines.contains { $0.log == ["close"] } }
        let asked = lab.received(.widgetEvents)
        waitUntil { lab.received(.widgetEvents) >= asked + 2 }
        XCTAssertEqual(lab.callbacks(quiet), [])
        XCTAssertEqual(lab.launches, 1)
    }

    func testAFullQueueDelaysWidgetsAndEndsNone() {
        var limits = IsolatedLimits()
        limits.maximumRequests = 2
        let entered = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let lab = WidgetHelperLab(limits: limits, script: { [loaded] engine, _ in
            engine.outbox.emit(loaded)
            entered.wait()
            for _ in 0 ..< 3 { engine.outbox.emit(loaded) }
        }, onBatch: {
            entered.signal()
            goOn.wait()
        })
        let widget = lab.open { [unowned lab] session, _ in if lab.callbacks(session).count == 2 { entered.wait() } }
        let validators = [lab.open(WidgetHelperLab.validator), lab.open(WidgetHelperLab.validator)]
        lab.start(in: widget)
        waitUntil { lab.callbacks(widget) == [loaded] }
        for validator in validators { lab.client.validate(WidgetValidatorRequest(call: .ops, text: "[]"), in: validator) { XCTAssertEqual($0?.text, "dark 0") } }
        for index in 0 ..< 5 { lab.client.send(.message(.event("\(index)")), to: widget) }
        waitUntil { lab.received(.widgetValidate) == 2 }
        Thread.sleep(forTimeInterval: 0.1)
        for _ in validators { goOn.signal() }
        waitUntil { lab.callbacks(widget).count == 4 && lab.engines[0].log.count == 5 }
        XCTAssertEqual(lab.engines[0].log, (0 ..< 5).map { "event \($0)" })
        XCTAssertEqual(([widget] + validators).map(lab.callbacks), [Array(repeating: loaded, count: 4), [], []])
    }

    func testAHelperThatAnswersNothingIsAskedAtAMeasuredPace() {
        let helpers = HeadlessIsolatedHelpers(), name = IsolatedHelper.widgetEngine.name
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.widgetEngine), client = WidgetIsolatedClient { service }
        let missing = expectation(description: "no helper")
        _ = client.open(WidgetHelperLab.engine) { [ended] in if $1 == ended { missing.fulfill() } }
        waitForExpectations(timeout: 5)
        let foreign = WidgetIsolatedPayload.encode([(7, 1, [loaded.record])])
        helpers.handle(name) { $1(.reply($0.operation == .widgetEvents ? foreign : Data())) }
        let session = client.open(WidgetHelperLab.engine) { XCTFail("\($0) \($1)") }
        Thread.sleep(forTimeInterval: 0.3)
        client.close(session)
        XCTAssertTrue((2 ... 40).contains(helpers.receivedPayloads(of: name).count))
    }
}
