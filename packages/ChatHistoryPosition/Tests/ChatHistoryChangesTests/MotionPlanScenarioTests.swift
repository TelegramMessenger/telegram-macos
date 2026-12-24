import XCTest
import ChatHistoryChanges

final class MotionPlanScenarioTests: XCTestCase {
    private struct ChatKind {
        let name: String
        let tail: [Row]
        var trailing: [Row] = []
        var engineFollows = true
        var following = true
    }

    private static let kinds: [ChatKind] = [
        ChatKind(name: "private chat", tail: history(100, count: 20)),
        ChatKind(name: "group with avatars", tail: (0..<20).map { incoming(100 - $0, height: $0 % 3 == 0 ? 60 : 40) }),
        ChatKind(name: "channel with a sponsored row", tail: history(100, count: 20), trailing: [accessory(-20, height: 120)], engineFollows: false),
        ChatKind(name: "channel the user has not joined", tail: history(100, count: 20), trailing: [accessory(-21, height: 48)], engineFollows: false),
        ChatKind(name: "forum topic", tail: history(100, count: 20) + [accessory(-30)]),
        ChatKind(name: "bot chat held on its prompt", tail: [outgoing(100)] + history(99, count: 19), engineFollows: false),
        ChatKind(name: "pinned and service messages last", tail: [service(100), service(99)] + history(98, count: 18)),
        ChatKind(name: "opened at the unread separator and held at the bottom", tail: history(100, count: 6) + [separator(-5)] + history(94, count: 10), engineFollows: false),
        ChatKind(name: "pending media download last", tail: [incoming(100, height: 220, attributes: 1)] + history(99, count: 19)),
        ChatKind(name: "album last", tail: [incoming(7000, height: 300, group: 7)] + history(99, count: 19)),
        ChatKind(name: "sticker last", tail: [incoming(100, height: 160)] + history(99, count: 19)),
        ChatKind(name: "secret chat with a non-animated reload", tail: history(100, count: 20), engineFollows: false),
        ChatKind(name: "short chat that fits the viewport", tail: history(100, count: 3), engineFollows: false),
    ]

    private func arrival(_ row: Row, in kind: ChatKind, visible: Bool = true) -> (HistoryChanges<Int>, HistoryMotionPlan<Int>) {
        let previous = kind.trailing + kind.tail, next = kind.trailing + [row] + kind.tail
        let viewport = HistoryChangeViewport(visible: Set(previous.prefix(8).map(\.id)), following: kind.following)
        let changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
        let visibleAfter: Set<Int> = visible ? [row.id] : []
        let context = HistoryMotionContext<Int>(engineFollows: kind.engineFollows, composerGap: 12, visibleAfter: { visibleAfter.contains($0) }, height: { _ in 40 })
        return (changes, HistoryMotionPlanner.plan(changes, viewport: viewport, context: context))
    }

