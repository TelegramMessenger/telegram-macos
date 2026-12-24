import XCTest
import ChatHistoryChanges

final class ClassifierScenarioTests: XCTestCase {
    private struct Scenario {
        let name: String
        let previous: [Row]
        let next: [Row]
        var visible: Set<Int> = [100, 99, 98, 97]
        var containsNewest = true
        let expected: [Event]
        var arrivals: [Int]? = nil
    }

    private enum StableId: Hashable { case message(Int) }
    private static let scenarios: [Scenario] = {
        let base = history(100, count: 12)
        var cases: [Scenario] = []
        cases.append(Scenario(name: "incoming at the bottom", previous: base, next: [incoming(101)] + base, expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]))
        cases.append(Scenario(name: "two incoming in one update", previous: base, next: [incoming(102), incoming(101)] + base, expected: [.appendedAtBottom([102, 101], .incoming)], arrivals: [102, 101]))
        cases.append(Scenario(name: "own send local echo", previous: base, next: [outgoing(5001, .sending)] + base, expected: [.ownSendStarted([5001])], arrivals: [5001]))
        cases.append(Scenario(name: "outgoing from another device", previous: base, next: [outgoing(101)] + base, expected: [.appendedAtBottom([101], .outgoing)], arrivals: [101]))
        cases.append(Scenario(name: "own send completes in place", previous: [outgoing(5001, .sending)] + base, next: [outgoing(5001, .sent)] + base, expected: [.ownSendCompleted([5001])], arrivals: []))
        cases.append(Scenario(name: "own send fails", previous: [outgoing(5001, .sending)] + base, next: [outgoing(5001, .failed)] + base, expected: [.ownSendFailed([5001])], arrivals: []))
        cases.append(Scenario(name: "local id swaps to the server id", previous: [outgoing(5001, .sending)] + base, next: [outgoing(101, .sent, replaces: 5001)] + base, expected: [.ownSendCompleted([101])], arrivals: []))
        cases.append(Scenario(name: "local id swap that also grows", previous: [outgoing(5001, .sending, height: 40)] + base, next: [outgoing(101, .sent, height: 60, replaces: 5001)] + base, expected: [.ownSendCompleted([101]), .resized(101, .below)], arrivals: []))
        cases.append(Scenario(name: "send while an incoming arrives", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base, expected: [.ownSendStarted([5001]), .appendedAtBottom([102], .incoming)], arrivals: [5001, 102]))
        cases.append(Scenario(name: "send completes while an incoming arrives", previous: [outgoing(5001, .sending)] + base, next: [incoming(102), outgoing(101, .sent, replaces: 5001)] + base, expected: [.appendedAtBottom([102], .incoming), .ownSendCompleted([101])], arrivals: [102]))
        cases.append(Scenario(name: "delete on screen plus insert at the bottom", previous: base, next: [incoming(101)] + base.filter { $0.id != 98 }, expected: [.appendedAtBottom([101], .incoming), .deleted([98], .visible)], arrivals: [101]))
        cases.append(Scenario(name: "delete above the viewport", previous: base, next: base.filter { $0.id != 92 }, expected: [.deleted([92], .above)]))
        cases.append(Scenario(name: "delete below the viewport", previous: base, next: base.filter { $0.id != 100 }, visible: [97, 96, 95], expected: [.deleted([100], .below)]))
        cases.append(Scenario(name: "older page while following", previous: base, next: [incoming(101)] + base + history(88, count: 3), expected: [.appendedAtBottom([101], .incoming), .insertedAbove([88, 87, 86])], arrivals: [101]))
        cases.append(Scenario(name: "newer page when the window lacks the newest", previous: base, next: history(103, count: 3) + base, containsNewest: false, expected: [.insertedBelow([103, 102, 101])], arrivals: []))
        cases.append(Scenario(name: "late message in the middle on screen", previous: base, next: Array(base[0..<2]) + [incoming(1099)] + Array(base[2...]), expected: [.inserted([1099], .visible)]))
        cases.append(Scenario(name: "late message in the middle above", previous: base, next: Array(base[0..<8]) + [incoming(1093)] + Array(base[8...]), expected: [.inserted([1093], .above)]))
        cases.append(Scenario(name: "edit that grows", previous: base, next: [incoming(100, height: 80, content: 1)] + Array(base[1...]), expected: [.edited(100, .visible)]))
        cases.append(Scenario(name: "resize without an edit", previous: base, next: [incoming(100, height: 70)] + Array(base[1...]), expected: [.resized(100, .visible)]))
        cases.append(Scenario(name: "reaction without a height change", previous: base, next: [incoming(100, attributes: 3)] + Array(base[1...]), expected: [.attributesChanged(100, .visible)]))
        cases.append(Scenario(name: "views off screen", previous: base, next: Array(base[0..<9]) + [incoming(91, attributes: 9)] + Array(base[10...]), expected: [.attributesChanged(91, .above)]))
        cases.append(Scenario(name: "placeholder turns real", previous: [placeholder(9001)] + base, next: [incoming(101)] + base, expected: [.replaced(old: 9001, new: 101, .below)], arrivals: []))
        cases.append(Scenario(name: "live draft turns into the final message", previous: [placeholder(9001, height: 40)] + base, next: [incoming(101, height: 52)] + base, visible: [9001, 100, 99, 98], expected: [.replaced(old: 9001, new: 101, .visible)], arrivals: []))
        cases.append(Scenario(name: "new day header with the arrival", previous: [dateHeader(-1)] + base, next: [incoming(101), dateHeader(-2), dateHeader(-1)] + base, expected: [.appendedAtBottom([101], .incoming), .dateHeaderChanged(removed: [], inserted: [-2])], arrivals: [101]))
        cases.append(Scenario(name: "date header replaced", previous: [incoming(101), dateHeader(-1)] + base, next: [incoming(101), dateHeader(-2)] + base, visible: [101, -1, 100], expected: [.dateHeaderChanged(removed: [-1], inserted: [-2])]))
        cases.append(Scenario(name: "arrival above trailing accessory rows", previous: [accessory(-10), accessory(-11)] + base, next: [accessory(-10), accessory(-11), incoming(101)] + base, expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]))
        cases.append(Scenario(name: "unread separator at the live edge is not an arrival", previous: base, next: [separator(-5)] + base, expected: [.inserted([-5], .visible)], arrivals: []))
        cases.append(Scenario(name: "real messages still arrive alongside an unread separator", previous: base, next: [incoming(102), outgoing(101, .sending), separator(-5)] + base, expected: [.ownSendStarted([101]), .appendedAtBottom([102], .incoming), .inserted([-5], .visible)], arrivals: [101, 102]))
        cases.append(Scenario(name: "arrival after a service row", previous: [service(100)] + Array(base[1...]), next: [incoming(101), service(100)] + Array(base[1...]), expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]))
        cases.append(Scenario(name: "album splits into messages", previous: [incoming(7000, height: 200, group: 7)] + base, next: [incoming(7002, height: 100, group: 7), incoming(7001, height: 100, group: 7)] + base, visible: [7000, 100, 99], expected: [.regrouped(removed: [7000], inserted: [7002, 7001], .visible)], arrivals: []))
        cases.append(Scenario(name: "interleaved albums retain group and member order around a draft", previous: [incoming(710, group: 7), placeholder(900), incoming(810, group: 8), incoming(712, group: 7), incoming(812, group: 8)] + base, next: [incoming(811, group: 8), incoming(713, group: 7), incoming(714, group: 7), incoming(815, group: 8), incoming(816, group: 8)] + base, expected: [.replaced(old: 900, new: 811, .below), .regrouped(removed: [710, 810, 712, 812], inserted: [713, 714, 815, 816], .below)], arrivals: []))
        cases.append(Scenario(name: "a draft can consume an album's only replacement", previous: [placeholder(900), incoming(710, group: 7), incoming(711, group: 7), incoming(810, group: 8)] + base, next: [incoming(712, group: 7), incoming(811, group: 8)] + base, expected: [.replaced(old: 900, new: 712, .below), .regrouped(removed: [810], inserted: [811], .below), .deleted([710, 711], .below)], arrivals: []))
        cases.append(Scenario(name: "indexed albums keep first-old-key and next-member order", previous: (0..<36).map { incoming(700 + $0, group: Int64($0)) } + base, next: (0..<72).reversed().map { incoming(800 + $0, group: Int64($0 % 36)) } + base, expected: [.regrouped(removed: Array(700..<736), inserted: (0..<36).flatMap { [836 + $0, 800 + $0] }, .below)], arrivals: []))
        cases.append(Scenario(name: "indexed albums skip a row a draft took and delete an album with no replacement", previous: (0..<8).map { incoming(700 + $0, group: Int64($0)) } + [placeholder(900), incoming(708, group: 8), incoming(709, group: 9)] + base, next: [incoming(880, group: 8), incoming(881, group: 8)] + (0..<64).map { incoming(800 + $0, group: Int64($0 / 8)) } + base, expected: [.replaced(old: 900, new: 880, .below), .regrouped(removed: Array(700...708), inserted: Array(800..<864) + [881], .below), .deleted([709], .below)], arrivals: []))
        cases.append(Scenario(name: "album gains a member in place", previous: [incoming(7000, height: 200, group: 7)] + base, next: [incoming(7000, height: 300, group: 7, content: 1)] + base, visible: [7000, 100, 99], expected: [.edited(7000, .visible)]))
        cases.append(Scenario(name: "a sent message moves past a newer one", previous: [outgoing(101), incoming(102)] + base, next: [incoming(102), outgoing(101)] + base, visible: [101, 102, 100], expected: [.moved([101])]))
        cases.append(Scenario(name: "unread separator removed on screen", previous: [incoming(101), separator(-5)] + base, next: [incoming(101)] + base, visible: [101, -5, 100], expected: [.deleted([-5], .visible)]))
        cases.append(Scenario(name: "window replaced by a jump", previous: base, next: history(500, count: 10), expected: [.windowReplaced(removed: 12, inserted: 10)]))
        cases.append(Scenario(name: "opening from empty", previous: [], next: base, expected: [.windowReplaced(removed: 0, inserted: 12)]))
        cases.append(Scenario(name: "nothing changed", previous: base, next: base, expected: []))
        cases.append(Scenario(name: "a list of accessory rows still has edges", previous: (0..<6).map { accessory(100 - $0) }, next: [accessory(101)] + (0..<6).map { accessory(100 - $0) } + [accessory(10)], visible: [100, 99], expected: [.appendedAtBottom([101], .incoming), .insertedAbove([10])], arrivals: [101]))
        return cases
    }()

    func testScenariosClassifyDeterministicallyAndReportEachDiffOnce() {
        for scenario in Self.scenarios {
            let changes = classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest)
            XCTAssertEqual(changes.events, scenario.expected, scenario.name)
            if let arrivals = scenario.arrivals { XCTAssertEqual(changes.arrivals, arrivals, scenario.name) }
            XCTAssertEqual(classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest).events, changes.events, scenario.name)
            if case .windowReplaced = changes.events.first { continue }
            let nextIds = Set(scenario.next.map(\.id))
            var reported: [Int] = []
            for event in changes.events {
                switch event {
                case let .appendedAtBottom(ids, _), let .ownSendStarted(ids), let .insertedAbove(ids), let .insertedBelow(ids), let .inserted(ids, _), let .deleted(ids, _):
                    reported.append(contentsOf: ids)
                case let .dateHeaderChanged(removed, inserted), let .regrouped(removed, inserted, _):
                    reported.append(contentsOf: removed + inserted)
                case let .replaced(old, new, _): reported.append(contentsOf: [old, new])
                case let .ownSendCompleted(ids):
                    for id in ids {
                        if let old = scenario.next.first(where: { $0.id == id })?.replaces, !nextIds.contains(old) { reported.append(contentsOf: [old, id]) }
                    }
                default: break
                }
            }
            XCTAssertEqual(Set(reported), Set(scenario.previous.map(\.id)).symmetricDifference(nextIds), scenario.name)
            XCTAssertEqual(reported.count, Set(reported).count, scenario.name)
        }
    }

    func testDirectMatchesDeliveryTransitionsAndSpecializedEdgeCases() {
        let priority = classify([incoming(4), outgoing(3, .sending), outgoing(2, .sending), incoming(1)],
                                [outgoing(5, .sent, replaces: 3), outgoing(3, .sent, replaces: 2), outgoing(6, .failed, replaces: 2), incoming(1)], visible: [4, 3])
        XCTAssertEqual(priority.commonCount, 3)
        XCTAssertEqual(priority.events, [.appendedAtBottom([5], .outgoing), .ownSendCompleted([3]), .ownSendFailed([6]), .deleted([4], .visible)])

        let repeated = classify([incoming(2), incoming(2, height: 50), incoming(1)], [incoming(2, height: 50), incoming(2), incoming(1)], visible: [2])
        XCTAssertEqual(repeated.commonCount, 2)
        XCTAssertEqual(repeated.events, [.inserted([2], .visible), .deleted([2], .visible)])

        let deliveryCases: [(HistoryRowDelivery, Event?, Event?)] = [
            (.none, nil, .ownSendCompleted([3])), (.sending, nil, .replaced(old: 2, new: 3, .visible)),
            (.sent, .ownSendCompleted([2]), .ownSendCompleted([3])), (.failed, .ownSendFailed([2]), .ownSendFailed([3])),
        ]
        for (delivery, sameID, replacement) in deliveryCases {
            for (row, expected) in [(outgoing(2, delivery), sameID), (outgoing(3, delivery, replaces: 2), replacement)] {
                let result = classify([outgoing(2, .sending), incoming(1)], [row, incoming(1)], visible: [2, 1])
                XCTAssertEqual(result.events, expected.map { [$0] } ?? [])
                XCTAssertEqual(result.commonCount, 2)
                XCTAssertTrue(result.arrivals.isEmpty)
            }
        }

        let base = history(100, count: 12)
        var allAttrs = base
        for i in allAttrs.indices { allAttrs[i].attributeRevision = 1 }
        XCTAssertEqual(HistoryChangeClassifier.classify(previous: base, next: allAttrs, viewport: HistoryChangeViewport(visible: [96, 94], following: false)).events, [
            .attributesChanged(100, .below), .attributesChanged(99, .below), .attributesChanged(98, .below), .attributesChanged(97, .below),
            .attributesChanged(96, .visible), .attributesChanged(95, .visible), .attributesChanged(94, .visible),
            .attributesChanged(93, .above), .attributesChanged(92, .above), .attributesChanged(91, .above), .attributesChanged(90, .above), .attributesChanged(89, .above),
        ])
        let anchorNext = [incoming(100, attributes: 1)] + Array(base[1..<9]) + [incoming(91, attributes: 1)] + Array(base[10...])
        XCTAssertEqual(HistoryChangeClassifier.classify(previous: base, next: anchorNext, viewport: HistoryChangeViewport(visible: [], anchor: 95, following: false)).events,
                       [.attributesChanged(100, .below), .attributesChanged(91, .above)])
        XCTAssertEqual(HistoryChangeClassifier.classify(previous: [incoming(50, height: 40), incoming(49, height: 40), incoming(50, height: 60), incoming(48, height: 40)],
                                                        next: [incoming(49, height: 40), incoming(50, height: 60), incoming(48, height: 40)],
                                                        viewport: HistoryChangeViewport(visible: [50], following: false)).events, [.deleted([50], .visible)])
        let mixed = HistoryChangeClassifier.classify(previous: [accessory(-1), incoming(10), incoming(9), accessory(-2)],
                                                     next: [accessory(-1), incoming(11), incoming(10), incoming(9), incoming(8), accessory(-2)],
                                                     viewport: HistoryChangeViewport(visible: [10, 9], following: true))
        XCTAssertEqual(mixed.events, [.appendedAtBottom([11], .incoming), .insertedAbove([8])])
        XCTAssertEqual(mixed.arrivals, [11])
        let grouped = HistoryChangeClassifier.classify(previous: [placeholder(900), incoming(700, group: 7), incoming(701, group: 7), incoming(10)],
                                                       next: [incoming(901), dateHeader(-1), incoming(702, group: 7), incoming(10)],
                                                       viewport: HistoryChangeViewport(visible: [700, 10], following: false))
        XCTAssertEqual(grouped.events, [.replaced(old: 900, new: 901, .below), .regrouped(removed: [700, 701], inserted: [702], .visible), .dateHeaderChanged(removed: [], inserted: [-1])])
    }

    func testLargeHistoryAndAnyHashableIds() {
        func id(_ value: Int) -> AnyHashable { StableId.message(value) }
        let count = 1_000
        let previous = (0..<count).map { HistoryChangeRow(id: id($0), direction: .incoming, height: 40) }
        let viewport = HistoryChangeViewport(visible: Set(previous.prefix(20).map(\.id)), following: true)
        var edited = previous
        edited[10].contentRevision = 1
        edited[count - 1].height = 42
        let arrival = HistoryChangeRow(id: id(count), direction: .incoming, height: 40)
        for (next, expected): ([HistoryChangeRow<AnyHashable>], [HistoryChangeEvent<AnyHashable>]) in [
            (edited, [.edited(id(10), .visible), .resized(id(count - 1), .above)]),
            ([arrival] + previous, [.appendedAtBottom([id(count)], .incoming)]),
            ([], [.windowReplaced(removed: count, inserted: 0)]),
        ] {
            let result = HistoryChangeClassifier.classify(previous: previous, next: next, viewport: viewport)
            XCTAssertEqual(result.events, expected)
            XCTAssertEqual(result.commonCount, next.isEmpty ? 0 : count)
            XCTAssertEqual(result.arrivals, next.count > count ? [arrival.id] : [])
        }

        let bigPrev = history(20_000, count: 10_000)
        var bigNext = [incoming(20_001), outgoing(90_000, .sending)] + bigPrev
        bigNext.removeAll { $0.id == 19_500 || $0.id == 15_000 }
        bigNext[100] = incoming(bigNext[100].id, height: 80, content: 1)
        bigNext[4_000] = incoming(bigNext[4_000].id, attributes: 2)
        let bigVisible = Set(bigPrev[0..<20].map(\.id))
        let bigViewport = HistoryChangeViewport(visible: bigVisible, following: true)
        let changes = HistoryChangeClassifier.classify(previous: bigPrev, next: bigNext, viewport: bigViewport)
        XCTAssertEqual(changes.arrivals, [90_000, 20_001])
        XCTAssertTrue(changes.events.contains(.deleted([19_500, 15_000], .above)))
        XCTAssertTrue(changes.events.contains(.edited(bigNext[100].id, .above)))

        let planChanges = HistoryChangeClassifier.classify(previous: bigPrev, next: [incoming(20_001)] + bigPrev.filter { $0.id != 19_990 }, viewport: bigViewport)
        let plan = HistoryMotionPlanner.plan(planChanges, viewport: bigViewport, context: HistoryMotionContext(engineFollows: true, visibleAfter: { bigVisible.contains($0) || $0 == 20_001 }, height: { _ in 40 }))
        XCTAssertTrue(plan.follows)
        XCTAssertEqual(plan.exit, [19_990])
    }
}
