import XCTest
import LoomAppKit; import Colors
@testable import InputView
@testable import ChatInputText

final class TextLinkDetectionTests: XCTestCase {
    func testDetectedTextLinksPreservesPriorityAndNonOverlappingMatches() {
        let text = "Check https://t.me/alice/#tag and @bob #swift /start and https://example.com/@carol"
        let results = detectedTextLinks(in: text, mentions: true, hashtags: true, commands: true)
        let texts = results.map(\.text)
        XCTAssertTrue(texts.contains("https://t.me/alice/#tag"))
        XCTAssertTrue(texts.contains("@bob"))
        XCTAssertTrue(texts.contains("#swift"))
        XCTAssertTrue(texts.contains("/start"))
        XCTAssertTrue(texts.contains("https://example.com/@carol"))
        XCTAssertFalse(texts.contains("#tag"))
        XCTAssertFalse(texts.contains("@carol"))
        for i in 0 ..< results.count {
            for j in (i + 1) ..< results.count {
                XCTAssertNil(results[i].range.intersection(results[j].range))
            }
        }
    }

    func testDetectedTextLinksBenchmark() throws {
        guard ProcessInfo.processInfo.environment["INPUTVIEW_LINK_BENCH"] == "1" else {
            throw XCTSkip("Set INPUTVIEW_LINK_BENCH=1 to run Release benchmark")
        }
        let chunk = "hi @user1 #tag1 /cmd1 https://example.com/a "
        let text = String(repeating: chunk, count: 400)
        _ = detectedTextLinks(in: text, mentions: true, hashtags: true, commands: true)

        let started = ProcessInfo.processInfo.systemUptime
        var total = 0
        for _ in 0 ..< 20 {
            total += detectedTextLinks(in: text, mentions: true, hashtags: true, commands: true).count
        }
        let ms = (ProcessInfo.processInfo.systemUptime - started) * 1000
        print(String(format: "INPUTVIEW_BENCH ms=%.2f total=%d", ms, total))
    }
}
