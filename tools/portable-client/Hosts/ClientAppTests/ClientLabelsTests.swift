@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLabelsTests: XCTestCase {
    private func labels(_ locale: String = "en_US") throws -> ClientLabels {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        return ClientLabels(try Environment(strings), account: SamplePeers.id(1), locale: Locale(identifier: locale))
    }

    func testCountsOfMembersHaveSeparators() throws {
        let sample = try SampleApp(self), postbox = sample.account.postbox
        func status(_ members: Int, _ labels: ClientLabels) throws -> String {
            let group = SamplePeers.group(9, members: members)
            let view = postbox.transaction { transaction in transaction.updatePeersInternal([group]) { $1 } } |> mapToSignal { postbox.peerView(id: group.id) }
            return labels.status(try XCTUnwrap(first(view)))
        }
        let english = try labels()
        XCTAssertEqual(try [6, 12_345, 1_234_567].map { try status($0, english) }, ["6 members", "12,345 members", "1,234,567 members"])
        XCTAssertEqual(try status(12_345, labels("de_DE")), "12.345 members")
    }

    func testAChannelIsNotCreatedAsAGroup() throws {
        let labels = try labels(), channel = SamplePeers.channel(8), action = TelegramMediaActionType.groupCreated(title: "Layouts")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: channel, by: channel)), "Channel created")
        XCTAssertEqual(labels.service(SamplePeers.service(action, in: SamplePeers.group(9, members: 2), by: SamplePeers.user(2, "Ada"))), "Ada created the group \"Layouts\"")
    }

    func testMessagesOfOneDayHaveOneDateInTheChatList() throws {
        let labels = try labels(), calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func dates(_ days: Int) throws -> [String] {
            let start = try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: today)), end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
            return [start.addingTimeInterval(1), end.addingTimeInterval(-1)].map { labels.brief(Int32($0.timeIntervalSince1970)) }
        }
        for days in 1 ... 8 {
            let dates = try dates(days)
            XCTAssertEqual(dates[0], dates[1], "\(days) days ago")
            XCTAssertEqual(dates[0].contains("."), days > 6, "\(days) days ago: \(dates[0])")
        }
    }
}
