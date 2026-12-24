import XCTest
import AppKit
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
        XCTAssertEqual(Double(first.opacity), 0.6 * (1 - 80 / 90 / sqrt(2)), accuracy: 0.00001)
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

    func testPatternSpawnsFromTheAvatarCentreOnTheDocumentSpring() throws {
        let pattern = PeerInfoSpawnEmojiPattern(size: CGSize(width: 180, height: 180))
        pattern.updateLayout(size: pattern.size, transition: .immediate)
        pattern.animateIn(delay: 0.3)
        let glyphs = try XCTUnwrap(pattern.patternLayer.sublayers)
        XCTAssertEqual(glyphs.count, 32)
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
