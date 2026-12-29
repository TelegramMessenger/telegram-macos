import Foundation
import InlineResultRules
import TelegramCore
import XCTest

final class InlineResultRowsTests: XCTestCase {
    private func rows(_ page: ChatContextResultCollection?, width: CGFloat = 305, restriction: String? = nil) -> [String] {
        inlineResultRows(page, bot: EnginePeer(testBot), width: width, restriction: restriction).map { row in
            switch row {
            case let .restricted(text): return "restricted \(text)"
            case let .switchPeer(_, action): return "switch \(action.text)"
            case let .webView(_, action): return "web \(action.text)"
            case let .result(_, result): return "result \(result.id)"
            case let .media(_, row, index): return "media \(index): " + row.results.map(\.id).joined(separator: " ")
            }
        }
    }

    private func button<T: Decodable>(_ fields: [String: String]) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(fields))
    }

    private func signIn() throws -> ChatContextResultSwitchPeer { try button(["text": "Sign in", "startParam": "a"]) }

    private func pictures(_ count: Int) -> [ChatContextResult] {
        (1 ... count).map { testResult(String($0), type: "gif", file: testFile(Int64($0), "video/mp4")) }
    }

    func testABanReplacesTheResults() {
        XCTAssertEqual(rows(testPage([testResult("1")]), restriction: "Not here"), ["restricted Not here"])
        XCTAssertEqual(rows(nil, restriction: "Not here"), ["restricted Not here"], "the ban is shown before the bot answers")
        XCTAssertEqual(rows(nil), [])
    }

    func testTheButtonsOfTheBotComeFirst() throws {
        let page = try testPage([testResult("1"), testResult("2")], switchPeer: signIn(), webView: button(["text": "Open", "url": "https://telegram.org"]))
        XCTAssertEqual(rows(page), ["switch Sign in", "web Open", "result 1", "result 2"])
    }

    func testPicturesAreRowsOfTiles() throws {
        let page = try testPage(pictures(4), presentation: .media, switchPeer: signIn())
        XCTAssertEqual(rows(page), ["switch Sign in", "media 0: 1 2 3", "media 1: 4"])
        XCTAssertEqual(rows(page, width: 0), ["switch Sign in"])
        guard case let .media(_, row, _)? = inlineResultRows(page, bot: EnginePeer(testBot), width: 305, restriction: nil).last else { return XCTFail("no tiles") }
        XCTAssertEqual(row.sizes, [NSSize(width: 101, height: inlineMediaRowHeight)])
    }
}
