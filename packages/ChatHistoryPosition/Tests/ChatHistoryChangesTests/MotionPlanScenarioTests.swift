import XCTest
import ChatHistoryChanges

final class MotionPlanScenarioTests: XCTestCase {
    private struct ChatKind {
        let name: String
        let tail: [Row]
        var trailing: [Row] = []
        var engineFollows = true
        var following = true
        var arrivalVisible = true
    }

    private static let kinds: [ChatKind] = [
        ChatKind(name: "private chat", tail: history(100, count: 20)),
        ChatKind(name: "group with avatars", tail: (0 ..< 20).map { incoming(100 - $0, height: $0 % 3 == 0 ? 60 : 40) }),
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

    private func context(_ kind: ChatKind, visibleAfter: Set<Int>) -> HistoryMotionContext<Int> {
        HistoryMotionContext(engineFollows: kind.engineFollows, composerGap: 12, visibleAfter: { visibleAfter.contains($0) }, height: { _ in 40 })
    }

    private func viewport(_ kind: ChatKind, previous: [Row]) -> HistoryChangeViewport<Int> {
        HistoryChangeViewport(visible: Set(previous.prefix(8).map(\.id)), following: kind.following)
    }

    func testAnIncomingMessageAtTheBottomWhileFollowingSlidesInInEveryChatKind() {
        for kind in Self.kinds {
            let previous = kind.trailing + kind.tail
            let next = kind.trailing + [incoming(5000)] + kind.tail
            let viewport = viewport(kind, previous: previous)
            let changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
            XCTAssertEqual(changes.events, [.appendedAtBottom([5000], .incoming)], kind.name)
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context(kind, visibleAfter: [5000]))
            let style = plan.style(of: .appendedAtBottom([5000], .incoming))
            if kind.engineFollows {
                XCTAssertEqual(style, .follow, kind.name)
                XCTAssertTrue(plan.follows, kind.name)
                XCTAssertEqual(plan.enter[5000], .fade, kind.name)
            } else {
                XCTAssertEqual(style, .slideFromBelow, kind.name)
                XCTAssertEqual(plan.enter[5000], .slide(40), kind.name)
                XCTAssertTrue(plan.slides, kind.name)
            }
            XCTAssertTrue(plan.exit.isEmpty, kind.name)
        }
    }

