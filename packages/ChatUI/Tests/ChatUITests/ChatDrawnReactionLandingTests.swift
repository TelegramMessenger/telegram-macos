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
        var cancels = 0
        var landings: [(key: Landing.Key, flew: Bool)] = []
        var locates = 0

        lazy var landing = Landing(environment: .init(
            take: { [weak self] key in self?.interactive.removeValue(forKey: key) },
            isSelected: { [weak self] _ in self?.selected ?? false },
            locate: { [weak self] _ in
                guard let self else { return .unavailable }
                self.locates += 1
                return self.locations.count > 1 ? self.locations.removeFirst() : self.locations[0]
            },
            fly: { [weak self] _, source, target, completion in
                self?.flights.append((source, target, completion))
                return { [weak self] in self?.cancels += 1 }
            },
            land: { [weak self] landing, flew in self?.landings.append((landing.key, flew)) },
            nextFrame: { [weak self] body in self?.frames.append(body) }
        ))

        func runFrames() {
            while !frames.isEmpty {
                frames.removeFirst()()
            }
        }
    }

    private let messageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 10)
    private let like: MessageReaction.Reaction = .builtin("👍")
    private let source = NSRect(x: 10, y: 400, width: 30, height: 30)

    private var key: Landing.Key { Landing.Key(messageId: messageId, value: like) }
    private var candidate: Landing.Candidate { Landing.Candidate(key: key, stableId: AnyHashable(1)) }

    func testPickerRectFliesOnceToDrawnIconThenPlaysOneEffect() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.landing.note([candidate])
        XCTAssertTrue(fake.flights.isEmpty)
        fake.runFrames()
        XCTAssertEqual(fake.flights.count, 1)
        XCTAssertEqual(fake.flights.first?.source, source)
        XCTAssertEqual(fake.flights.first?.target, NSRect(x: 200, y: 100, width: 20, height: 20))
        XCTAssertTrue(fake.landings.isEmpty)
        fake.flights[0].completion()
        XCTAssertEqual(fake.landings.count, 1)
        XCTAssertEqual(fake.landings.first?.key, key)
        XCTAssertEqual(fake.landings.first?.flew, true)
        XCTAssertTrue(fake.landing.isIdle)
    }

    func testWithoutPickerRectPlaysOneEffect() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: nil, isLarge: false)
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertTrue(fake.flights.isEmpty)
        XCTAssertEqual(fake.landings.count, 1)
        XCTAssertEqual(fake.landings.first?.flew, false)
    }

    func testOffScreenRowPlaysNothing() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.locations = [.unavailable]
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertTrue(fake.flights.isEmpty)
        XCTAssertTrue(fake.landings.isEmpty)
        XCTAssertTrue(fake.landing.isIdle)
        XCTAssertTrue(fake.interactive.isEmpty)
    }

    func testRepeatedUpdatesStillLandOnce() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.landing.note([candidate])
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.landing.note([candidate])
        fake.landing.note([candidate])
        fake.runFrames()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertEqual(fake.flights.count, 1)
        fake.flights[0].completion()
        fake.flights[0].completion()
        XCTAssertEqual(fake.landings.count, 1)
    }

    func testUpdateWithoutInteractiveRecordPlaysNothing() {
        let fake = Fake()
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertTrue(fake.flights.isEmpty)
        XCTAssertTrue(fake.landings.isEmpty)
        XCTAssertEqual(fake.locates, 0)
    }

    func testChipNotYetRenderedRetriesOnNextFrames() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.locations = [.waiting, .waiting, .ready(NSRect(x: 50, y: 60, width: 18, height: 18))]
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertEqual(fake.locates, 3)
        XCTAssertEqual(fake.flights.count, 1)
        XCTAssertEqual(fake.flights.first?.target, NSRect(x: 50, y: 60, width: 18, height: 18))
    }

    func testChipThatNeverRendersGivesUp() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.locations = [.waiting]
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertEqual(fake.locates, Landing.attemptLimit)
        XCTAssertTrue(fake.flights.isEmpty)
        XCTAssertTrue(fake.landings.isEmpty)
        XCTAssertTrue(fake.landing.isIdle)
    }

    func testReactionRemovedDuringFlightCancelsWithoutEffect() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: source, isLarge: false)
        fake.landing.note([candidate])
        fake.runFrames()
        XCTAssertEqual(fake.flights.count, 1)
        fake.selected = false
        fake.landing.note([])
        XCTAssertEqual(fake.cancels, 1)
        fake.flights[0].completion()
        XCTAssertTrue(fake.landings.isEmpty)
        XCTAssertTrue(fake.landing.isIdle)
    }

    func testReactionRemovedBeforeChipRendersPlaysNothing() {
        let fake = Fake()
        fake.interactive[key] = .init(rect: nil, isLarge: false)
        fake.landing.note([candidate])
        fake.selected = false
        fake.runFrames()
        XCTAssertEqual(fake.locates, 0)
        XCTAssertTrue(fake.landings.isEmpty)
    }

    func testNewlySelectedFollowsLegacyRule() {
        let stars: MessageReaction.Reaction = .stars
        let heart: MessageReaction.Reaction = .builtin("❤️")
        XCTAssertEqual(Landing.newlySelected(previous: [], next: [MessageReaction(value: like, count: 1, chosenOrder: 0)]), [like])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: like, count: 1, chosenOrder: 0)],
                                             next: [MessageReaction(value: like, count: 2, chosenOrder: 0)]), [])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: like, count: 1, chosenOrder: nil)],
                                             next: [MessageReaction(value: like, count: 2, chosenOrder: 0)]), [like])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: like, count: 1, chosenOrder: 0)],
                                             next: [MessageReaction(value: like, count: 1, chosenOrder: 0), MessageReaction(value: heart, count: 1, chosenOrder: 1)]), [heart])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: like, count: 1, chosenOrder: 0)], next: []), [])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: stars, count: 5, chosenOrder: 0)],
                                             next: [MessageReaction(value: stars, count: 6, chosenOrder: 0)]), [stars])
        XCTAssertEqual(Landing.newlySelected(previous: [MessageReaction(value: stars, count: 6, chosenOrder: 0)],
                                             next: [MessageReaction(value: stars, count: 6, chosenOrder: 0)]), [])
    }
}
