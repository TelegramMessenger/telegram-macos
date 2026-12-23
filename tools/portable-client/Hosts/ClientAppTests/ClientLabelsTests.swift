@testable import ClientApp
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientLabelsTests: XCTestCase {
    private func labels() throws -> ClientLabels {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/Localizable.strings").standardized
        return ClientLabels(try Environment(strings), account: SamplePeers.id(1))
    }

    func testCountsOfMembersHaveSeparators() throws {
        let sample = try SampleApp(self), postbox = sample.account.postbox, labels = try labels()
        func status(_ members: Int) throws -> String {
            let group = SamplePeers.group(9, members: members)
            let view = postbox.transaction { transaction in transaction.updatePeersInternal([group]) { $1 } } |> mapToSignal { postbox.peerView(id: group.id) }
            return labels.status(try XCTUnwrap(first(view)))
        }
        XCTAssertEqual(try [6, 12_345, 1_234_567].map(status), ["6 members", "12,345 members", "1,234,567 members"])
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
