import XCTest
#if canImport(Cocoa)
import Cocoa
#endif
import Foundation
import LoomCore
import LoomUI
import PlatformServices; import Colors
@testable import InlineStickerLayer

final class PeerInfoSpawnEmojiPatternTests: XCTestCase {
    func testCoverPatternKeepsItsLayerBindingsAsTheRingsCollapse() throws {
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 380, height: 218))
        pattern.fraction = 0
        let first = try XCTUnwrap(pattern.patternLayer.sublayers?.first)
        XCTAssertEqual(pattern.patternLayer.frame.origin, CGPoint(x: 190, y: 79))
        XCTAssertEqual(first.frame.width, 24)
        XCTAssertEqual(first.frame.minY, -92)
        pattern.fraction = 0.5
        XCTAssertEqual(first.frame.minY, -74.377494, accuracy: 0.00001)
        XCTAssertEqual(first.opacity, 0.70629156, accuracy: 0.00001)
        pattern.patternCenter = CGPoint(x: 36, y: 23)
        pattern.darkensCover = true
        pattern.fraction = 0
        XCTAssertEqual(pattern.patternLayer.frame.origin, CGPoint(x: 36, y: 23))
        XCTAssertEqual(first.compositingFilter as? String, "overlayBlendMode")
        XCTAssertEqual(Double(first.opacity), 0.6 * (1 - 80 / 90 / 2.0.squareRoot()), accuracy: 0.00001)
        pattern.darkensCover = false
        pattern.alphaOverride = 0.83
        pattern.fraction = 0
        XCTAssertNil(first.compositingFilter)
        XCTAssertEqual(first.opacity, 0.83)
        pattern.fraction = 1
        XCTAssertEqual(first.frame.minY, -32)
        XCTAssertEqual(first.opacity, 0.83)
        pattern.alphaOverride = nil
        pattern.fraction = 1
        XCTAssertEqual(first.opacity, 0)
        XCTAssertTrue(first === pattern.patternLayer.sublayers?.first)
    }
}
