import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomCalendarDaysTests: XCTestCase {
    private func calendar(_ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func dayStart(_ timestamp: Int32, _ calendar: Calendar, _ offset: Double) -> Int {
        Int(calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(timestamp) - offset)).timeIntervalSince1970)
    }

    private func dayStarts(_ month: Int, _ calendar: Calendar) throws -> [Int] {
        let first = try XCTUnwrap(calendar.date(from: calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: TimeInterval(month)))))
        let days = try XCTUnwrap(calendar.range(of: .day, in: .month, for: first))
        return days.compactMap { calendar.date(bySetting: .day, value: $0, of: first) }.map { Int(calendar.startOfDay(for: $0).timeIntervalSince1970) }
    }

    func testDaysStayRightWhenTheZoneOrTheClockChanges() throws {
        let calendars = try ["Europe/Berlin", "America/Sao_Paulo", "Asia/Kolkata", "Pacific/Apia"].map(calendar)
        let clockChanges: [Int32] = [1_540_688_400, 1_541_300_400, 1_550_368_800, 1_585_443_600, 1_325_239_200]
        let timestamps = clockChanges.flatMap { change in stride(from: change - 100_000, through: change + 100_000, by: 9_973) }
        var days = LoomCalendarDays()
        for calendar in calendars + calendars.reversed() {
            for offset in [0, -7, 5_400] as [Double] {
                days.use(calendar, offset: offset)
                for _ in 0..<2 {
                    for timestamp in timestamps {
                        XCTAssertEqual(days.start(of: timestamp), dayStart(timestamp, calendar, offset), "\(calendar.timeZone.identifier) \(offset) \(timestamp)")
                    }
                }
            }
        }
    }

    func testMonthsStayRightWhenTheZoneChanges() throws {
        let calendars = try ["Europe/Berlin", "America/Sao_Paulo", "Asia/Kolkata", "Pacific/Apia"].map(calendar)
        for month in [1_325_239_200, 1_541_300_400, 1_550_368_800, 1_582_934_400] {
            var days = LoomCalendarMonth(month)
            for calendar in calendars + calendars.reversed() {
                let expected = try dayStarts(month, calendar)
                XCTAssertEqual(days.dayStarts(in: calendar), expected)
                XCTAssertEqual(days.dayStarts(in: calendar), expected)
            }
        }
    }

    func testADayHidesThePictureThatTheChatCovers() throws {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [.init(dimensions: .init(width: 40, height: 40), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let days = [1, 2].map { (id: Int32) in
            (start: Int(id), message: Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [photo], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]))
        }
        let images = try XCTUnwrap(LoomAppDataAccountBackend.calendarPreviews(days, accountPeerId: peerId) { $0.id.id == 2 }.native as? LoomAppDataImages)
        XCTAssertEqual(images.items.keys.map { $0.split(separator: ":")[1] }, ["1"])
        XCTAssertEqual(images.secretItems.keys.map { $0.split(separator: ":")[1] }, ["2"])
    }
}
