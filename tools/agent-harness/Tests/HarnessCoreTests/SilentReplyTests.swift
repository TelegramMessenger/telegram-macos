import XCTest
@testable import HarnessCore

final class SilentReplyTests: XCTestCase {
    private func stream(_ deltas: [String]) -> String {
        var shown = ""
        let filter = SilentReplyFilter { shown += $0 }
        deltas.forEach(filter.feed)
        return shown
    }

    func testSilentReplyShowsNothing() {
        XCTAssertEqual(stream(["NO", "_RE", "PLY"]), "")
        XCTAssertEqual(stream([" \n", "NO_REPLY", "\n"]), "")
        XCTAssertTrue(SilentReplyFilter.isSilent(" NO_REPLY. "))
        XCTAssertTrue(SilentReplyFilter.isSilent("`NO_REPLY`"))
        XCTAssertTrue(SilentReplyFilter.isSilent(""))
    }

    func testNormalRepliesPassThrough() {
        XCTAssertEqual(stream(["N", "ot now", ", later"]), "Not now, later")
        XCTAssertEqual(stream(["NO_REPLY", " needed, here it is"]), "NO_REPLY needed, here it is")
        XCTAssertEqual(stream(["Hello"]), "Hello")
        XCTAssertFalse(SilentReplyFilter.isSilent("NO_REPLY needed"))
    }
}

final class ProgressEventTests: XCTestCase {
    func testToolProgressFramesBecomeProgressEvents() {
        let reply = SSEReply()
        var deltas: [String] = []
        var progress: [[String: Any]] = []
        let stream = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\nevent: hermes.tool.progress\ndata: {\"tool\":\"web_search\",\"emoji\":\"🔍\",\"label\":\"rtx 5090 price\",\"toolCallId\":\"c1\",\"status\":\"running\"}\n\nevent: hermes.status\ndata: {\"kind\":\"context\",\"text\":\"Compressing context\"}\n\nevent: hermes.tool.progress\ndata: {\"tool\":\"web_search\",\"toolCallId\":\"c1\",\"status\":\"completed\"}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"Done\"}}]}\n\ndata: [DONE]\n\n"
        for chunk in stream.utf8.map({ Data([$0]) }) {
            reply.feed(chunk, onDelta: { deltas.append($0) }, onProgress: { progress.append($0) })
        }
        XCTAssertEqual(deltas, ["Done"])
        XCTAssertEqual(reply.text, "Done")
        XCTAssertEqual(progress.count, 3)
        XCTAssertEqual(progress[0]["type"] as? String, "tool")
        XCTAssertEqual(progress[0]["label"] as? String, "rtx 5090 price")
        XCTAssertEqual(progress[1]["text"] as? String, "Compressing context")
        XCTAssertEqual(progress[2]["status"] as? String, "completed")
        XCTAssertTrue(reply.finished)
    }
}
