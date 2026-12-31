import XCTest
import AppKit
import LoomApp
@testable import InlineStickerLayer

final class PeerInfoSpawnEmojiPatternMacTests: XCTestCase {
    func testPatternSpawnsFromTheAvatarCentreOnTheDocumentSpring() throws {
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        pattern.updateLayout(size: pattern.size)
        let glyphs = try XCTUnwrap(pattern.patternLayer.sublayers)
        XCTAssertEqual(glyphs.count, 32)
        pattern.alphaOverride = 0.25
        pattern.updateLayout(size: pattern.size, animated: true)
        XCTAssertEqual((glyphs.first?.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation)?.values as? [Double], [1, 0.25])
        pattern.animateIn(delay: 0.3)
        for glyph in glyphs {
            let flight = try XCTUnwrap(glyph.animation(forKey: "loom.mirror.transform") as? CAKeyframeAnimation)
            let start = try XCTUnwrap(flight.values?.first as? NSValue).caTransform3DValue
            let end = try XCTUnwrap(flight.values?.last as? NSValue).caTransform3DValue
            XCTAssertEqual(start.m41, -glyph.position.x, accuracy: 0.001)
            XCTAssertEqual(start.m42, -glyph.position.y, accuracy: 0.001)
            XCTAssertEqual(end.m41, -glyph.position.x * (1 - 0.9989), accuracy: 0.01)
            XCTAssertEqual(flight.duration, 0.4, accuracy: 1e-9)
            XCTAssertGreaterThan(flight.beginTime, glyph.convertTime(CACurrentMediaTime(), from: nil) + 0.2)
        }
        let reveal = try XCTUnwrap(pattern.patternLayer.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation)
        XCTAssertEqual(reveal.values?.compactMap { ($0 as? NSNumber)?.doubleValue }, [0, 1])
        XCTAssertEqual(reveal.duration, 0.01, accuracy: 1e-9)
    }
}
