import LoomCore
import PeerDisplayName
import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class PeerNameRuleTests: XCTestCase {
    private let records = LoomAppDataRecords(accountPeerId: PeerId(1), avatarName: { "peer:\($0.toInt64())" })

    private func user(_ first: String?, _ last: String?, phone: String? = nil, id: Int64 = 7) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: last,
                     username: nil, phone: phone, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                     storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private var people: [(String, TelegramUser, String, String)] {
        let deleted = PeerDisplayRule.title(user(nil, nil)), hidden = PeerDisplayRule.title(user("Hidden", nil, id: 2_666_000))
        return [("full name", user("Ada", "Lovelace"), "Ada Lovelace", "Ada Lovelace"),
                ("only a last name", user(nil, "Lovelace"), "Lovelace", "Lovelace"),
                ("an empty last name", user("Ada", ""), "Ada", "Ada"),
                ("an empty first name", user("", "Lovelace"), "Lovelace", "Lovelace"),
                ("no names and a phone number", user(nil, nil, phone: "1555"), deleted, deleted),
                ("empty names and a phone number", user("", "", phone: "1555"), "1555", ""),
                ("an empty first name and a phone number", user("", nil, phone: "1555"), "1555", ""),
                ("nothing at all", user("", nil), "", ""),
                ("a deleted account", user(nil, nil), deleted, deleted),
                ("the hidden author", user("Hidden", nil, id: 2_666_000), hidden, hidden)]
    }

    func testTheRuleTextsAreTheOnesThePersonSees() {
        XCTAssertFalse(PeerDisplayRule.title(user(nil, nil)).isEmpty)
        XCTAssertNotEqual(PeerDisplayRule.title(user("Hidden", nil, id: 2_666_000)), "Hidden")
        XCTAssertNotEqual(PeerDisplayRule.title(user(nil, nil)), PeerDisplayRule.title(user("Hidden", nil, id: 2_666_000)))
    }

    func testRecordsGiveEveryKindOfUserTheNameOfTheRuleAndTheReadApiNeverGetsAPhoneNumber() {
        for (kind, person, record, api) in people {
            XCTAssertEqual(field(records.peer(.user(person), presence: nil), "title"), .string(record), kind)
            XCTAssertEqual(field(project(EnginePeer.user(person)), "title"), .string(api), kind)
            XCTAssertEqual(PeerDisplayRule.named(person), record, kind)
            XCTAssertEqual(PeerDisplayRule.named(person, phone: false), api, kind)
        }
        XCTAssertEqual(LoomTelegramReadHooks.current.peerDisplayTitle(user(nil, nil, phone: "1555")), PeerDisplayRule.title(user(nil, nil)))
        XCTAssertEqual(PeerDisplayRule.title(user("", nil)), " ")
    }

    func testRecordsFlagADeletedAccountOnlyWhenBothNamesAreMissing() {
        for (kind, person, _, _) in people {
            let deleted = person.firstName == nil && person.lastName == nil && person.id.id._internalGetInt64Value() != 2_666_000
            XCTAssertEqual(field(records.peer(.user(person), presence: nil), "deleted"), .bool(deleted), kind)
        }
        XCTAssertEqual(field(records.peer(.user(user("", "")), presence: nil), "deleted"), .bool(false))
    }

    func testGroupsAndChannelsKeepTheirTitleAndSecretChatsFollowTheRule() {
        let group = PickerPeers.group(3, "Team"), channel = PickerPeers.channel(4, "News"), untitled = PickerPeers.channel(5, "")
        XCTAssertEqual(field(records.peer(.legacyGroup(group), presence: nil), "title"), "Team")
        XCTAssertEqual(field(records.peer(.channel(channel), presence: nil), "title"), "News")
        XCTAssertEqual(field(project(EnginePeer.channel(channel)), "title"), "News")
        XCTAssertEqual(field(records.peer(.channel(untitled), presence: nil), "title"), "")
        let secret = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(9)), creationDate: 0,
                                        regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), accessHash: 0,
                                        role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        XCTAssertEqual(field(records.peer(.secretChat(secret), presence: nil), "title"), "")
        XCTAssertEqual(project(EnginePeer.secretChat(secret)), .null)
    }

    func testCompactNamesFollowTheCompactRule() {
        XCTAssertEqual(PeerDisplayRule.compact(user("Ada", "Lovelace")), "Ada")
        XCTAssertEqual(PeerDisplayRule.compact(user(nil, "Lovelace")), "Lovelace")
        XCTAssertEqual(PeerDisplayRule.compact(user("", "", phone: "1555")), "1555")
        XCTAssertEqual(PeerDisplayRule.compact(user(nil, nil)), PeerDisplayRule.title(user(nil, nil)))
        XCTAssertEqual(PeerDisplayRule.compact(PickerPeers.channel(4, "News")), "News")
    }
}
