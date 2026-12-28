import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import BusinessUI

final class BusinessPageTests: XCTestCase {
    private let friend = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))

    func testAMessageKeepsItsScheduleAndRecipients() throws {
        let ids: Value = ["existingChats", "contacts", .string("\(friend.toInt64())")]
        func draft(_ fields: [String: Value]) -> LoomRecord { (["shortcutId": 5, "exclude": false, "ids": ids] as LoomRecord).merging(fields) }
        for schedule in [["schedule": "always"], ["schedule": "outside"], ["schedule": "custom", "start": 100, "end": 200]] as [[String: Value]] {
            let draft = draft(schedule.merging(["offline": true]) { $1 }), message = try XCTUnwrap(BusinessPage.away(draft))
            XCTAssertEqual(message.recipients.categories, [.existingChats, .contacts])
            XCTAssertEqual(message.recipients.additionalPeers, [friend])
            XCTAssertEqual(BusinessPage.away(message), .record(draft))
        }
        XCTAssertNil(BusinessPage.away(draft(["schedule": "custom", "start": 100])))
        let greeting = draft(["period": 14])
        XCTAssertEqual(try BusinessPage.greeting(XCTUnwrap(BusinessPage.greeting(greeting))), .record(greeting))
        XCTAssertNil(BusinessPage.greeting(draft([:])))
    }

    func testAChatbotKeepsItsChatsAndRights() throws {
        let id = Value.string("\(friend.toInt64())")
        let bot = try XCTUnwrap(BusinessPage.connectedBot(["bot": id, "exclude": false, "categories": ["newChats"], "peers": [id], "excluded": [], "rights": 3]))
        XCTAssertEqual(BusinessPage.connected(bot), ["bot": id, "exclude": false, "categories": ["newChats"], "peers": [id], "excludePeers": [], "rightsMask": 3])
        XCTAssertNil(BusinessPage.connectedBot(["exclude": false]))
    }

    func testWhatAnotherDeviceChangedStays() {
        let other = PeerId(8), third = PeerId(9)
        func chats(_ peers: PeerId..., exclude: Bool = true) -> BusinessPage.Recipients { .init(categories: [], additionalPeers: Set(peers), excludePeers: [], exclude: exclude) }
        func away(_ chats: BusinessPage.Recipients, offline: Bool = false) -> TelegramBusinessAwayMessage { .init(shortcutId: 5, recipients: chats, schedule: .always, sendWhenOffline: offline) }
        func bot(_ id: PeerId, _ rights: TelegramBusinessBotRights, _ chats: BusinessPage.Recipients) -> TelegramAccountConnectedBot { .init(id: id, recipients: chats, rights: rights) }
        func stays(_ mine: TelegramBusinessAwayMessage) -> TelegramBusinessAwayMessage? { BusinessPage.merged(.init(mine: mine, seen: away(chats(friend, other)), now: away(chats(friend, other, third)))) }
        XCTAssertEqual(stays(away(chats(friend, other), offline: true)), away(chats(friend, other, third), offline: true))
        XCTAssertEqual(stays(away(chats(friend))), away(chats(friend, third)))
        XCTAssertEqual(stays(away(chats(friend, exclude: false))), away(chats(friend, exclude: false)))
        let one = chats(other, exclude: false), two = chats(other, third, exclude: false)
        func connects(_ mine: PeerId, now: PeerId) -> TelegramAccountConnectedBot? { BusinessPage.merged(.init(mine: bot(mine, [.reply, .readMessages], one), seen: bot(friend, .reply, one), now: bot(now, [], two))) }
        XCTAssertEqual(connects(friend, now: friend), bot(friend, .readMessages, two))
        XCTAssertEqual(connects(other, now: friend), bot(other, [.reply, .readMessages], two))
        XCTAssertNil(connects(friend, now: third))
    }

    func testHoursAndPlaceAreHandedOver() {
        let schedule: LoomRecord = ["timezone": "Asia/Dubai", "intervals": [[60, 120], [1440, 1500]]]
        XCTAssertEqual(BusinessPage.hours(BusinessPage.hours(schedule)), .record(schedule.merging(["enabled": true])))
        XCTAssertEqual(BusinessPage.hours(nil as TelegramBusinessHours?), ["enabled": false, "timezone": "", "intervals": []])
        XCTAssertEqual(BusinessPage.location(.init(address: "Marina", coordinates: .init(latitude: 25, longitude: 55))), ["enabled": true, "address": "Marina", "lat": 25.0, "lon": 55.0])
        XCTAssertEqual(BusinessPage.location(nil), ["enabled": false, "address": "", "lat": .null, "lon": .null])
    }

    func testCategoriesAreNamed() {
        XCTAssertEqual(Set(["existingChats", "newChats", "contacts", "nonContacts"].compactMap { BusinessChatPicker.category($0)?.peer.id }).count, 4)
        XCTAssertNil(BusinessChatPicker.category("friends"))
    }

    func testASettingIsSavedOnlyWhenTheServerKeepsIt() {
        func save(_ value: String?, server: String, cancels: Bool = false) -> (answer: String?, sent: [String], local: String) {
            var local = "old", sent: [String] = [], answer: String?
            let token = LoomCallToken { answer = (try? $0.get()) == nil ? "refused" : "saved" }
            BusinessPage.save({ _ in value }, over: Signal { $0.putNext(local); $0.putCompletion(); return EmptyDisposable }, refresh: Signal { subscriber in
                if !cancels { local = server; subscriber.putCompletion() }
                return EmptyDisposable
            }, LoomCall(token: token) { _, _ in }) { value in
                Signal { local = value; sent.append(value); $0.putCompletion(); return EmptyDisposable }
            }
            if cancels { token.cancel() }
            return (answer, sent, local)
        }
        XCTAssertEqual(save("new", server: "new").answer, "saved")
        XCTAssertEqual(save("new ", server: "new").answer, "saved")
        XCTAssertEqual(save("new", server: "old").answer, "refused")
        XCTAssert(save("new", server: "new", cancels: true) == (nil, ["new", "old"], "old"))
        XCTAssert(save(nil, server: "new") == ("refused", [], "old"))
    }
}