    func testAnOwnSendRisesFromTheComposerInEveryChatKind() {
        for kind in Self.kinds {
            let previous = kind.trailing + kind.tail
            let next = kind.trailing + [outgoing(6000, .sending)] + kind.tail
            let viewport = viewport(kind, previous: previous)
            let changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
            XCTAssertEqual(changes.events, [.ownSendStarted([6000])], kind.name)
            XCTAssertEqual(changes.ownSends, [6000], kind.name)
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context(kind, visibleAfter: [6000]))
            let style = plan.style(of: .ownSendStarted([6000]))
            if kind.engineFollows {
                XCTAssertEqual(style, .follow, kind.name)
            } else {
                XCTAssertEqual(style, .riseFromComposer, kind.name)
                XCTAssertEqual(plan.enter[6000], .rise(52), kind.name)
            }
        }
    }

    func testAnArrivalBelowTheViewportWhenNotFollowingOnlyCounts() {
        for kind in Self.kinds {
            var reading = kind
            reading.following = false
            reading.engineFollows = false
            let previous = kind.trailing + kind.tail
            let next = kind.trailing + [incoming(5000)] + kind.tail
            let viewport = viewport(reading, previous: previous)
            let changes = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context(reading, visibleAfter: []))
            XCTAssertEqual(plan.style(of: .appendedAtBottom([5000], .incoming)), .counter, kind.name)
            XCTAssertEqual(plan.hiddenArrivals, [5000], kind.name)
            XCTAssertFalse(plan.movesRows, kind.name)
        }
    }

    func testAnEngineFollowWinsOverAReadingViewportSoTheArrivalRidesTheGlideOnce() {
        let previous = history(100, count: 20)
        let viewport = HistoryChangeViewport(visible: Set(previous.prefix(8).map(\.id)), following: false)
        let changes = HistoryChangeClassifier.classify(previous: previous, next: [incoming(5000)] + previous, viewport: viewport)
        let context = HistoryMotionContext<Int>(engineFollows: true, visibleAfter: { _ in false }, height: { _ in 40 })
        let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
        XCTAssertEqual(plan.style(of: .appendedAtBottom([5000], .incoming)), .follow)
        XCTAssertTrue(plan.follows, "rows and avatars must not animate on their own while the glide carries them")
        XCTAssertEqual(plan.enter[5000], .fade)
        XCTAssertTrue(plan.hiddenArrivals.isEmpty)
    }

    func testAnArrivalThatLandsOnScreenWhileReadingSlightlyAboveFadesInsteadOfPopping() {
        let kind = ChatKind(name: "slightly above the bottom", tail: history(100, count: 4), engineFollows: false, following: false)
        let previous = kind.tail
        let viewport = viewport(kind, previous: previous)
        let changes = HistoryChangeClassifier.classify(previous: previous, next: [incoming(5000)] + previous, viewport: viewport)
        let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context(kind, visibleAfter: [5000]))
        XCTAssertEqual(plan.style(of: .appendedAtBottom([5000], .incoming)), .fadeIn)
        XCTAssertEqual(plan.enter[5000], .fade)
        XCTAssertTrue(plan.slides)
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
        PlanScenario(name: "an off-screen edit never moves rows", previous: base, next: Array(base[0 ..< 9]) + [incoming(91, height: 90, content: 2)] + Array(base[10...]), slides: false),
        PlanScenario(name: "an older page never moves rows", previous: base, next: base + history(88, count: 20), slides: false),
        PlanScenario(name: "a newer page never moves rows", previous: base, next: history(110, count: 10) + base, following: false, containsNewest: false, slides: false),
        PlanScenario(name: "a delete on screen collapses", previous: base, next: base.filter { $0.id != 98 }, visibleAfter: [100, 99, 97, 96],
                     slides: true, exit: [98]),
        PlanScenario(name: "an edit on screen resizes in place", previous: base, next: [incoming(100, height: 90, content: 1)] + Array(base[1...]),
                     slides: true, resizes: true),
        PlanScenario(name: "an edit in a non-animated update stays still", previous: base, next: [incoming(100, height: 90, content: 1)] + Array(base[1...]),
                     animatesChanges: false, slides: false),
        PlanScenario(name: "a delete in a non-animated update stays still", previous: base, next: base.filter { $0.id != 98 },
                     animatesChanges: false, slides: false),
        PlanScenario(name: "an arrival in a non-animated reload still slides in", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100, 99],
                     animatesChanges: false, slides: true, enter: [101: .slide(40)]),
        PlanScenario(name: "a reply jump keeps rows still and counts the arrival", previous: base, next: [incoming(101)] + base, visibleAfter: [50, 49],
                     suppression: .navigation, slides: false, hidden: [101]),
        PlanScenario(name: "opening keeps rows still", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100],
                     suppression: .opening, slides: false),
        PlanScenario(name: "a hidden window keeps rows still", previous: base, next: [incoming(101)] + base, visibleAfter: [101, 100],
                     suppression: .hidden, slides: false),
        PlanScenario(name: "send while an incoming arrives follows once", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base,
                     visibleAfter: [102, 5001, 100], engineFollows: true, slides: true, follows: true, enter: [102: .fade, 5001: .fade]),
        PlanScenario(name: "send while an incoming arrives without a follow", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base,
                     visibleAfter: [102, 5001, 100], slides: true, enter: [5001: .rise(52), 102: .slide(40)]),
        PlanScenario(name: "delete plus arrival", previous: base, next: [incoming(101)] + base.filter { $0.id != 98 }, visibleAfter: [101, 100, 99, 97],
                     engineFollows: true, slides: true, follows: true, enter: [101: .fade], exit: [98]),
        PlanScenario(name: "page load while following", previous: base, next: [incoming(101)] + base + history(88, count: 10), visibleAfter: [101, 100, 99],
                     engineFollows: true, slides: true, follows: true, enter: [101: .fade]),
        PlanScenario(name: "local to server swap stays in place", previous: [outgoing(5001, .sending)] + base, next: [outgoing(101, .sent, replaces: 5001)] + base,
                     visible: [5001, 100, 99], visibleAfter: [101, 100, 99], slides: false),
        PlanScenario(name: "a placeholder crossfades into the real row", previous: [placeholder(9001)] + base, next: [incoming(101)] + base,
                     visible: [9001, 100, 99], visibleAfter: [101, 100, 99], slides: true, resizes: true, enter: [101: .fade], exit: [9001]),
        PlanScenario(name: "an album split crossfades", previous: [incoming(7000, height: 200, group: 7)] + base,
                     next: [incoming(7002, height: 100, group: 7), incoming(7001, height: 100, group: 7)] + base,
                     visible: [7000, 100], visibleAfter: [7002, 7001, 100], slides: true, resizes: true, enter: [7002: .fade, 7001: .fade], exit: [7000]),
    ]

    func testEveryPlanScenario() {
        for scenario in Self.planScenarios {
            let viewport = HistoryChangeViewport(visible: scenario.visible, following: scenario.following, containsNewest: scenario.containsNewest)
            let changes = HistoryChangeClassifier.classify(previous: scenario.previous, next: scenario.next, viewport: viewport)
            let visibleAfter = scenario.visibleAfter
            let context = HistoryMotionContext<Int>(suppression: scenario.suppression, engineFollows: scenario.engineFollows,
                                                    animatesChanges: scenario.animatesChanges, composerGap: 12,
                                                    visibleAfter: { visibleAfter.contains($0) }, height: { _ in 40 })
            let plan = HistoryMotionPlanner.plan(changes, viewport: viewport, context: context)
            XCTAssertEqual(plan.slides, scenario.slides, scenario.name)
            XCTAssertEqual(plan.resizes, scenario.resizes, scenario.name)
            XCTAssertEqual(plan.follows, scenario.follows, scenario.name)
            XCTAssertEqual(plan.enter, scenario.enter, scenario.name)
            XCTAssertEqual(plan.exit, scenario.exit, scenario.name)
            XCTAssertEqual(plan.hiddenArrivals, scenario.hidden, scenario.name)
            XCTAssertEqual(plan.policies.count, changes.events.count, scenario.name)
        }
    }
}
