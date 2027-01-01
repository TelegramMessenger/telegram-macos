import XCTest
@testable import ChatHistoryPosition

final class PackingTests: XCTestCase {
    private let lines = Lines(viewportPx: 600, topPx: 0, bottomPx: 600, scale: PixelScale(factor: 1))
    private var time = 10.0

    private func row(_ key: Int64, _ height: Px = 100) -> RowSpec {
        RowSpec(key: RowKey(key), heightPx: height, order: HistoryOrder(major: key))
    }

    private func snapshot(_ engine: PositionEngine, top: PresentedPoint? = nil) -> Snapshot {
        time += 1
        var snapshot = Snapshot.testSnapshot(time: time, offset: engine.offsetPx)
        snapshot.top = top
        return snapshot
    }

    private func opened(at placement: OpeningPlacement = .newest, configuration: PositionConfiguration = PositionConfiguration()) -> PositionEngine {
        let engine = PositionEngine(lines: lines, configuration: configuration)
        _ = engine.openFixture((1...50).map { row($0) }, at: placement, initialLines: lines, animated: false, snapshot: snapshot(engine))
        return engine
    }

    private func send(_ engine: PositionEngine, _ kind: IntentKind, window: WindowEdges = .whole,
                      resolutions: [TargetResolution] = []) -> (IntentId, Decision) {
        let id = engine.mintIntentId()
        let rows = engine.rows.map { RowSpec(key: $0.key, heightPx: $0.heightPx, order: $0.order) }
        let transaction = PositionTransaction(rows: .window(rows), window: window, intents: [Intent(id: id, kind: kind)], resolutions: resolutions)
        return (id, engine.apply(transaction, snapshot: snapshot(engine)))
    }

    private func resolve(_ engine: PositionEngine, _ resolution: TargetResolution, tall: RowKey? = nil) -> Decision {
        let rows = engine.rows.map { RowSpec(key: $0.key, heightPx: $0.key == tall ? 900 : $0.heightPx, order: $0.order) }
        return engine.apply(PositionTransaction(rows: .window(rows), resolutions: [resolution]), snapshot: snapshot(engine))
    }

    func testEveryKindOfRowChangeGoesThroughTheWholeWindow() {
        let engine = opened(at: .saved(RowKey(20), distancePx: 0, order: HistoryOrder(major: 20)))
        var window = (1...50).map { row($0) }
        func check(_ name: String, anchor: Int64 = 20, removed: [Int64] = []) {
            let decision = engine.apply(PositionTransaction(rows: .window(window)), snapshot: snapshot(engine))
            XCTAssertEqual(decision.removedKeys.map(\.raw).sorted(), removed, name)
            XCTAssertEqual(engine.rows.map { $0.key }, window.map { $0.key }, name)
            XCTAssertEqual(engine.rows.map { $0.heightPx }, window.map { $0.heightPx }, name)
            XCTAssertEqual(engine.topPx(of: RowKey(anchor)).map { $0 - decision.offsetPx }, 0, name)
        }
        var inserted = row(100, 70)
        inserted.location = .start
        window.insert(inserted, at: 9)
        check("insert")
        window[40].heightPx = 140
        window[40].location = .whole
        check("update")
        window.removeAll { $0.key.raw == 5 }
        check("delete", removed: [5])
        window.insert(window.remove(at: window.firstIndex { $0.key.raw == 30 }!), at: 2)
        check("move")
        let merged = window.firstIndex { $0.key.raw == 12 }!
        window.replaceSubrange(merged...(merged + 1), with: [row(101, 150)])
        check("regroup", removed: [12, 13])
        for index in window.indices {
            window[index].heightPx *= 2
            window[index].location = .reflow
        }
        check("reflow")
        window[window.firstIndex { $0.key.raw == 25 }!] = row(102, 200)
        check("rename", removed: [25])
        let old = window.map { $0.key.raw }.sorted()
        window = (200...230).map { row($0) }
        let replaced = engine.apply(PositionTransaction(rows: .window(window)), snapshot: snapshot(engine))
        XCTAssertEqual(replaced.removedKeys.map(\.raw).sorted(), old)
        XCTAssertEqual(engine.rows.map { $0.key }, window.map { $0.key })
    }

    func testEveryOpeningAndItsHoldComeBack() {
        let cases: [(OpeningPlacement, HoldKind)] = [
            (.unread(divider: RowKey(20)), .openingUnread), (.anchorOnly(RowKey(20)), .openingAnchorOnly),
            (.focus(RowKey(20), FocusRect(minPx: 10, maxPx: 30)), .openingFocus), (.oldest, .openingOldest),
        ]
        for (placement, hold) in cases {
            let engine = PositionEngine(lines: lines)
            let request = HighlightRequest(kind: .quote, payload: 77)
            let intent = Intent(id: engine.mintIntentId(), kind: .open(Opening(placement: placement, highlight: request)))
            let decision = engine.apply(PositionTransaction(rows: .window((1...50).map { row($0) }), lines: lines, intents: [intent], cause: .opening), snapshot: snapshot(engine))
            XCTAssertEqual(decision.mode.hold, hold, "\(placement)")
            XCTAssertEqual(decision.instantReason, .openingFrameZero, "\(placement)")
            XCTAssertEqual(decision.appliedIntents, [intent.id], "\(placement)")
        }
    }

