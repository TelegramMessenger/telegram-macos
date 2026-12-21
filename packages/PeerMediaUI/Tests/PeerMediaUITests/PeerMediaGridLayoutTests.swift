import XCTest
import Cocoa
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import Postbox
import TelegramCore
import ChatHistoryModel
import ChatModeTypes
@testable import PeerMediaUI

final class PeerMediaGridLayoutTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
    private let day: Int32 = 24 * 60 * 60

    private func message(id: Int32, timestamp: Int32, namespace: Int32 = Namespaces.Message.Cloud) -> Message {
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: self.peerId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [], tags: [.photoOrVideo], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func history(monthSizes: [Int], albumEvery: Int = 7) -> [Message] {
        var result: [Message] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        var components = DateComponents()
        components.year = 2025
        components.month = 1
        components.day = 1
        var id: Int32 = 1
        for (monthIndex, size) in monthSizes.enumerated() {
            components.month = 1 + monthIndex
            let start = Int32(calendar.date(from: components)!.timeIntervalSince1970)
            let span = 25 * self.day
            var timestamp = start + 3600
            for index in 0 ..< size {
                result.append(self.message(id: id, timestamp: timestamp))
                id += 1
                if index % albumEvery != albumEvery - 1 {
                    timestamp += max(1, span / Int32(max(1, size)))
                }
            }
        }
        return result
    }

    private func window(_ history: [Message], lower: Int, upper: Int) -> (messages: [Message], bounds: PeerMediaGridBounds) {
        let lower = max(0, lower)
        let upper = min(history.count, upper)
        let messages = Array(history[lower ..< upper].reversed())
        let bounds = PeerMediaGridBounds(laterIndex: upper < history.count ? MessageIndex(history[upper]) : nil, earlierIndex: lower > 0 ? MessageIndex(history[lower - 1]) : nil, holeLater: false, holeEarlier: false)
        return (messages, bounds)
    }

    private func layout(_ window: (messages: [Message], bounds: PeerMediaGridBounds), perRow: Int, hint: PeerMediaGridHint?) -> [PeerMediaMonthEntry] {
        return peerMediaMonthEntries(messages: window.messages, perRowCount: perRow, timeDifference: 0, bounds: window.bounds, hint: hint)
    }

    private func recordedHint(_ entries: [PeerMediaMonthEntry], perRowCount: Int) -> PeerMediaGridHint {
        var hint = PeerMediaGridHint()
        hint.record(entries, perRowCount: perRowCount)
        return hint
    }

    private func rows(_ entries: [PeerMediaMonthEntry]) -> [[MessageId]] {
        return entries.compactMap { entry in
            if case let .line(_, _, items, _) = entry {
                return items.map { $0.id }
            }
            return nil
        }
    }

    private func months(_ entries: [PeerMediaMonthEntry]) -> [[[MessageId]]] {
        var result: [[[MessageId]]] = [[]]
        for entry in entries {
            switch entry {
            case .date:
                result.append([])
            case let .line(_, _, items, _):
                result[result.count - 1].append(items.map { $0.id })
            }
        }
        return result.filter { !$0.isEmpty }
    }

    private func assertStrictlyOrdered(_ entries: [PeerMediaMonthEntry], file: StaticString = #filePath, line: UInt = #line) {
        for index in 1 ..< max(1, entries.count) {
            XCTAssertTrue(entries[index - 1] < entries[index], "entry \(index - 1) does not precede entry \(index)", file: file, line: line)
            XCTAssertFalse(entries[index] < entries[index - 1], "entry \(index) precedes entry \(index - 1)", file: file, line: line)
        }
        XCTAssertEqual(Set(entries.map { $0.stableId }).count, entries.count, "duplicate stable ids", file: file, line: line)
    }

    private func apply(_ left: [PeerMediaMonthEntry], _ right: [PeerMediaMonthEntry]) -> (result: [PeerMediaMonthEntry], deleted: [Int], inserted: [Int]) {
        let changes = LoomListMerge.mergeKeyed(left: left, right: right, id: \.stableId, isEqual: ==)
        var result = left
        for index in changes.removed.reversed() { result.remove(at: index) }
        for (index, entry, _) in changes.inserted {
            result.insert(entry, at: index)
        }
        for (index, entry, _) in changes.updated {
            result[index] = entry
        }
        return (result, changes.removed, changes.inserted.map(\.newIndex))
    }

    func testPhotoGridKeepsVisibleTilesWhileTheNextHistoryPageIsLoading() throws {
        func page(_ messages: [Message], loading: Bool) -> MessageHistoryView {
            let entries = messages.map {
                MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            }
            return MessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: loading, holeLater: loading, isLoading: loading)
        }
        let messages = history(monthSizes: [72])
        let current = page(messages, loading: false)
        let waiting = page([], loading: true)
        let empty = page([], loading: false)
        let next = page(Array(messages.prefix(12)), loading: true)
        XCTAssertNil(PeerMediaPhotosHistory.historyMessages(waiting, replacing: current))
        XCTAssertNil(PeerMediaPhotosHistory.historyMessages(nil, replacing: current))
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(waiting, replacing: nil)).isEmpty)
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(nil, replacing: nil)).isEmpty)
        XCTAssertTrue(try XCTUnwrap(PeerMediaPhotosHistory.historyMessages(empty, replacing: current)).isEmpty)
        XCTAssertEqual(PeerMediaPhotosHistory.historyMessages(next, replacing: current)?.map(\.id), messages.prefix(12).map(\.id))
    }

    func testPhotoSelectionPublishesOnlyPageKeysForMatchingMessageIds() {
        typealias Cached = PeerMediaPhotosHistory.Cached
        let messages = history(monthSizes: [12])
        let items = messages.enumerated().map { index, message in
            Cached(message: message, record: .init(["id": .string("photo\(index)")]), images: index != 1 ? ["photo\(index)"] : [])
        }
        let cache = Dictionary(uniqueKeysWithValues: items.map { ($0.message.id, $0) })
        let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.message) })
        let otherNamespace = message(id: messages[0].id.id, timestamp: messages[0].timestamp, namespace: Namespaces.Message.Local)
        let outside = message(id: 50, timestamp: messages[0].timestamp)
        let missing = [otherNamespace.id, outside.id]
        for indices in [[], [1], [0, 7], Array(3 ..< 10), Array(messages.indices)] {
            let selection = Set(missing + indices.map { messages[$0].id })
            let result = Cached.selected(selection, cache: cache, indexed: indexed)
            XCTAssertEqual(result.count, indices.count)
            for index in indices {
                XCTAssertEqual(result["photo\(index)"], .bool(true))
            }
        }
        XCTAssertEqual(Cached.selected([], cache: cache, indexed: indexed).count, 0)
        XCTAssertEqual(Cached.selected([messages[0].id], cache: [:], indexed: [:]).count, 0)
    }

    func testGridRemovesOnlyMissingOrHiddenThumbnailsOnRefresh() {
        typealias Cached = PeerMediaPhotosHistory.Cached
        let messages = history(monthSizes: [5])
        func item(_ index: Int, thumbnail: Bool) -> Cached {
            Cached(message: messages[index], record: .init(["id": .string("photo\(index)")]), images: thumbnail ? ["photo\(index)"] : [])
        }
        let previous = [item(0, thumbnail: true), item(1, thumbnail: true), item(2, thumbnail: true), item(3, thumbnail: false)]
        let refreshed = [item(2, thumbnail: true), item(1, thumbnail: false), item(4, thumbnail: true)]
        let before = Dictionary(uniqueKeysWithValues: previous.map { ($0.message.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: refreshed.map { ($0.message.id, $0) })
        XCTAssertEqual(Cached.removedThumbnails(from: before, to: after).sorted(), ["photo0", "photo1"])
        XCTAssertTrue(Cached.removedThumbnails(from: after, to: after).isEmpty)
        XCTAssertTrue(Cached.removedThumbnails(from: [:], to: before).isEmpty)
        XCTAssertEqual(Cached.removedThumbnails(from: after, to: [:]).sorted(), ["photo2", "photo4"])
    }

    func testPhotoDragSelectionUsesTheCurrentPageAndSkipsRowGaps() throws {
        let history = history(monthSizes: [7, 17, 13])
        var hint = PeerMediaGridHint()
        var gaps = 0
        for columns in [5, 3, 7, 1] {
            for upper in [history.count, 32, 22, 19, 32, history.count] {
                let page = window(history, lower: upper - 20, upper: upper)
                let entries = layout(page, perRow: columns, hint: hint)
                hint.record(entries, perRowCount: columns)
                var start = 0
                for entry in entries {
                    guard case let .line(_, _, items, gap) = entry else { continue }
                    let line = PeerMediaPhotosHistory.Line(id: "row", range: start ..< start + items.count, gap: gap)
                    for column in -1 ... columns {
                        if items.indices.contains(column - gap) {
                            let index = try XCTUnwrap(line.messageIndex(at: column))
                            XCTAssertTrue(page.messages[index] === items[column - gap])
                        } else {
                            XCTAssertNil(line.messageIndex(at: column))
                        }
                    }
                    gaps += gap
                    start = line.range.upperBound
                }
                XCTAssertEqual(start, page.messages.count)
            }
        }
        XCTAssertGreaterThan(gaps, 0)
    }

    func testOnlyPresentationUpdatesCanReuseUnchangedPhotoRows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let snapshot = PeerMediaPhotosHistory.PublishedRows(columns: 5, timeDifference: 60, calendar: calendar, rows: [.string("first")])
        XCTAssertEqual(snapshot.reusable(for: .presentation, columns: 5, timeDifference: 60, calendar: calendar), [.string("first")])
        XCTAssertNil(snapshot.reusable(for: .history, columns: 5, timeDifference: 60, calendar: calendar))
        XCTAssertNil(snapshot.reusable(for: .permissions, columns: 5, timeDifference: 60, calendar: calendar))
        XCTAssertNil(snapshot.reusable(for: .presentation, columns: 4, timeDifference: 60, calendar: calendar))
        XCTAssertNil(snapshot.reusable(for: .presentation, columns: 5, timeDifference: 0, calendar: calendar))
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        XCTAssertNil(snapshot.reusable(for: .presentation, columns: 5, timeDifference: 60, calendar: calendar))
    }

    func testPhotoRowIdentityFollowsFirstTileAcrossPagingAndResize() throws {
        var history = history(monthSizes: [7, 17, 13])
        let original = history[16]
        history.insert(message(id: original.id.id, timestamp: original.timestamp, namespace: 0x0010_0001), at: 16)
        var hint = PeerMediaGridHint()
        var sawGap = false
        var sawExpanded = false
        for columns in [6, 3, 1, 7] {
            for upper in [history.count, 32, 22, 19, 32, history.count] {
                let page = window(history, lower: upper - 20, upper: upper)
                let entries = layout(page, perRow: columns, hint: hint)
                hint.record(entries, perRowCount: columns)
                for entry in entries {
                    guard case let .line(_, stableId, items, gap) = entry else { continue }
                    let first = try XCTUnwrap(items.first)
                    XCTAssertEqual(stableId, MessageIndex(first))
                    sawGap = sawGap || gap > 0
                    sawExpanded = sawExpanded || first.id.namespace == 0x0010_0001
                }
            }
        }
        XCTAssertTrue(sawGap)
        XCTAssertTrue(sawExpanded)
    }

    func testDisplayOrderOfExpandedMedia() {
        let original = MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 10), timestamp: 100)
        let expanded = MessageIndex(id: MessageId(peerId: self.peerId, namespace: 0x0010_0001, id: 10), timestamp: 100)
        let expandedSecond = MessageIndex(id: MessageId(peerId: self.peerId, namespace: 0x0010_0002, id: 10), timestamp: 100)
        let older = MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 9), timestamp: 100)
        let newer = MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: 11), timestamp: 101)
        let ordered = [newer, original, expanded, expandedSecond, older]
        for i in 0 ..< ordered.count {
            for j in 0 ..< ordered.count {
                XCTAssertEqual(sharedMediaDisplayPrecedes(ordered[i], ordered[j]), i < j, "\(i) vs \(j)")
            }
        }
    }

    func testEntriesFollowExpandedMediaOrder() {
        var messages: [Message] = []
        messages.append(self.message(id: 30, timestamp: 1_000_300))
        messages.append(self.message(id: 20, timestamp: 1_000_200))
        for index in 1 ... 5 {
            messages.append(self.message(id: 20, timestamp: 1_000_200, namespace: 0x0010_0000 + Int32(index)))
        }
        messages.append(self.message(id: 10, timestamp: 1_000_100))
        let entries = peerMediaMonthEntries(messages: messages, perRowCount: 3, timeDifference: 0, bounds: .complete, hint: nil)
        XCTAssertEqual(self.rows(entries).flatMap { $0 }, messages.map { $0.id })
        self.assertStrictlyOrdered(entries)
    }

    func testTopOfHistoryIsStartAligned() {
        let history = self.history(monthSizes: [5, 23, 1, 40, 12])
        for perRow in [3, 4, 6, 7] {
            let entries = self.layout(self.window(history, lower: 0, upper: history.count), perRow: perRow, hint: nil)
            self.assertStrictlyOrdered(entries)
            XCTAssertEqual(self.rows(entries).flatMap { $0 }, history.reversed().map { $0.id })
            for month in self.months(entries) {
                for row in month.dropLast() {
                    XCTAssertEqual(row.count, perRow)
                }
                XCTAssertLessThanOrEqual(month.last?.count ?? 0, perRow)
            }
        }
    }

    func testPartialNewestMonthKeepsGapAndDateRowsAcrossTimeOffset() {
        let history = self.history(monthSizes: [1, 4, 5])
        let messages = history.reversed().map {
            self.message(id: $0.id.id, timestamp: $0.timestamp - self.day)
        }
        let bounds = PeerMediaGridBounds(laterIndex: nil, earlierIndex: nil, holeLater: true, holeEarlier: true)
        let entries = peerMediaMonthEntries(messages: messages, perRowCount: 3, timeDifference: -self.day, bounds: bounds, hint: nil)
        XCTAssertEqual(self.rows(entries).map { $0.map(\.id) }, [[10, 9], [8, 7, 6], [5, 4, 3], [2], [1]])
        XCTAssertEqual(self.columns(entries)[messages[0].id], 1)
        XCTAssertEqual(self.columns(entries)[messages[5].id], 0)
        XCTAssertEqual(self.columns(entries)[messages[9].id], 0)
        let headers = entries.compactMap { entry -> Int64? in
            guard case let .date(index) = entry else { return nil }
            return Int64(index.timestamp)
        }
        XCTAssertEqual(headers, [mediaDateId(for: history[4].timestamp), mediaDateId(for: history[0].timestamp)])
        self.assertStrictlyOrdered(entries)
    }

    func testGridMonthAndHistoryBoundsAtTimestampLimits() {
        let newest = self.message(id: 3, timestamp: .max)
        let middle = self.message(id: 2, timestamp: 1_740_000_000)
        let oldest = self.message(id: 1, timestamp: .min)
        let bounds = PeerMediaGridBounds(laterIndex: MessageIndex(newest), earlierIndex: MessageIndex(oldest), holeLater: false, holeEarlier: false)
        for offset: Int32 in [0, -60, 60] {
            let entries = peerMediaMonthEntries(messages: [newest, middle, oldest], perRowCount: 4, timeDifference: offset, bounds: .complete, hint: nil)
            XCTAssertEqual(self.rows(entries), [[newest.id], [middle.id], [oldest.id]])
            XCTAssertEqual(entries.first?.index.timestamp, Int32(clamping: mediaDateId(for: .max)))
            XCTAssertEqual(entries.last?.index.timestamp, Int32(clamping: mediaDateId(for: .min)))
            self.assertStrictlyOrdered(entries)

            let page = peerMediaMonthEntries(messages: [middle], perRowCount: 4, timeDifference: offset, bounds: bounds, hint: nil)
            XCTAssertEqual(self.columns(page)[middle.id], 0)
        }
    }

    func testMonthGroupingChecksInteriorTimestampsOutsideTheRowBounds() {
        let history = self.history(monthSizes: [1, 8, 1])
        let messages = [8, 7, 0, 6, 9, 5, 4, 3, 2, 1].map { history[$0] }
        let expected = [[8, 7], [0], [6], [9], [5, 4, 3, 2, 1]].map { indices in
            indices.map { history[$0].id }
        }
        for columns in [1, 3, 6, 10, Int.max] {
            let entries = peerMediaMonthEntries(messages: messages, perRowCount: columns, timeDifference: 0, bounds: .complete, hint: nil)
            XCTAssertEqual(self.months(entries).map { $0.flatMap { $0 } }, expected)
        }
    }

    func testMonthHeadersSeparateMonths() {
        let history = self.history(monthSizes: [4, 9, 2])
        let entries = self.layout(self.window(history, lower: 0, upper: history.count), perRow: 4, hint: nil)
        var headers = 0
        var lineMonth: Int64?
        for entry in entries {
            switch entry {
            case .date:
                headers += 1
                lineMonth = nil
            case let .line(_, _, items, _):
                let months = Set(items.map { mediaDateId(for: $0.timestamp) })
                XCTAssertEqual(months.count, 1)
                if let lineMonth {
                    XCTAssertEqual(lineMonth, months.first)
                }
                lineMonth = months.first
            }
        }
        XCTAssertEqual(headers, 2)
    }

    private func slide(history: [Message], perRow: Int, size: Int, steps: [Int], start: Int, file: StaticString = #filePath, line: UInt = #line) {
        var upper = start
        var previousWindow = self.window(history, lower: upper - size, upper: upper)
        var previous = self.layout(previousWindow, perRow: perRow, hint: nil)
        var hint = self.recordedHint(previous, perRowCount: perRow)
        for step in steps {
            upper = min(history.count, max(size / 2, upper + step))
            let currentWindow = self.window(history, lower: upper - size, upper: upper)
            let current = self.layout(currentWindow, perRow: perRow, hint: hint)
            self.assertStrictlyOrdered(current, file: file, line: line)
            XCTAssertEqual(self.rows(current).flatMap { $0 }, currentWindow.messages.map { $0.id }, file: file, line: line)

            let applied = self.apply(previous, current)
            XCTAssertEqual(applied.result.map { $0.stableId }, current.map { $0.stableId }, "diff does not reproduce the new list", file: file, line: line)

            let previousRows = Dictionary(self.rows(previous).map { ($0[0], $0) }, uniquingKeysWith: { lhs, _ in lhs })
            let currentRows = Dictionary(self.rows(current).map { ($0[0], $0) }, uniquingKeysWith: { lhs, _ in lhs })
            let kept = Set(previousRows.filter { currentRows[$0.key] == $0.value }.map { $0.key })
            let deletedKept = applied.deleted.filter { index in
                if case let .line(_, _, items, _) = previous[index] {
                    return kept.contains(items[0].id)
                }
                return false
            }
            XCTAssertTrue(deletedKept.isEmpty, "\(deletedKept.count) unchanged rows were deleted and reinserted (step \(step))", file: file, line: line)

            let shared = Set(previousWindow.messages.map { $0.id }).intersection(currentWindow.messages.map { $0.id })
            let previousMonths = self.months(previous)
            let currentMonths = self.months(current)
            func rowOf(_ months: [[[MessageId]]]) -> [MessageId: [MessageId]] {
                var result: [MessageId: [MessageId]] = [:]
                for (monthIndex, month) in months.enumerated() {
                    for (rowIndex, row) in month.enumerated() {
                        let isEdge = (monthIndex == 0 && rowIndex == 0) || (monthIndex == months.count - 1 && rowIndex == month.count - 1)
                        if isEdge {
                            continue
                        }
                        for id in row {
                            result[id] = row
                        }
                    }
                }
                return result
            }
            let previousRowOf = rowOf(previousMonths)
            let currentRowOf = rowOf(currentMonths)
            var moved = 0
            for id in shared {
                if let before = previousRowOf[id], let after = currentRowOf[id], before.count == perRow, after.count == perRow, before != after {
                    moved += 1
                }
            }
            XCTAssertEqual(moved, 0, "\(moved) messages changed rows inside full rows (step \(step))", file: file, line: line)

            previous = current
            previousWindow = currentWindow
            hint.record(current, perRowCount: perRow)
        }
    }

    func testScrollingDownAndUpKeepsRows() {
        let history = self.history(monthSizes: [120, 480, 75, 610, 33, 260])
        for perRow in [4, 6, 7] {
            let steps = Array(repeating: -137, count: 12) + Array(repeating: 211, count: 12)
            self.slide(history: history, perRow: perRow, size: 400, steps: steps, start: history.count)
        }
    }

    func testSmallStepsKeepRows() {
        let history = self.history(monthSizes: [700, 90, 900])
        let steps = Array(repeating: -31, count: 40) + Array(repeating: 29, count: 40)
        self.slide(history: history, perRow: 6, size: 300, steps: steps, start: history.count)
    }

    func testReturningToTopRestoresStartAlignment() {
        let history = self.history(monthSizes: [50, 500])
        let perRow = 6
        let full = self.layout(self.window(history, lower: history.count - 300, upper: history.count), perRow: perRow, hint: nil)
        var hint = self.recordedHint(full, perRowCount: perRow)
        var upper = history.count
        for _ in 0 ..< 5 {
            upper -= 97
            hint.record(self.layout(self.window(history, lower: upper - 300, upper: upper), perRow: perRow, hint: hint), perRowCount: perRow)
        }
        let back = self.layout(self.window(history, lower: history.count - 300, upper: history.count), perRow: perRow, hint: hint)
        XCTAssertEqual(self.rows(back), self.rows(full))
    }

    func testLargeMonthKeepsRowsWhenScrolledBackIntoIt() {
        let history = self.history(monthSizes: [40, 900, 60])
        let perRow = 6
        let size = 300
        let canonical = self.layout(self.window(history, lower: 0, upper: history.count), perRow: perRow, hint: nil)
        let canonicalRows = Dictionary(self.rows(canonical).filter { $0.count == perRow }.map { ($0[0], $0) }, uniquingKeysWith: { lhs, _ in lhs })
        var upper = history.count
        var hint = self.recordedHint(self.layout(self.window(history, lower: upper - size, upper: upper), perRow: perRow, hint: nil), perRowCount: perRow)
        var path: [Int] = []
        for _ in 0 ..< 14 {
            path.append(-73)
        }
        for _ in 0 ..< 14 {
            path.append(61)
        }
        for step in path {
            upper = min(history.count, max(size, upper + step))
            let entries = self.layout(self.window(history, lower: upper - size, upper: upper), perRow: perRow, hint: hint)
            hint.record(entries, perRowCount: perRow)
            let months = self.months(entries)
            for (monthIndex, month) in months.enumerated() {
                for (rowIndex, row) in month.enumerated() where row.count == perRow {
                    let isEdge = (monthIndex == 0 && rowIndex == 0) || (monthIndex == months.count - 1 && rowIndex == month.count - 1)
                    if !isEdge {
                        XCTAssertEqual(canonicalRows[row[0]], row, "row starting at \(row[0].id) differs from the top-of-history layout")
                    }
                }
            }
        }
    }

    private func columns(_ entries: [PeerMediaMonthEntry]) -> [MessageId: Int] {
        var result: [MessageId: Int] = [:]
        for entry in entries {
            if case let .line(_, _, items, gap) = entry {
                for (index, message) in items.enumerated() {
                    result[message.id] = gap + index
                }
            }
        }
        return result
    }

    func testTopEdgeRowKeepsColumnsWhileLoadingAbove() {
        let history = self.history(monthSizes: [30, 400, 30])
        let perRow = 6
        let canonical = self.columns(self.layout(self.window(history, lower: 0, upper: history.count), perRow: perRow, hint: nil))
        var upper = history.count
        var hint = self.recordedHint(self.layout(self.window(history, lower: upper - 200, upper: upper), perRow: perRow, hint: nil), perRowCount: perRow)
        for _ in 0 ..< 6 {
            upper -= 41
            hint.record(self.layout(self.window(history, lower: upper - 200, upper: upper), perRow: perRow, hint: hint), perRowCount: perRow)
        }
        for extra in 1 ... 7 {
            let entries = self.layout(self.window(history, lower: upper - 200, upper: upper + extra), perRow: perRow, hint: hint)
            for (id, column) in self.columns(entries) {
                XCTAssertEqual(column, canonical[id], "message \(id.id) sits in column \(column) instead of \(canonical[id] ?? -1)")
            }
            if case let .line(_, _, items, gap)? = entries.first {
                XCTAssertEqual(gap + items.count <= perRow, true)
            }
        }
    }

    func testNewestMessageReflowsAtTop() {
        let history = self.history(monthSizes: [30])
        let perRow = 4
        let before = self.layout(self.window(history, lower: 0, upper: history.count - 1), perRow: perRow, hint: nil)
        let after = self.layout(self.window(history, lower: 0, upper: history.count), perRow: perRow, hint: self.recordedHint(before, perRowCount: perRow))
        let canonical = self.layout(self.window(history, lower: 0, upper: history.count), perRow: perRow, hint: nil)
        XCTAssertEqual(self.rows(after), self.rows(canonical))
        XCTAssertEqual(self.rows(after).first?.count, perRow)
    }

    func testTopReflowForgetsFormerRowStarts() {
        let history = self.history(monthSizes: [25])
        let previous = self.layout(self.window(history, lower: 0, upper: 24), perRow: 4, hint: nil)
        var hint = self.recordedHint(previous, perRowCount: 4)
        let current = self.layout(self.window(history, lower: 0, upper: 25), perRow: 4, hint: hint)
        hint.record(current, perRowCount: 4)
        XCTAssertEqual(hint.rowStarts.count, 7)

        let older = self.layout(self.window(history, lower: 4, upper: 24), perRow: 4, hint: hint)
        let canonical = self.columns(current)
        for (id, column) in self.columns(older) {
            XCTAssertEqual(column, canonical[id])
        }
        XCTAssertEqual(self.rows(older).first?.count, 3)
    }

    func testResizeIgnoresHint() {
        let history = self.history(monthSizes: [200])
        let window = self.window(history, lower: 20, upper: 150)
        let six = self.layout(window, perRow: 6, hint: nil)
        let four = self.layout(window, perRow: 4, hint: self.recordedHint(six, perRowCount: 6))
        XCTAssertEqual(four.count, self.layout(window, perRow: 4, hint: nil).count)
        XCTAssertEqual(self.rows(four), self.rows(self.layout(window, perRow: 4, hint: nil)))
    }
}
