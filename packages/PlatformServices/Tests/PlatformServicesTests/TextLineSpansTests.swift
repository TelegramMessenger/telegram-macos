import Foundation
import PlatformServices
import XCTest

final class TextLineSpansTests: XCTestCase {
    private struct Line: PlatformTextLine {
        let metrics = TextLineMetrics(width: 90, ascent: 8, descent: 2, leading: 0)
        let width: CGFloat = 90
        let trailingWhitespace: CGFloat = 10
        let stringRange = NSRange(location: 0, length: 9)
        func offset(at index: Int) -> CGFloat { index < 3 || index > 6 ? CGFloat(index) * 10 : CGFloat(9 - index) * 10 }
        func index(at position: CGPoint) -> Int { 0 }
        func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
            spans(of: range, in: [
                TextLineRun(range: NSRange(location: 0, length: 3), minX: 0, maxX: 30, isRightToLeft: false),
                TextLineRun(range: NSRange(location: 3, length: 3), minX: 30, maxX: 60, isRightToLeft: true),
                TextLineRun(range: NSRange(location: 6, length: 3), minX: 60, maxX: 90, isRightToLeft: false)
            ])
        }
    }

    private func edges(_ location: Int, _ length: Int) -> [[CGFloat]] {
        Line().spans(of: NSRange(location: location, length: length)).map { [$0.minX, $0.maxX] }
    }

    func testTouchingRunsMakeOneSpanAndMixedDirectionsSplit() {
        XCTAssertEqual(edges(0, 9), [[0, 90]])
        XCTAssertEqual(edges(1, 3), [[10, 30], [50, 60]])
        XCTAssertEqual(edges(4, 2), [[30, 50]])
        XCTAssertEqual(edges(9, 2), [])
        XCTAssertEqual(Line().trimmedWidth, 80)
    }
}
