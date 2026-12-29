import LoomCore
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import BusinessUI

final class BusinessPageTests: XCTestCase {
    private let friend = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))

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
        let other = EnginePeer.Id(8), third = EnginePeer.Id(9)
        func chats(_ peers: EnginePeer.Id..., exclude: Bool = true) -> BusinessPage.Recipients { .init(categories: [], additionalPeers: Set(peers), excludePeers: [], exclude: exclude) }
        func away(_ chats: BusinessPage.Recipients, offline: Bool = false) -> TelegramBusinessAwayMessage { .init(shortcutId: 5, recipients: chats, schedule: .always, sendWhenOffline: offline) }
        func bot(_ id: EnginePeer.Id, _ rights: TelegramBusinessBotRights, _ chats: BusinessPage.Recipients) -> TelegramAccountConnectedBot { .init(id: id, recipients: chats, rights: rights) }
        func stays(_ mine: TelegramBusinessAwayMessage) -> TelegramBusinessAwayMessage? { BusinessPage.merged(.init(mine: mine, seen: away(chats(friend, other)), now: away(chats(friend, other, third)))) }
        XCTAssertEqual(stays(away(chats(friend, other), offline: true)), away(chats(friend, other, third), offline: true))
        XCTAssertEqual(stays(away(chats(friend))), away(chats(friend, third)))
        XCTAssertEqual(stays(away(chats(friend, exclude: false))), away(chats(friend, exclude: false)))
        let one = chats(other, exclude: false), two = chats(other, third, exclude: false)
        func connects(_ mine: EnginePeer.Id, now: EnginePeer.Id) -> TelegramAccountConnectedBot? { BusinessPage.merged(.init(mine: bot(mine, [.reply, .readMessages], one), seen: bot(friend, .reply, one), now: bot(now, [], two))) }
        XCTAssertEqual(connects(friend, now: friend), bot(friend, .readMessages, two))
        XCTAssertEqual(connects(other, now: friend), bot(other, [.reply, .readMessages], two))
        XCTAssertNil(connects(friend, now: third))
    }

    func testDoneKeepsWhatAnotherDeviceChangedInHoursIntroAndPlace() {
        func hours(_ zone: String, _ times: [Int]...) -> TelegramBusinessHours { .init(timezoneId: zone, weeklyTimeIntervals: times.map { .init(startMinute: $0[0], endMinute: $0[1]) }) }
        func week(mine: TelegramBusinessHours?, seen: TelegramBusinessHours?, now: TelegramBusinessHours?) -> TelegramBusinessHours? { BusinessPage.merged(.init(mine: mine, seen: seen, now: now)) }
        let seen = hours("Asia/Dubai", [540, 1080], [1980, 2520])
        XCTAssertEqual(week(mine: hours("Asia/Dubai", [540, 1080], [1980, 2520], [8640, 10080]), seen: seen, now: hours("Europe/Paris", [600, 1080], [1980, 2520])),
                       hours("Europe/Paris", [600, 1080], [1980, 2520], [8640, 10080]))
        XCTAssertEqual(week(mine: hours("Asia/Dubai", [660, 1080], [1980, 2520]), seen: seen, now: hours("Asia/Dubai", [600, 1080], [2040, 2520])),
                       hours("Asia/Dubai", [660, 1080], [2040, 2520]))
        XCTAssertEqual(week(mine: hours("Asia/Dubai", [0, 2880], [2880, 3000]), seen: hours("Asia/Dubai", [0, 1439], [1440, 2880], [2880, 3000]), now: hours("Asia/Dubai", [2880, 3060])),
                       hours("Asia/Dubai", [2880, 3060]))
        XCTAssertNil(week(mine: nil, seen: seen, now: hours("Asia/Dubai", [600, 1080])))
        XCTAssertNil(week(mine: seen, seen: seen, now: nil))

        func place(_ address: String, _ latitude: Double) -> TelegramBusinessLocation { .init(address: address, coordinates: .init(latitude: latitude, longitude: 55)) }
        XCTAssertEqual(BusinessPage.merged(.init(mine: place("Marina", 26), seen: place("Marina", 25), now: place("Marina Walk", 25))), place("Marina Walk", 26))
        XCTAssertNil(BusinessPage.merged(.init(mine: nil, seen: place("Marina", 25), now: place("Marina Walk", 25))))

        func intro(_ title: String, _ text: String) -> CachedTelegramBusinessIntro { .known(.init(title: title, text: text, stickerFile: nil)) }
        XCTAssertEqual(BusinessPage.merged(.init(mine: intro("Hi", "Old"), seen: intro("Hello", "Old"), now: intro("Hello", "New"))), intro("Hi", "New"))
        XCTAssertEqual(BusinessPage.merged(.init(mine: intro("Mine", ""), seen: .unknown, now: intro("Theirs", "Kept"))), intro("Mine", "Kept"))
        XCTAssertEqual(BusinessPage.merged(.init(mine: .known(nil), seen: intro("Hi", ""), now: intro("Hi", "New"))), .known(nil))
        XCTAssertEqual(BusinessPage.merged(.init(mine: intro("", ""), seen: intro("Hello", "Old"), now: intro("Hello", "Old"))), .known(nil))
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
            var local = "old", sent: [String] = [], answer: String?, pending = cancels
            let token = LoomCallToken { answer = (try? $0.get()) == nil ? "refused" : "saved" }
            BusinessPage.save({ _ in value }, over: Signal { $0.putNext(local); $0.putCompletion(); return EmptyDisposable }, refresh: Signal { subscriber in
                if !sent.isEmpty && pending { pending = false; return EmptyDisposable }
                if !sent.isEmpty { local = server }
                subscriber.putNext(true); subscriber.putCompletion(); return EmptyDisposable
            }, LoomCall(token: token) { _, _ in }, exact: value == "") { value in Signal { local = value; sent.append(value); $0.putCompletion(); return EmptyDisposable } }
            if cancels { token.cancel() }
            return (answer, sent, local)
        }
        XCTAssertEqual(save("", server: "other").answer, "refused")
        XCTAssertEqual(save("", server: "").answer, "saved")
        XCTAssertEqual(save("new", server: "new").answer, "saved")
        XCTAssertEqual(save("new ", server: "new").answer, "saved")
        XCTAssertEqual(save("new", server: "old").answer, "refused")
        XCTAssert(save("new", server: "old", cancels: true) == (nil, ["new"], "old"))
        XCTAssert(save("new", server: "other", cancels: true) == (nil, ["new"], "other"))
        XCTAssert(save(nil, server: "new") == ("refused", [], "old"))
    }
}