    func testEveryReasonTheEngineGivesIsReadBack() {
        var engine = opened()
        XCTAssertEqual(send(engine, .toOldest(animated: true)).1.mode.navigationPlacement, .oldestEdge)
        XCTAssertEqual(send(opened(), .toOldest(animated: false)).1.instantReason, .instantPlacement)
        var reduced = PositionConfiguration()
        reduced.motion = .reduced
        engine = opened(configuration: reduced)
        XCTAssertEqual(send(engine, .jump(Jump(target: .loaded(RowKey(10))))).1.instantReason, .reducedMotion)

        engine = opened()
        let rect = send(engine, .jump(Jump(target: .loaded(RowKey(10)), rect: FocusRect(minPx: 20, maxPx: 60), animated: false))).1
        XCTAssertEqual(rect.offsetPx, 650)
        XCTAssertEqual(send(engine, .jump(Jump(target: .loaded(RowKey(10))))).1.ended.map(\.reason), [.noMotion])
        XCTAssertEqual(send(engine, .toNewest(ToNewest(animated: false, reason: .other))).1.instantReason, .instantPlacement)
        XCTAssertEqual(send(engine, .reveal(RowKey(5), animated: false)).1.offsetPx, 400)

        var window = (1...50).map { row($0) }
        var shorter = lines
        shorter.viewportPx = 500
        shorter.bottomPx = 500
        XCTAssertEqual(engine.apply(PositionTransaction(rows: .window(window), lines: shorter), snapshot: snapshot(engine)).instantReason, .viewportHeight)
        for index in window.indices {
            window[index].heightPx = 130
            window[index].location = .reflow
        }
        XCTAssertEqual(engine.apply(PositionTransaction(rows: .window(window), cause: .width), snapshot: snapshot(engine)).instantReason, .reflow)

        engine = opened()
        window = (1...50).map { row($0) }
        let (prompt, _) = send(engine, .promptHold(RowKey(50), gapPx: 4))
        XCTAssertEqual(engine.handle(.navigationMotionEnded(prompt), snapshot: snapshot(engine)).mode.hold, .prompt)
        var releases: [HoldRelease] = []
        for key in Int64(51)...56 {
            window.append(row(key))
            releases += [engine.apply(PositionTransaction(rows: .window(window)), snapshot: snapshot(engine)).holdRelease].compactMap { $0 }
        }
        XCTAssertEqual(releases, [.promptSlackExhausted])

        engine = opened(at: .unread(divider: RowKey(44)))
        let yielded = engine.apply(PositionTransaction(rows: .window((1...46).map { row($0) })), snapshot: snapshot(engine))
        XCTAssertEqual(yielded.holdRelease, .yieldAtNewestEdge)

        engine = opened()
        let (far, _) = send(engine, .jump(Jump(target: .unloaded(HistoryRef(raw: 3)))), window: WindowEdges(containsOldest: false, containsNewest: true))
        let swapped = engine.apply(PositionTransaction(rows: .window((200...260).map { row($0) }), window: WindowEdges(containsOldest: false, containsNewest: false), resolutions: [.found(far, RowKey(230), nil)]), snapshot: snapshot(engine))
        guard case .start(let start) = swapped.navigation else { return XCTFail("did not glide") }
        XCTAssertEqual(start.style, .carousel)
    }

