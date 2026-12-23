@testable import ClientApp
import Foundation
import Postbox
import TelegramCore
import XCTest

final class ClientSearchQueryTests: XCTestCase {
    private let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
    private let person = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))! }

    private func general(_ tags: MessageTags?, _ scope: TelegramSearchPeersScope = .everywhere, _ first: Int32? = nil, _ last: Int32? = nil) -> SearchMessagesLocation {
        .general(scope: scope, groupId: nil, tags: tags, minDate: first, maxDate: last, folderId: nil, communityId: nil)
    }

    func testEveryTabAsksForItsOwnTag() {
        let expected: [(ClientSearchTab, MessageTags?)] = [(.chats, nil), (.photos, .photo), (.videos, .video), (.links, .webPage), (.music, .music), (.voice, .voiceOrInstantVideo), (.gifs, .gif), (.files, .file)]
        XCTAssertEqual(expected.map(\.0), ClientSearchTab.allCases)
        for (tab, tags) in expected {
            var query = ClientSearchQuery()
            query.tab = tab
            XCTAssertEqual(query.location, general(tags), "\(tab)")
            query.limit(to: group, sender: person)
            XCTAssertEqual(query.location, .peer(peerId: group, fromId: person, tags: tags, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), "\(tab)")
        }
    }

    func testSourceIsTheScopeUntilAChatIsChosen() {
        var query = ClientSearchQuery()
        for (source, scope) in [("allChats", .everywhere), ("privateChats", .privateChats), ("groupChats", .groups), ("channels", .channels)] as [(String, TelegramSearchPeersScope)] {
            query.source = source
            XCTAssertEqual(query.location, general(nil, scope))
        }
        query.limit(to: group)
        XCTAssertEqual(query.location, .peer(peerId: group, fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil))
    }

    func testDaysCoverTheWholeLocalDay() {
        let dates = ClientSearchDates(day: day(2026, 3, 29, 15), calendar: calendar)
        XCTAssertEqual(dates.first, Int32(day(2026, 3, 29).timeIntervalSince1970))
        XCTAssertEqual(dates.end(calendar: calendar), Int32(day(2026, 3, 30).timeIntervalSince1970) - 1)
        XCTAssertEqual(dates.end(calendar: calendar)! - dates.first!, 23 * 3600 - 1)
        XCTAssertTrue(dates.isOneDay)
    }

    func testAnEndBeforeTheOtherReplacesIt() {
        let early = Int32(day(2026, 5, 1).timeIntervalSince1970), late = Int32(day(2026, 5, 9).timeIntervalSince1970)
        var dates = ClientSearchDates()
        dates.start(early)
        dates.end(late)
        XCTAssertEqual([dates.first, dates.last], [early, late])
        dates.start(late + 86_400)
        XCTAssertEqual([dates.first, dates.last], [late + 86_400, nil])
        dates.end(early)
        XCTAssertEqual([dates.first, dates.last], [nil, early])
        dates.end(nil)
        XCTAssertTrue(dates.isEmpty)
    }

    func testClearingFiltersRestoresTheParameters() {
        var query = ClientSearchQuery()
        query.text = "note"
        query.tab = .links
        let plain = query
        query.dates = ClientSearchDates(day: day(2026, 5, 1))
        XCTAssertEqual(query.location, general(.webPage, .everywhere, query.dates.first, query.dates.end()))
        query.limit(to: group, sender: person)
        XCTAssertFalse(query.accepts(author: group))
        XCTAssertTrue(query.accepts(author: person))
        query.limit(to: group)
        XCTAssertTrue(query.accepts(author: group))
        query.limit(to: nil, sender: person)
        XCTAssertNil(query.sender)
        query.dates = ClientSearchDates()
        XCTAssertEqual(query, plain)
        XCTAssertEqual(query.location, plain.location)
    }

    func testOnlyAPlainTextQueryFindsChatsAndOnlyAnEmptyOneShowsRecents() {
        var query = ClientSearchQuery()
        XCTAssertFalse(query.isActive)
        query.text = "mira"
        XCTAssertTrue(query.isActive && query.findsPeers)
        query.dates = ClientSearchDates(day: Date())
        XCTAssertTrue(query.isActive && !query.findsPeers)
        query = ClientSearchQuery()
        query.tab = .files
        XCTAssertTrue(query.isActive && !query.findsPeers)
        query = ClientSearchQuery()
        query.limit(to: person, sender: person)
        XCTAssertTrue(query.isActive && !query.findsPeers)
    }

    func testRetypingIsTheOnlyChangeThatKeepsRows() {
        var old = ClientSearchQuery(), new = old
        new.text = "a"
        XCTAssertTrue(new.isRetyped(from: old))
        old = new
        new.tab = .music
        XCTAssertFalse(new.isRetyped(from: old))
        new = old
        new.source = "channels"
        XCTAssertFalse(new.isRetyped(from: old))
        new = old
        new.limit(to: group)
        XCTAssertFalse(new.isRetyped(from: old))
    }
}
