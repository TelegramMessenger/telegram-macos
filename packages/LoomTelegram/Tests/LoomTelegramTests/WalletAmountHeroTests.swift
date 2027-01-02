import LoomCore
import XCTest

final class WalletAmountHeroTests: XCTestCase {
    func testRoundedSpanKeyParses() {
        let rich = LoomSpans.parse(.list([.record(["text": .string("12"), "rounded": .bool(true)]), .record(["text": .string(" GRAM")])]))
        XCTAssertEqual(rich.runs.map(\.rounded), [true, false])
    }
}
