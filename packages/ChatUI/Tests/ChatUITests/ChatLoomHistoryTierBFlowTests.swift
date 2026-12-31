import XCTest
import Foundation
import ChatHistoryModel
import TelegramCore
import ChatCore
import ColorPalette
import LoomCore
import HostedRows
import TelegramTheme
import ThemeSettings
import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
@testable import ChatUI
import LoomCompiler

final class ChatLoomHistoryTierBFlowTests: XCTestCase {
    fileprivate static func rows(heights: [CGFloat], offset: CGFloat, viewport: CGFloat = 400, listTop: CGFloat = 0) -> ChatLoomHistoryRows {
        var offsets: [CGFloat] = [], y: CGFloat = 0
        for height in heights { offsets.append(y); y += height }
        return ChatLoomHistoryRows(offsets: offsets, heights: heights, listTop: listTop, scrollOffset: offset, viewportHeight: viewport, maxScrollOffset: max(0, listTop + y - viewport))
    }

    func testEdgeInsertionAcrossCollectionLimitPublishesFullSnapshot() throws {
        var source = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { source.deleteLastPathComponent() }
        source.appendPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
        let runtime = LoomRustSession(document: try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram)), trust: .app)
        let row: (Int) -> Value = { .record(LoomRecord(["k": .int($0), "h": .double(40)])) }
        let original = (0 ..< (VM.collectionLimit - 1)).map(row)
        let inserted = [row(-2), row(-1)]
        runtime.set("rows", .list(original))
        _ = runtime.flush()

        let atLimit = [inserted[1]] + original
        ChatLoomHistoryList.publishRows(atLimit, to: runtime, updates: [.insert(at: 0, record: inserted[1])])
        XCTAssertEqual(runtime.value(of: "rows"), .list(atLimit))

        runtime.set("rows", .list(original))
        _ = runtime.flush()
        let expected = inserted + original
        ChatLoomHistoryList.publishRows(expected, to: runtime, updates: [.insert(at: 0, record: inserted[0]), .insert(at: 1, record: inserted[1])])
        XCTAssertEqual(runtime.value(of: "rows"), .list(expected))
        _ = runtime.flush()
        XCTAssertEqual(runtime.lazyForEaches.first?.rowCount, expected.count)
    }

    func testRefusedOrIncompleteEditPublishesTheWholeList() throws {
        let row: (Int) -> Value = { .record(LoomRecord(["k": .int($0), "h": .double(40)])) }
        let edits: [(rows: [Int], updates: [LoomListOp])] = [
            ([1, 2], [.remove(key: .int(9), at: 9)]),
            ([1, 2, 4], [.update(key: .int(3), record: row(4), at: 2), .insert(at: 3, record: row(5))]),
        ]
        for (keys, updates) in edits {
            let runtime = LoomRustSession(document: try LoomCompiler.compile("state rows = []\nList { for row in rows key row.k { Text(str(row.k)) } }"), trust: .app)
            runtime.set("rows", .list([1, 2, 3].map(row)))
            _ = runtime.flush()
            let rows = keys.map(row)
            ChatLoomHistoryList.publishRows(rows, to: runtime, updates: updates)
            XCTAssertEqual(runtime.value(of: "rows"), .list(rows))
        }
    }

    func testNewestRangeAndReportedYOverscroll() {
        let uniform = Array(repeating: CGFloat(100), count: 10)
        XCTAssertEqual(Self.rows(heights: uniform, offset: 600).newestRange(intersecting: 0 ... 400), NSMakeRange(0, 4))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 250).newestRange(intersecting: 0 ... 400), NSMakeRange(3, 5))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 200).newestRange(intersecting: 120 ... 400), NSMakeRange(4, 3))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 200).newestRange(intersecting: -1 ... 401), NSMakeRange(3, 6))
        XCTAssertEqual(Self.rows(heights: uniform, offset: 300).newestRange(intersecting: 0 ... 400), NSMakeRange(3, 4))

        let os = ChatLoomHistoryModel.reportedY(distance: 0, minimum: -50, current: -55)
        XCTAssertEqual(os, -55)
        let scrolled = ChatLoomHistoryModel.reportedY(distance: 30, minimum: -50, current: os)
        XCTAssertEqual(scrolled, -20)
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 0, minimum: -50, current: scrolled), -50)
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 250, minimum: -50, current: 200), 200)
    }
}
