import LoomCore
import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class PeerPickerRulesTests: XCTestCase {
    private let me = PickerPeers.user(1, "Me")
    private let anna = PickerPeers.user(2, "Anna", last: "B"), boris = PickerPeers.user(3, "Boris", last: "A")
    private let deleted = PickerPeers.user(4, nil), groupBot = PickerPeers.user(5, "Bot", last: "C", bot: [.worksWithGroups]), soloBot = PickerPeers.user(6, "Solo", last: "D", bot: [])

    private func describe(_ rows: [PeerPickerRow]) -> [String] {
        rows.map { row in
            switch row {
            case let .section(section): return "\(section)"
            case let .peer(peer, _, enabled): return "\(peer.id.id._internalGetInt64Value())" + (enabled ? "" : " off")
            }
        }
    }
    private func contacts(_ people: [Peer]? = nil, recent: [Peer]? = nil, blocks: [PeerPickerBlock] = [], selected: [PeerId] = [], excluded: Set<PeerId> = [], excludeBots: Bool = false, visibility: PeerPickerVisibility = .init()) -> [String] {
        describe(PeerPickerRules.contactRows(contacts: people ?? [anna, me, soloBot, groupBot, deleted, boris], account: me, recent: recent, blocks: blocks, defaultSelected: selected, excluded: excluded, excludeBots: excludeBots, visibility: visibility, presence: { _ in nil }))
    }

    func testContactsAreSortedByLastNameWithoutTheAccountDeletedPeopleAndBotsThatCannotJoinGroups() {
        XCTAssertEqual(contacts(), ["3", "2", "5"])
        XCTAssertEqual(contacts(excludeBots: true), ["3", "2"])
        XCTAssertEqual(contacts(visibility: .init(isPrivate: true, allowsActivity: { $0 != self.boris.id })), ["2", "5"])
    }

    func testExcludedContactsStayInTheListDisabled() {
        XCTAssertEqual(contacts(excluded: [anna.id]), ["3", "2 off", "5"])
    }

    func testBlocksThenSelectedThenFrequentThenTheRestWithoutRepeats() {
        let blocks = [PeerPickerBlock(separator: "Managers", peerIds: [me.id, groupBot.id]), PeerPickerBlock(separator: "Nobody", peerIds: [deleted.id])]
        XCTAssertEqual(contacts(recent: [anna, me, groupBot], blocks: blocks, selected: [boris.id]), ["block(\"Managers\")", "1", "5", "3", "frequent", "2", "contacts"])
        XCTAssertEqual(contacts([anna, groupBot, boris], blocks: blocks), ["block(\"Managers\")", "5", "1", "3", "2"])
    }

    func testSearchKeepsLocalResultsOutOfTheGlobalOnes() {
        let news = PickerPeers.channel(7, "News"), team = PickerPeers.channel(8, "Team", group: true)
        func find(_ settings: PeerPickerSettings) -> [String] {
            let found = PeerPickerRules.contactMatches(local: [me, anna, soloBot, news], remote: [anna, boris, team, groupBot], query: "a", settings: settings, visibility: .init(), accountPeerId: me.id)
            return describe(PeerPickerRules.contactMatchRows(found, excluded: [boris.id], presences: [:]))
        }
        XCTAssertEqual(find([]), ["2", "globalPeers", "3 off", "5"])
        XCTAssertEqual(find([.groups, .channels, .excludeBots]), ["2", "7", "globalPeers", "3 off", "8"])
    }

    func testMembersContactsAndGlobalResultsAppearOnce() {
        let member = RenderedChannelParticipant(participant: .creator(id: anna.id, adminInfo: nil, rank: nil), peer: .init(anna))
        XCTAssertEqual(describe(PeerPickerRules.memberRows([member], contacts: [(anna, nil), (boris, nil)], global: [(boris, nil), (me, nil), (groupBot, nil)], accountPeerId: me.id)), ["2", "memberContacts", "3", "memberGlobal", "5"])
        let bot = RenderedChannelParticipant(participant: .creator(id: groupBot.id, adminInfo: nil, rank: nil), peer: .init(groupBot))
        XCTAssertEqual(describe(PeerPickerRules.ownerRows(admins: [bot], members: [member, bot], query: "", accountPeerId: me.id, title: { _ in "" })), ["groupMembers", "2"])
    }

    func testGroupSearchMatchesTheStartOfAnyWord() {
        let list: [GroupParticipant] = [.creator(id: anna.id, rank: nil), .admin(id: boris.id, invitedBy: anna.id, invitedAt: 0, rank: nil)]
        let title: (Peer) -> String = { $0.id == self.anna.id ? "Anna Bell" : "Boris" }
        func find(_ query: String) -> [PeerId]? { PeerPickerRules.groupMembers(list, peers: [anna.id: anna, boris.id: boris], query: query, accountPeerId: anna.id, title: title)?.map(\.peer.id) }
        XCTAssertEqual(find("B"), [anna.id, boris.id])
        XCTAssertEqual(find("ell"), [])
        XCTAssertNil(PeerPickerRules.groupMembers([list[1]], peers: [boris.id: boris], query: "", accountPeerId: anna.id, title: title))
    }

    func testOwnerSearchKeepsAdminsByAnyWordAndLeavesMembersToTheServer() {
        let people = [anna, boris].map { RenderedChannelParticipant(participant: .creator(id: $0.id, adminInfo: nil, rank: nil), peer: .init($0)) }
        func find(_ query: String, members: [RenderedChannelParticipant] = []) -> [String] {
            describe(PeerPickerRules.ownerRows(admins: people, members: members, query: query, accountPeerId: me.id, title: { $0.id == self.anna.id ? "Anna Bell" : "Boris" }))
        }
        XCTAssertEqual(find(""), ["groupAdmins", "2", "3"])
        XCTAssertEqual(find("B"), ["groupAdmins", "2", "3"])
        XCTAssertEqual(find("bor"), ["groupAdmins", "3"])
        XCTAssertEqual(find("ell"), [])
        XCTAssertEqual(find("bor", members: people), ["groupAdmins", "3", "groupMembers", "2"])
    }

    func testBotRequestAsksForTheRightChats() {
        let own = PickerPeers.channel(9, "Own", flags: [.isCreator], rights: [.canPostMessages], username: "own"), other = PickerPeers.channel(10, "Other")
        let request = ReplyMarkupButtonRequestPeerType.channel(.init(isCreator: true, hasUsername: true, userAdminRights: .init(rights: [.canPostMessages]), botAdminRights: .init(rights: [.canPinMessages, .canPostMessages, .canPostStories])))
        XCTAssertEqual([own, other].map { PeerPickerRules.matchesBotRequest($0, request) }, [true, false])
        XCTAssertFalse(PeerPickerRules.matchesBotRequest(anna, request))
        let needs = PeerPickerRules.botRequirements(request) { "\($0.rawValue)" }
        XCTAssertTrue(needs.hasHeader)
        guard case let .record(record) = needs.record else { return XCTFail("Expected a record") }
        XCTAssertEqual(record["adminRights"], .list([TelegramChatAdminRightsFlags.canPostMessages, .canPinMessages].map { .string("\($0.rawValue)") }))
    }
}
