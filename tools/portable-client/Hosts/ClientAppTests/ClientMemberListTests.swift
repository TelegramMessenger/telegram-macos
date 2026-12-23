@testable import ClientApp
import Postbox
import TelegramCore
import XCTest

final class ClientMemberListTests: XCTestCase {
    private func member(_ id: Int64, admin: Bool = false) -> ClientMember {
        let info = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: []), promotedBy: SamplePeers.id(1), canBeEditedByAccountPeer: true)
        return ClientMember(ChannelParticipant.member(id: SamplePeers.id(id), invitedAt: 0, adminInfo: admin ? info : nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil))
    }

    private func members(_ ids: ClosedRange<Int64>) -> [ClientMember] { ids.map { member($0) } }

    private func ids(_ list: ClientMemberList) -> [Int64] { list.members.map { $0.id.id._internalGetInt64Value() } }

    private func loaded(_ pages: [ClientMember]...) throws -> ClientMemberList {
        var list = ClientMemberList()
        for page in pages { list.receive(page, for: try XCTUnwrap(list.next())) }
        return list
    }

    func testPagesFollowEachOtherUntilAShortOne() throws {
        var list = ClientMemberList(), offsets: [Int] = []
        for page in [members(1 ... 64), members(65 ... 128), members(129 ... 151)] {
            let request = try XCTUnwrap(list.next())
            offsets.append(request.offset)
            XCTAssertNil(list.next())
            list.receive(page, for: request)
        }
        XCTAssertEqual(offsets, [0, 64, 128])
        XCTAssertEqual(ids(list), Array(1 ... 151))
        XCTAssertFalse(list.hasMore || list.isLoading)
        XCTAssertNil(list.next())
    }

    func testAMemberWhoMovedBetweenPagesIsListedOnceAndPagingGoesOn() throws {
        var list = try loaded(members(1 ... 64), members(60 ... 123))
        XCTAssertEqual(ids(list), Array(1 ... 123))
        XCTAssertEqual(list.next()?.offset, 128)
        list = try loaded(members(1 ... 64), members(1 ... 64))
        XCTAssertEqual(ids(list), Array(1 ... 64))
        XCTAssertEqual(list.next()?.offset, 128)
    }

    func testAnAnswerCountsOnce() throws {
        var list = ClientMemberList()
        let request = try XCTUnwrap(list.next())
        list.receive(members(1 ... 64), for: request)
        list.receive(members(65 ... 128), for: request)
        XCTAssertEqual(ids(list), Array(1 ... 64))
        XCTAssertEqual(list.next()?.offset, 64)
    }

    func testAPageFromBeforeARemovalIsAskedForAgain() throws {
        var list = try loaded(members(1 ... 64))
        let old = try XCTUnwrap(list.next())
        list.remove(SamplePeers.id(7))
        list.receive(members(66 ... 129), for: old)
        XCTAssertEqual(ids(list), Array(1 ... 6) + Array(8 ... 64))
        let new = try XCTUnwrap(list.next())
        XCTAssertEqual(new.offset, 63)
        list.receive(members(66 ... 129), for: old)
        list.receive(members(65 ... 128), for: new)
        XCTAssertEqual(ids(list), Array(1 ... 6) + Array(8 ... 128))
    }

    func testAPageFromBeforeAnAdditionIsAskedForAgain() throws {
        var list = try loaded(members(2 ... 65))
        let old = try XCTUnwrap(list.next())
        list.add(member(1))
        list.receive(members(66 ... 129), for: old)
        XCTAssertEqual(ids(list), Array(1 ... 65))
        let new = try XCTUnwrap(list.next())
        XCTAssertEqual(new.offset, 65)
        list.receive(nil, for: old)
        list.add(member(12, admin: true))
        list.receive(members(66 ... 129), for: new)
        XCTAssertEqual(ids(list), Array(1 ... 129))
        XCTAssertEqual(list.members[11].roleName, "admin")
        XCTAssertEqual(list.next()?.offset, 129)
    }

    func testANewMemberComesToTheTopOnce() throws {
        var list = try loaded(members(10 ... 73))
        list.add(member(1))
        list.add(member(12, admin: true))
        XCTAssertEqual(ids(list), [1] + Array(10 ... 73))
        XCTAssertEqual(list.members[3].roleName, "admin")
        XCTAssertEqual(list.next()?.offset, 65)
    }

    func testARemovedMemberDoesNotHideTheNextOne() throws {
        var list = try loaded(members(1 ... 64))
        list.remove(SamplePeers.id(7))
        list.remove(SamplePeers.id(900))
        XCTAssertEqual(ids(list), Array(1 ... 6) + Array(8 ... 64))
        XCTAssertEqual(list.next()?.offset, 63)
    }

    func testARefusedListEndsAndKeepsWhatIsThere() throws {
        var list = try loaded(members(1 ... 64))
        list.receive(nil, for: try XCTUnwrap(list.next()))
        XCTAssertEqual(list.members.count, 64)
        XCTAssertNil(list.next())
    }

    func testAWholeListReplacesTheOldOne() throws {
        var list = try loaded(members(1 ... 3))
        list.replace(members(2 ... 5) + members(2 ... 3))
        XCTAssertEqual(ids(list), Array(2 ... 5))
        XCTAssertNil(list.next())
        list.update(member(4, admin: true))
        list.update(member(9, admin: true))
        XCTAssertEqual(list.members.map(\.roleName), ["member", "member", "admin", "member"])
    }
}
