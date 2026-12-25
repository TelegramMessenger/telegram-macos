import LoomCore
import LoomUI
import XCTest
@testable import ChatUI

extension ChatLoomDrawnWebpageTests {
    func testPatternRecoloursOneImageAndNeverShowsAStaleOne() throws {
        let view = try patternView()
        for scale: CGFloat in [1, 2] {
            for (color, channel, name, alpha) in [("#ff0000", 0, "solid", 0.26), ("#0000ff", 2, "solid", 0.26), ("#0000ff", 2, "soft", 0.13)] {
                view.runtime.set("n", .string(name)); view.runtime.set("c", .string(color)); view.updateNow()
                let ink = try ChatDecorationProbe.pixels(view, scale: scale)
                let strongest = (0 ..< 3).map { c in stride(from: c, to: ink.bytes.count, by: 4).map { ink.bytes[$0] }.max() ?? 0 }
                XCTAssertTrue(abs(Double(strongest[channel]) / 255 - alpha) < 0.03 && strongest.enumerated().allSatisfy { $0.offset == channel || $0.element == 0 }, "\(color) \(strongest)")
                for missing in ["", "peer:1"] {
                    view.runtime.set("n", .string(missing)); view.updateNow(); XCTAssertEqual(try ChatDecorationProbe.pixels(view, scale: scale).bytes.max(), 0)
                }
            }
        }
    }
}
