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
        func save(_ value: String, server: String, cancels: Bool = false) -> (answer: String?, sent: [String], local: String) {
            var local = "old", sent: [String] = [], answer: String?
            let token = LoomCallToken { answer = (try? $0.get()) == nil ? "refused" : "saved" }
            BusinessPage.save(value, over: Signal { $0.putNext(local); $0.putCompletion(); return EmptyDisposable }, refresh: Signal { subscriber in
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
    }
}