    func testArrivalsAcrossEveryChatKind() {
        for kind in Self.kinds {
            let (inChanges, inPlan) = arrival(incoming(5000), in: kind)
            XCTAssertEqual(inChanges.events, [.appendedAtBottom([5000], .incoming)], kind.name)
            let inStyle = inPlan.policies.first { $0.event == .appendedAtBottom([5000], .incoming) }?.style
            if kind.engineFollows {
                XCTAssertEqual(inStyle, .follow, kind.name); XCTAssertTrue(inPlan.follows, kind.name); XCTAssertEqual(inPlan.enter[5000], .fade, kind.name)
            } else {
                XCTAssertEqual(inStyle, .slideFromBelow, kind.name); XCTAssertEqual(inPlan.enter[5000], .slide(40), kind.name); XCTAssertTrue(inPlan.slides, kind.name)
            }
            XCTAssertTrue(inPlan.exit.isEmpty, kind.name)

            let (outChanges, outPlan) = arrival(outgoing(6000, .sending), in: kind)
            XCTAssertEqual(outChanges.events, [.ownSendStarted([6000])], kind.name)
            let outStyle = outPlan.policies.first { $0.event == .ownSendStarted([6000]) }?.style
            if kind.engineFollows { XCTAssertEqual(outStyle, .follow, kind.name) }
            else { XCTAssertEqual(outStyle, .riseFromComposer, kind.name); XCTAssertEqual(outPlan.enter[6000], .rise(52), kind.name) }

            var reading = kind; reading.following = false; reading.engineFollows = false
            let (_, hiddenPlan) = arrival(incoming(5000), in: reading, visible: false)
            XCTAssertEqual(hiddenPlan.policies.first { $0.event == .appendedAtBottom([5000], .incoming) }?.style, .counter, kind.name)
            XCTAssertEqual(hiddenPlan.hiddenArrivals, [5000], kind.name)
            XCTAssertFalse(hiddenPlan.slides || hiddenPlan.resizes || !hiddenPlan.enter.isEmpty || !hiddenPlan.exit.isEmpty, kind.name)
        }

        let previous = history(100, count: 20)
        let viewport = HistoryChangeViewport(visible: Set(previous.prefix(8).map(\.id)), following: false)
        let changes = HistoryChangeClassifier.classify(previous: previous, next: [incoming(5000)] + previous, viewport: viewport)
        let followPlan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: HistoryMotionContext(engineFollows: true, visibleAfter: { _ in false }, height: { _ in 40 }))
        XCTAssertEqual(followPlan.policies.first?.style, .follow)
        XCTAssertTrue(followPlan.follows)
        XCTAssertEqual(followPlan.enter[5000], .fade)
        XCTAssertTrue(followPlan.hiddenArrivals.isEmpty)

