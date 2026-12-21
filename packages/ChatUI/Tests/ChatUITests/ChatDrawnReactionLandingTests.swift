import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatDrawnReactionLandingTests: XCTestCase {
    private typealias Landing = ChatDrawnReactionLanding

    private final class Fake {
        var interactive: [Landing.Key: Landing.Interactive] = [:]
        var selected = true
        var locations: [Landing.Location] = [.ready(NSRect(x: 200, y: 100, width: 20, height: 20))]
        var frames: [() -> Void] = []
        var flights: [(source: NSRect, target: NSRect, completion: () -> Void)] = []
        var cancels = 0, locates = 0
        var landings: [(key: Landing.Key, flew: Bool)] = []

        lazy var landing = Landing(environment: .init(
            take: { [weak self] in self?.interactive.removeValue(forKey: $0) },
            isSelected: { [weak self] _ in self?.selected ?? false },
            locate: { [weak self] _ in
                guard let self else { return .unavailable }
                self.locates += 1
                return self.locations.count > 1 ? self.locations.removeFirst() : self.locations[0]
            },
            fly: { [weak self] _, src, dst, done in self?.flights.append((src, dst, done)); return { [weak self] in self?.cancels += 1 } },
            land: { [weak self] landing, flew in self?.landings.append((landing.key, flew)) },
            nextFrame: { [weak self] in self?.frames.append($0) }
        ))

        func runFrames() { while !frames.isEmpty { frames.removeFirst()() } }
    }

    private let messageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 10)
    private let like: MessageReaction.Reaction = .builtin("👍")
    private let source = NSRect(x: 10, y: 400, width: 30, height: 30)
    private var key: Landing.Key { Landing.Key(messageId: messageId, value: like) }
    private var candidate: Landing.Candidate { Landing.Candidate(key: key, stableId: AnyHashable(1)) }

    func testFlightEffectRetriesCancellationAndDeduplication() {
        let flown = Fake()
        flown.interactive[key] = .init(rect: source, isLarge: false)
        flown.landing.note([candidate]); XCTAssertTrue(flown.flights.isEmpty)
        flown.runFrames()
        XCTAssertTrue(flown.flights.count == 1 && flown.flights[0].source == source && flown.flights[0].target == NSRect(x: 200, y: 100, width: 20, height: 20) && flown.landings.isEmpty)
        flown.flights[0].completion()
        XCTAssertTrue(flown.landings.count == 1 && flown.landings[0].key == key && flown.landings[0].flew && flown.landing.isIdle)

        let direct = Fake()
        direct.interactive[key] = .init(rect: nil, isLarge: false)
        direct.landing.note([candidate]); direct.runFrames()
        XCTAssertTrue(direct.flights.isEmpty && direct.landings.count == 1 && !direct.landings[0].flew)

        let offScreen = Fake()
        offScreen.interactive[key] = .init(rect: source, isLarge: false); offScreen.locations = [.unavailable]
        offScreen.landing.note([candidate]); offScreen.runFrames()
        XCTAssertTrue(offScreen.flights.isEmpty && offScreen.landings.isEmpty && offScreen.landing.isIdle && offScreen.interactive.isEmpty)

        let repeated = Fake()
        for _ in 0..<2 { repeated.interactive[key] = .init(rect: source, isLarge: false); repeated.landing.note([candidate]) }
        repeated.landing.note([candidate]); repeated.runFrames()
        repeated.interactive[key] = .init(rect: source, isLarge: false); repeated.landing.note([candidate]); repeated.runFrames()
        XCTAssertEqual(repeated.flights.count, 1)
        repeated.flights[0].completion(); repeated.flights[0].completion()
        XCTAssertEqual(repeated.landings.count, 1)

        let passive = Fake(); passive.landing.note([candidate]); passive.runFrames()
        XCTAssertTrue(passive.flights.isEmpty && passive.landings.isEmpty && passive.locates == 0)

        let retried = Fake()
        retried.interactive[key] = .init(rect: source, isLarge: false)
        retried.locations = [.waiting, .waiting, .ready(NSRect(x: 50, y: 60, width: 18, height: 18))]
        retried.landing.note([candidate]); retried.runFrames()
        XCTAssertTrue(retried.locates == 3 && retried.flights.count == 1 && retried.flights[0].target == NSRect(x: 50, y: 60, width: 18, height: 18))

        let gaveUp = Fake()
        gaveUp.interactive[key] = .init(rect: source, isLarge: false); gaveUp.locations = [.waiting]
        gaveUp.landing.note([candidate]); gaveUp.runFrames()
        XCTAssertTrue(gaveUp.locates == Landing.attemptLimit && gaveUp.flights.isEmpty && gaveUp.landings.isEmpty && gaveUp.landing.isIdle)

        let cancelled = Fake()
        cancelled.interactive[key] = .init(rect: source, isLarge: false)
        cancelled.landing.note([candidate]); cancelled.runFrames()
        cancelled.selected = false; cancelled.landing.note([])
        XCTAssertEqual(cancelled.cancels, 1)
        cancelled.flights[0].completion()
        XCTAssertTrue(cancelled.landings.isEmpty && cancelled.landing.isIdle)

        let removedEarly = Fake()
        removedEarly.interactive[key] = .init(rect: nil, isLarge: false)
        removedEarly.landing.note([candidate]); removedEarly.selected = false; removedEarly.runFrames()
        XCTAssertTrue(removedEarly.locates == 0 && removedEarly.landings.isEmpty)
    }

    func testNewlySelectedFollowsLegacyRule() {
        let stars: MessageReaction.Reaction = .stars, heart: MessageReaction.Reaction = .builtin("❤️")
        let cases: [([MessageReaction], [MessageReaction], [MessageReaction.Reaction])] = [
            ([], [.init(value: like, count: 1, chosenOrder: 0)], [like]),
            ([.init(value: like, count: 1, chosenOrder: 0)], [.init(value: like, count: 2, chosenOrder: 0)], []),
            ([.init(value: like, count: 1, chosenOrder: nil)], [.init(value: like, count: 2, chosenOrder: 0)], [like]),
            ([.init(value: like, count: 1, chosenOrder: 0)], [.init(value: like, count: 1, chosenOrder: 0), .init(value: heart, count: 1, chosenOrder: 1)], [heart]),
            ([.init(value: like, count: 1, chosenOrder: 0)], [], []),
            ([.init(value: stars, count: 5, chosenOrder: 0)], [.init(value: stars, count: 6, chosenOrder: 0)], [stars]),
            ([.init(value: stars, count: 6, chosenOrder: 0)], [.init(value: stars, count: 6, chosenOrder: 0)], [])
        ]
        for (prev, next, expected) in cases { XCTAssertEqual(Landing.newlySelected(previous: prev, next: next), expected) }
    }
}
