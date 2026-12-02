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

    private static let base = history(100, count: 12)

    private static let scenarios: [Scenario] = [
        Scenario(name: "incoming at the bottom", previous: base, next: [incoming(101)] + base,
                 expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]),
        Scenario(name: "two incoming in one update", previous: base, next: [incoming(102), incoming(101)] + base,
                 expected: [.appendedAtBottom([102, 101], .incoming)], arrivals: [102, 101]),
        Scenario(name: "own send local echo", previous: base, next: [outgoing(5001, .sending)] + base,
                 expected: [.ownSendStarted([5001])], arrivals: [5001]),
        Scenario(name: "outgoing from another device", previous: base, next: [outgoing(101)] + base,
                 expected: [.appendedAtBottom([101], .outgoing)], arrivals: [101]),
        Scenario(name: "own send completes in place", previous: [outgoing(5001, .sending)] + base, next: [outgoing(5001, .sent)] + base,
                 expected: [.ownSendCompleted([5001])], arrivals: []),
        Scenario(name: "own send fails", previous: [outgoing(5001, .sending)] + base, next: [outgoing(5001, .failed)] + base,
                 expected: [.ownSendFailed([5001])], arrivals: []),
        Scenario(name: "local id swaps to the server id", previous: [outgoing(5001, .sending)] + base, next: [outgoing(101, .sent, replaces: 5001)] + base,
                 expected: [.ownSendCompleted([101])], arrivals: []),
        Scenario(name: "local id swap that also grows", previous: [outgoing(5001, .sending, height: 40)] + base,
                 next: [outgoing(101, .sent, height: 60, replaces: 5001)] + base,
                 expected: [.ownSendCompleted([101]), .resized(101, .below)], arrivals: []),
        Scenario(name: "send while an incoming arrives", previous: base, next: [incoming(102), outgoing(5001, .sending)] + base,
                 expected: [.ownSendStarted([5001]), .appendedAtBottom([102], .incoming)], arrivals: [5001, 102]),
        Scenario(name: "send completes while an incoming arrives", previous: [outgoing(5001, .sending)] + base,
                 next: [incoming(102), outgoing(101, .sent, replaces: 5001)] + base,
                 expected: [.appendedAtBottom([102], .incoming), .ownSendCompleted([101])], arrivals: [102]),
        Scenario(name: "delete on screen plus insert at the bottom", previous: base, next: [incoming(101)] + base.filter { $0.id != 98 },
                 expected: [.appendedAtBottom([101], .incoming), .deleted([98], .visible)], arrivals: [101]),
        Scenario(name: "delete above the viewport", previous: base, next: base.filter { $0.id != 92 },
                 expected: [.deleted([92], .above)]),
        Scenario(name: "delete below the viewport", previous: base, next: base.filter { $0.id != 100 }, visible: [97, 96, 95],
                 expected: [.deleted([100], .below)]),
        Scenario(name: "older page while following", previous: base, next: [incoming(101)] + base + history(88, count: 3),
                 expected: [.appendedAtBottom([101], .incoming), .insertedAbove([88, 87, 86])], arrivals: [101]),
        Scenario(name: "newer page when the window lacks the newest", previous: base, next: history(103, count: 3) + base, containsNewest: false,
                 expected: [.insertedBelow([103, 102, 101])], arrivals: []),
        Scenario(name: "late message in the middle on screen", previous: base, next: Array(base[0 ..< 2]) + [incoming(1099)] + Array(base[2...]),
                 expected: [.inserted([1099], .visible)]),
        Scenario(name: "late message in the middle above", previous: base, next: Array(base[0 ..< 8]) + [incoming(1093)] + Array(base[8...]),
                 expected: [.inserted([1093], .above)]),
        Scenario(name: "edit that grows", previous: base, next: [incoming(100, height: 80, content: 1)] + Array(base[1...]),
                 expected: [.edited(100, .visible)]),
        Scenario(name: "resize without an edit", previous: base, next: [incoming(100, height: 70)] + Array(base[1...]),
                 expected: [.resized(100, .visible)]),
        Scenario(name: "reaction without a height change", previous: base, next: [incoming(100, attributes: 3)] + Array(base[1...]),
                 expected: [.attributesChanged(100, .visible)]),
        Scenario(name: "views off screen", previous: base, next: Array(base[0 ..< 9]) + [incoming(91, attributes: 9)] + Array(base[10...]),
                 expected: [.attributesChanged(91, .above)]),
        Scenario(name: "placeholder turns real", previous: [placeholder(9001)] + base, next: [incoming(101)] + base,
                 expected: [.replaced(old: 9001, new: 101, .below)], arrivals: []),
        Scenario(name: "live draft turns into the final message", previous: [placeholder(9001, height: 40)] + base, next: [incoming(101, height: 52)] + base,
                 visible: [9001, 100, 99, 98], expected: [.replaced(old: 9001, new: 101, .visible)], arrivals: []),
        Scenario(name: "new day header with the arrival", previous: [dateHeader(-1)] + base, next: [incoming(101), dateHeader(-2), dateHeader(-1)] + base,
                 expected: [.appendedAtBottom([101], .incoming), .dateHeaderChanged(removed: [], inserted: [-2])], arrivals: [101]),
        Scenario(name: "date header replaced", previous: [incoming(101), dateHeader(-1)] + base, next: [incoming(101), dateHeader(-2)] + base,
                 visible: [101, -1, 100], expected: [.dateHeaderChanged(removed: [-1], inserted: [-2])]),
        Scenario(name: "arrival above trailing accessory rows", previous: [accessory(-10), accessory(-11)] + base,
                 next: [accessory(-10), accessory(-11), incoming(101)] + base,
                 expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]),
        Scenario(name: "arrival after a service row", previous: [service(100)] + Array(base[1...]), next: [incoming(101), service(100)] + Array(base[1...]),
                 expected: [.appendedAtBottom([101], .incoming)], arrivals: [101]),
        Scenario(name: "album splits into messages", previous: [incoming(7000, height: 200, group: 7)] + base,
                 next: [incoming(7002, height: 100, group: 7), incoming(7001, height: 100, group: 7)] + base,
                 visible: [7000, 100, 99], expected: [.regrouped(removed: [7000], inserted: [7002, 7001], .visible)], arrivals: []),
        Scenario(name: "album gains a member in place", previous: [incoming(7000, height: 200, group: 7)] + base,
                 next: [incoming(7000, height: 300, group: 7, content: 1)] + base,
                 visible: [7000, 100, 99], expected: [.edited(7000, .visible)]),
        Scenario(name: "a sent message moves past a newer one", previous: [outgoing(101), incoming(102)] + base, next: [incoming(102), outgoing(101)] + base,
                 visible: [101, 102, 100], expected: [.moved([101])]),
        Scenario(name: "unread separator removed on screen", previous: [incoming(101), separator(-5)] + base, next: [incoming(101)] + base,
                 visible: [101, -5, 100], expected: [.deleted([-5], .visible)]),
        Scenario(name: "window replaced by a jump", previous: base, next: history(500, count: 10),
                 expected: [.windowReplaced(removed: 12, inserted: 10)]),
        Scenario(name: "opening from empty", previous: [], next: base,
                 expected: [.windowReplaced(removed: 0, inserted: 12)]),
        Scenario(name: "nothing changed", previous: base, next: base, expected: []),
        Scenario(name: "a list of accessory rows still has edges", previous: (0 ..< 6).map { accessory(100 - $0) },
                 next: [accessory(101)] + (0 ..< 6).map { accessory(100 - $0) } + [accessory(10)], visible: [100, 99],
                 expected: [.appendedAtBottom([101], .incoming), .insertedAbove([10])], arrivals: [101]),
    ]

    func testEveryScenarioClassifiesToItsEvents() {
        for scenario in Self.scenarios {
            let changes = classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest)
            XCTAssertEqual(changes.events, scenario.expected, scenario.name)
            if let arrivals = scenario.arrivals {
                XCTAssertEqual(changes.arrivals, arrivals, scenario.name)
            }
        }
    }

    func testClassificationIsDeterministic() {
        for scenario in Self.scenarios {
            let first = classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest)
            for _ in 0 ..< 3 {
                let again = classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest)
                XCTAssertEqual(again.events, first.events, scenario.name)
            }
        }
    }

    func testEveryInsertedAndDeletedRowIsReportedExactlyOnce() {
        for scenario in Self.scenarios {
            let changes = classify(scenario.previous, scenario.next, visible: scenario.visible, containsNewest: scenario.containsNewest)
            if changes.replacesWindow { continue }
            let previousIds = Set(scenario.previous.map(\.id))
            let nextIds = Set(scenario.next.map(\.id))
            var reported: [Int] = []
            for event in changes.events {
                switch event {
                case let .appendedAtBottom(ids, _), let .ownSendStarted(ids), let .insertedAbove(ids), let .insertedBelow(ids), let .inserted(ids, _), let .deleted(ids, _):
                    reported.append(contentsOf: ids)
                case let .dateHeaderChanged(removed, inserted), let .regrouped(removed, inserted, _):
                    reported.append(contentsOf: removed + inserted)
                case let .replaced(old, new, _):
                    reported.append(contentsOf: [old, new])
                case let .ownSendCompleted(ids):
                    for id in ids {
                        if let row = scenario.next.first(where: { $0.id == id }), let old = row.replaces, !nextIds.contains(old) {
                            reported.append(contentsOf: [old, id])
                        }
                    }
                default:
                    break
                }
            }
            let expected = previousIds.symmetricDifference(nextIds)
            XCTAssertEqual(Set(reported), expected, scenario.name)
            XCTAssertEqual(reported.count, Set(reported).count, "\(scenario.name) reports a row twice")
        }
    }
}