        let (_, fadePlan) = arrival(incoming(5000), in: ChatKind(name: "slightly above", tail: history(100, count: 4), engineFollows: false, following: false))
        XCTAssertEqual(fadePlan.policies.first?.style, .fadeIn)
        XCTAssertEqual(fadePlan.enter[5000], .fade)
        XCTAssertTrue(fadePlan.slides)
    }

    func testInPlaceAlbumBatchResizeAndMixedSuppression() {
        let viewport = HistoryChangeViewport(visible: [101, 100], following: true)
        let context = HistoryMotionContext<Int>(visibleAfter: { $0 == 101 || $0 == 100 }, height: { _ in 60 })
        let plain = incoming(101), album = incoming(101, height: 60, group: 7)
        for (old, new) in [(plain, album), (album, plain), (album, incoming(101, group: 8))] {
            let changes = HistoryChangeClassifier.classify(previous: [old] + Self.base, next: [new] + Self.base, viewport: viewport)
            XCTAssertEqual(changes.events, [.regrouped(removed: [], inserted: [101], .visible)])
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
            XCTAssertTrue(plan.enter.isEmpty && plan.exit.isEmpty && plan.resizes && plan.slides)
            XCTAssertEqual(plan.reshaped, [101])
        }

        let before = Set((0..<20).map(AnyHashable.init)), after = Set((12..<32).map(AnyHashable.init))
        let resizeVP = HistoryChangeViewport(visible: before)
        let resizeCtx = HistoryMotionContext<AnyHashable>(visibleAfter: { after.contains($0) }, height: { _ in 40 })
        for count in [1, 2, 12, 20, 32, 400] {
            let ids = (0..<count).map(AnyHashable.init)
            let events: [HistoryChangeEvent<AnyHashable>] = ids.map { .resized($0, before.contains($0) ? .visible : .below) } + [.edited(0, .visible)]
            let plan = HistoryMotionPlanner.plan(HistoryChanges(events: events), viewport: resizeVP, context: resizeCtx)
            XCTAssertEqual(plan.reshaped, before.union(after).intersection(ids))
            XCTAssertEqual(plan.policies.map(\.event), events)
            XCTAssertTrue(plan.resizes && plan.enter.isEmpty && plan.exit.isEmpty)
        }

        let events: [HistoryChangeEvent<AnyHashable>] = [
            .attributesChanged(1, .visible), .edited(2, .visible), .resized(3, .above),
            .edited(4, .above), .moved([5, 6]), .replaced(old: 7, new: 8, .visible),
            .regrouped(removed: [9], inserted: [10, 11], .visible), .appendedAtBottom([12], .incoming),
        ]
        let changes = HistoryChanges(events: events)
        let mixedVP = HistoryChangeViewport<AnyHashable>(visible: [1, 2, 5, 7, 9])
        let visible: Set<AnyHashable> = [1, 2, 3, 6, 8, 10]
        var mixedCtx = HistoryMotionContext<AnyHashable>(visibleAfter: { visible.contains($0) }, height: { _ in 40 })
        let plan = HistoryMotionPlanner.plan(changes, viewport: mixedVP, context: mixedCtx)
        XCTAssertEqual(plan.policies.map(\.style), [.none, .resizeInPlace, .resizeInPlace, .none, .resizeInPlace, .crossfade, .crossfade, .counter])
        XCTAssertEqual(plan.reshaped, [2, 3, 5, 6])
        XCTAssertEqual(plan.enter, [8: .fade, 10: .fade])
        XCTAssertEqual(plan.exit, [7, 9])
        XCTAssertEqual(plan.hiddenArrivals, [12])

        mixedCtx.suppression = .navigation
        let quiet = HistoryMotionPlanner.plan(changes, viewport: mixedVP, context: mixedCtx)
        XCTAssertEqual(quiet.policies.map(\.style), [.none, .none, .none, .none, .none, .none, .none, .counter])
        XCTAssertFalse(quiet.slides || quiet.resizes || !quiet.enter.isEmpty || !quiet.exit.isEmpty || !quiet.reshaped.isEmpty)
        XCTAssertEqual(quiet.hiddenArrivals, [12])
    }

    private struct PlanScenario {
        let name: String
        let previous: [Row]
        let next: [Row]
        var visible: Set<Int> = [100, 99, 98, 97]
        var visibleAfter: Set<Int> = [100, 99, 98, 97]
        var following = true
        var containsNewest = true
        var engineFollows = false
        var suppression: HistoryMotionSuppression = .none
        var animatesChanges = true
        let slides: Bool
        var resizes = false
        var follows = false
        var enter: [Int: HistoryEnter] = [:]
        var exit: Set<Int> = []
        var hidden: [Int] = []
    }

    private static let base = history(100, count: 12)

    private static let planScenarios: [PlanScenario] = [
        PlanScenario(name: "reactions only never move rows", previous: base, next: [incoming(100, attributes: 4)] + Array(base[1...]), slides: false),
        PlanScenario(name: "an off-screen delete never moves rows", previous: base, next: base.filter { $0.id != 92 }, slides: false),
        PlanScenario(name: "an off-screen edit never moves rows", previous: base, next: Array(base[0..<9]) + [incoming(91, height: 90, content: 2)] + Array(base[10...]), slides: false),
        PlanScenario(name: "an older page never moves rows", previous: base, next: base + history(88, count: 20), slides: false),
        PlanScenario(name: "a newer page never moves rows", previous: base, next: history(110, count: 10) + base, following: false, containsNewest: false, slides: false),
        PlanScenario(name: "a delete on screen collapses", previous: base, next: base.filter { $0.id != 98 }, visibleAfter: [100, 99, 97, 96], slides: true, exit: [98]),
        PlanScenario(name: "an edit on screen resizes in place", previous: base, next: [incoming(100, height: 90, content: 1)] + Array(base[1...]), slides: true, resizes: true),
        PlanScenario(name: "an edit in a non-animated update stays still", previous: base, next: [incoming(100, height: 90, content: 1)] + Array(base[1...]), animatesChanges: false, slides: false),
        PlanScenario(name: "a delete in a non-animated update stays still", previous: base, next: base.filter { $0.id != 98 }, animatesChanges: false, slides: false),
        PlanScenario(name: "an arrival in a non-animated reload still slides in", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100, 99], animatesChanges: false, slides: true, enter: [101: .slide(40)]),
        PlanScenario(name: "a message slides in without using the unread separator's height", previous: base, next: [incoming(101), separator(-5)] + base, visibleAfter: [101, -5, 100], slides: true, enter: [101: .slide(40), -5: .fade]),
        PlanScenario(name: "a reply jump keeps rows still and counts the arrival", previous: base, next: [incoming(101)] + base, visibleAfter: [50, 49], suppression: .navigation, slides: false, hidden: [101]),
        PlanScenario(name: "opening keeps rows still", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100], suppression: .opening, slides: false),
        PlanScenario(name: "a hidden window keeps rows still", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100], suppression: .hidden, slides: false),
        PlanScenario(name: "send while an incoming arrives follows once", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base, visibleAfter: [102, 5001, 100], engineFollows: true, slides: true, follows: true, enter: [102: .fade, 5001: .fade]),
        PlanScenario(name: "send while an incoming arrives without a follow", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base, visibleAfter: [102, 5001, 100], slides: true, enter: [5001: .rise(52), 102: .slide(40)]),
        PlanScenario(name: "delete plus arrival", previous: base, next: [incoming(101)] + base.filter { $0.id != 98 }, visibleAfter: [101, 100, 99, 97], engineFollows: true, slides: true, follows: true, enter: [101: .fade], exit: [98]),
        PlanScenario(name: "page load while following", previous: base, next: [incoming(101)] + base + history(88, count: 10), visibleAfter: [101, 100, 99], engineFollows: true, slides: true, follows: true, enter: [101: .fade]),
        PlanScenario(name: "local to server swap stays in place", previous: [outgoing(5001, .sending)] + base, next: [outgoing(101, .sent, replaces: 5001)] + base, visible: [5001, 100, 99], visibleAfter: [101, 100, 99], slides: false),
        PlanScenario(name: "a placeholder crossfades into the real row", previous: [placeholder(9001)] + base, next: [incoming(101)] + base, visible: [9001, 100, 99], visibleAfter: [101, 100, 99], slides: true, resizes: true, enter: [101: .fade], exit: [9001]),
        PlanScenario(name: "an album split crossfades", previous: [incoming(7000, height: 200, group: 7)] + base, next: [incoming(7002, height: 100, group: 7), incoming(7001, height: 100, group: 7)] + base, visible: [7000, 100], visibleAfter: [7002, 7001, 100], slides: true, resizes: true, enter: [7002: .fade, 7001: .fade], exit: [7000]),
    ]

    func testEveryPlanScenario() {
        for s in Self.planScenarios {
            let viewport = HistoryChangeViewport(visible: s.visible, following: s.following, containsNewest: s.containsNewest)
            let changes = HistoryChangeClassifier.classify(previous: s.previous, next: s.next, viewport: viewport)
            let context = HistoryMotionContext<Int>(suppression: s.suppression, engineFollows: s.engineFollows, animatesChanges: s.animatesChanges,
                                                    composerGap: 12, visibleAfter: { s.visibleAfter.contains($0) }, height: { _ in 40 })
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
            XCTAssertEqual(plan.slides, s.slides, s.name)
            XCTAssertEqual(plan.resizes, s.resizes, s.name)
            XCTAssertEqual(plan.follows, s.follows, s.name)
            XCTAssertEqual(plan.enter, s.enter, s.name)
            XCTAssertEqual(plan.exit, s.exit, s.name)
            XCTAssertEqual(plan.hiddenArrivals, s.hidden, s.name)
            XCTAssertEqual(plan.policies.count, changes.events.count, s.name)
        }
    }
}