    func testEveryIntentAndResolutionReachesTheEngine() {
        let engine = opened()
        let older = WindowEdges(containsOldest: false, containsNewest: true)
        let (far, asked) = send(engine, .jump(Jump(target: .unloaded(HistoryRef(raw: 7)))), window: older)
        XCTAssertEqual(asked.requests, [.loadWindow(.around(HistoryRef(raw: 7)), for: far)])
        XCTAssertEqual(asked.timers.map(\.kind), [.showProgress(far)])
        XCTAssertEqual(engine.handle(.timer(asked.timers[0]), snapshot: snapshot(engine)).requests, [.progress(far, visible: true)])
        let missing = resolve(engine, .missing(far))
        XCTAssertEqual(missing.ended.map(\.reason), [.missing])
        XCTAssertEqual(missing.requests, [.progress(far, visible: false), .toast(.messageNotFound)])

        let (oldest, toOldest) = send(engine, .toOldest(animated: true), window: older)
        XCTAssertEqual(toOldest.requests, [.loadWindow(.oldest, for: oldest)])
        let (newest, toNewest) = send(engine, .toNewest(ToNewest(animated: true, reason: .send)), window: WindowEdges(containsOldest: true, containsNewest: false))
        XCTAssertEqual(toNewest.requests, [.cancelWindow(oldest), .loadWindow(.newest, for: newest), .loadPage(.newer)])

        let (quoted, _) = send(engine, .jump(Jump(target: .unloaded(HistoryRef(raw: 8)))), window: older)
        XCTAssertTrue(resolve(engine, .quoteMissing(quoted, RowKey(10))).requests.contains(.toast(.quoteNotFound)))
        let (focused, _) = send(engine, .jump(Jump(target: .unloaded(HistoryRef(raw: 9)))), window: older)
        let found = resolve(engine, .found(focused, RowKey(40), FocusRect(minPx: 700, maxPx: 730)), tall: RowKey(40))
        XCTAssertEqual(found.mode.navigationPlacement, .rect(RowKey(40), FocusRect(minPx: 700, maxPx: 730)))

        XCTAssertEqual(send(engine, .jump(Jump(target: .loaded(RowKey(10)), placement: .top(gapPx: 5)))).1.mode.navigationPlacement, .top(RowKey(10), gapPx: 5))
        XCTAssertEqual(send(engine, .jump(Jump(target: .loaded(RowKey(45)), placement: .minimalVisible))).1.mode.navigationPlacement, .minimalVisible(RowKey(45)))
        for kind: IntentKind in [.goDown, .reselect, .keepInPlace(RowKey(44)), .reveal(RowKey(3), animated: true),
                                 .ownSend(RowKey(50)), .promptHold(RowKey(50), gapPx: 4)] {
            let (id, decision) = send(engine, kind)
            XCTAssertEqual(decision.appliedIntents, [id], "\(kind)")
        }
    }

    func testEveryEventAndHighlightCommandReachesTheEngine() {
        var configuration = PositionConfiguration()
        configuration.navigationCurve = .spring(mass: 1, stiffness: 700, damping: 50, duration: 0.3, delay: 0.1)
        let engine = opened(configuration: configuration)
        func handle(_ event: PositionEvent) -> Decision { engine.handle(event, snapshot: snapshot(engine)) }
        let message = HighlightRequest(kind: .message)
        let (first, shown) = send(engine, .jump(Jump(target: .loaded(RowKey(20)), animated: false, highlight: message)))
        XCTAssertEqual(shown.timers.map(\.kind), [.highlightEnd(first)])
        let (second, next) = send(engine, .jump(Jump(target: .loaded(RowKey(30)), animated: false, highlight: message)))
        XCTAssertTrue(next.highlights.contains { if case .fadeOut(RowKey(20), first, _, _) = $0 { return true } else { return false } })
        let faded = next.timers.first { $0.kind == .highlightFadeEnd(first) }!
        XCTAssertEqual(handle(.timer(faded)).highlights, [.clear(key: RowKey(20), id: first)])
        let ended = handle(.timer(next.timers.first { $0.kind == .highlightEnd(second) }!))
        XCTAssertFalse(ended.highlights.isEmpty)

        XCTAssertEqual(handle(.inputBegan(.trackpad)).mode.tracking, .trackpad)
        XCTAssertNil(handle(.inputEnded(.trackpad)).mode.tracking)
        let step = handle(.inputStep(.wheel, settleAfter: 0.1))
        XCTAssertEqual(step.mode.tracking, .wheel)
        XCTAssertNil(handle(.timer(step.timers[0])).mode.tracking)

        let (id, glide) = send(engine, .jump(Jump(target: .loaded(RowKey(5)))))
        guard case .start(let start) = glide.navigation else { return XCTFail("did not glide") }
        XCTAssertEqual(start.id, id)
        XCTAssertEqual(start.curve, configuration.navigationCurve)
        XCTAssertEqual(handle(.navigationMotionEnded(id)).ended.map(\.landed), [true])
        XCTAssertFalse(handle(.frame).changesGeometry)
        XCTAssertTrue(handle(.visibility(false)).requests.isEmpty)
        XCTAssertEqual(handle(.visibility(true)).mode.kind, .held)
        XCTAssertTrue(handle(.pageFailed(.newer)).ended.isEmpty)
        _ = handle(.motionPolicy(.reduced))
        XCTAssertEqual(engine.configuration.motion, .reduced)

        let top = PresentedPoint(key: RowKey(6), pointPx: 0, screenYPx: engine.topPx(of: RowKey(6))! - engine.offsetPx)
        XCTAssertEqual(engine.handle(.inputBegan(.trackpad), snapshot: snapshot(engine, top: top)).mode.anchor?.key, RowKey(6))
        XCTAssertEqual(engine.summary.kind, .reading)
        XCTAssertEqual(PositionTime(seconds: 1).adding(0.5), PositionTime(seconds: 1.5))
        XCTAssertLessThan(PositionTime(seconds: 1), PositionTime(seconds: 2))
        XCTAssertLessThan(first, second)
        XCTAssertEqual(MotionCurve.rows.duration, 0.2)
    }
}
