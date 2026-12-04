import AppKit
import XCTest
@testable import ChatUI

final class ChatCompactAlbumMenuTests: XCTestCase {
    private let tiles = [CGRect(x: 0, y: 0, width: 100, height: 80), CGRect(x: 102, y: 0, width: 100, height: 80)]

    func testTileCentersTargetOnlyThatTile() {
        assertTarget(at: CGPoint(x: 50, y: 40), captionIndex: 1, index: 0, useGroup: false)
        assertTarget(at: CGPoint(x: 152, y: 40), captionIndex: 1, index: 1, useGroup: false)
    }

    func testHorizontalHitMarginUsesTheFirstMatchingTileInAlbumOrder() {
        assertTarget(at: CGPoint(x: -19, y: 40), captionIndex: 1, index: 0, useGroup: false)
        assertTarget(at: CGPoint(x: 110, y: 40), captionIndex: 1, index: 0, useGroup: false)
        assertTarget(at: CGPoint(x: 221, y: 40), captionIndex: 1, index: 1, useGroup: false)
    }

    func testOutsideTilesUsesTheSoleCaptionAndAllowsForwardingTheAlbum() {
        assertTarget(at: CGPoint(x: 50, y: 81), captionIndex: 1, index: 1, useGroup: true)
        assertTarget(at: CGPoint(x: 50, y: 100), captionIndex: 1, index: 1, useGroup: true)
        assertTarget(at: CGPoint(x: 223, y: 40), captionIndex: 1, index: 1, useGroup: true)
        assertTarget(at: CGPoint(x: 50, y: 100), captionIndex: nil, index: 0, useGroup: true)
    }

    private func assertTarget(at point: CGPoint, captionIndex: Int?, index: Int, useGroup: Bool,
                              file: StaticString = #filePath, line: UInt = #line) {
        let target = ChatCompactMediaItem.albumMenuTarget(at: point, tileFrames: tiles, captionIndex: captionIndex)
        XCTAssertEqual(target.index, index, file: file, line: line)
        XCTAssertEqual(target.useGroupIfNeeded, useGroup, file: file, line: line)
    }
}
