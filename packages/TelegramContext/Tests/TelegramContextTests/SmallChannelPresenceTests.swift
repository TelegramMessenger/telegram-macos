import Foundation
import TelegramCore
import XCTest
@testable import TelegramContext

final class SmallChannelPresenceTests: XCTestCase {
    private let now: Int32 = 1_800_000_000

    func testIdenticalExpirationsUseOneClockSample() {
        let presence = TelegramUserPresence(status: .present(until: now + 1), lastActivity: 0)
        let presences = [EnginePeer.Id(1): presence, EnginePeer.Id(2): presence]
        var reads = 0
        let online = SmallChannelPresence.onlineCount(presences, timestamp: Double(now)) {
            reads += 1
            return Double(now) + (reads > 2 ? 2 : 0)
        }
        XCTAssertEqual(online, 2)
        XCTAssertEqual(reads, 1)
    }

    func testClockSkewAndStrictExpiry() {
        for skew: Int32 in [-120, 0, 120] {
            let server = now + skew
            let presences = [
                EnginePeer.Id(1): TelegramUserPresence(status: .present(until: server), lastActivity: 0),
                EnginePeer.Id(2): TelegramUserPresence(status: .present(until: server + 1), lastActivity: 0),
                EnginePeer.Id(3): TelegramUserPresence(status: .recently(isHidden: false), lastActivity: server - 30),
                EnginePeer.Id(4): TelegramUserPresence(status: .recently(isHidden: false), lastActivity: server - 29),
                EnginePeer.Id(5): TelegramUserPresence(status: .lastWeek(isHidden: false), lastActivity: server),
            ]
            XCTAssertEqual(SmallChannelPresence.onlineCount(presences, timestamp: Double(now)) { Double(server) }, 2)
            if skew == 0 {
                XCTAssertEqual(SmallChannelPresence.onlineCount(presences, timestamp: Double(now)) { 0 }, 2)
            }
        }
    }

    func testEmptyListAvoidsTheClock() {
        XCTAssertEqual(SmallChannelPresence.onlineCount([:], timestamp: Double(now)) {
            XCTFail("No clock sample needed")
            return 0
        }, 0)
    }

    func testLocalClockOutsideThePresenceTimestampRange() {
        let presences = [
            EnginePeer.Id(1): TelegramUserPresence(status: .present(until: now + 1), lastActivity: 0),
            EnginePeer.Id(2): TelegramUserPresence(status: .recently(isHidden: true), lastActivity: now - 29),
            EnginePeer.Id(3): TelegramUserPresence(status: .present(until: now), lastActivity: 0)
        ]
        for local in [Double(Int32.max), Double(Int32.max) + 1, Double(Int32.min) - 1] {
            XCTAssertEqual(SmallChannelPresence.onlineCount(presences, timestamp: local) { Double(now) }, 2)
        }
        XCTAssertEqual(SmallChannelPresence.onlineCount(presences, timestamp: Double(Int32.max) + 1) { 0 }, 0)
    }

    func testFractionalClockOffsetsMatchRelativePresenceAndStrictExpiry() {
        for local in [Double(now) - 0.75, Double(now), Double(now) + 0.25] {
            for skew in [-3.75, -0.5, 0, 0.75, 2.5] {
                for expiry in [Int32.min + 30, now - 4, now - 1, now, now + 1, now + 3, Int32.max] {
                    let present = TelegramUserPresence(status: .present(until: expiry), lastActivity: 0)
                    let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: expiry - 30)
                    for presence in [present, recent] {
                        let status = relativeUserPresenceStatus(presence, timeDifference: skew, relativeTo: Int32(local))
                        let count = SmallChannelPresence.onlineCount([EnginePeer.Id(1): presence], timestamp: local) { local + skew }
                        if case let .online(until) = status, until > Int32(local) {
                            XCTAssertEqual(count, 1)
                        } else {
                            XCTAssertEqual(count, 0)
                        }
                    }
                }
            }
        }
    }

    func testLimitAppliesBeforeRemovingDuplicateIds() {
        let members = (1...200).map { index -> RenderedChannelParticipant in
            let id = EnginePeer.Id(Int64(index))
            let user = TelegramUser(id: id, accessHash: nil, firstName: "Test", lastName: nil, username: nil,
                                    phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                    usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                    profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            return RenderedChannelParticipant(participant: .member(id: id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .user(user))
        }
        XCTAssertEqual(SmallChannelPresence.peerIds([]), [])
        XCTAssertEqual(SmallChannelPresence.peerIds(members), Set(members.map { $0.peer.id }))
        XCTAssertEqual(SmallChannelPresence.peerIds([members[0]] + members), Set(members.dropLast().map { $0.peer.id }))
    }
}
