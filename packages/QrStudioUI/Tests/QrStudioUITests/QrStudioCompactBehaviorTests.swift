import Foundation
import XCTest
import TelegramCore
@testable import QrStudioUI

final class QrStudioCompactBehaviorTests: XCTestCase {
    func testBackdropGlassBaseAndPrecedence() {
        XCTAssertEqual(QrStudioBackdrop.color(.fallback).glassBase, QrStudioBackdrop.color(.fallback).baseColor)
        let lightTheme = QrStudioTheme(id: "a", wallpaper: .color(0xf0f4f8), colors: [QrStudioColor(rgb: 0xf0f4f8), QrStudioColor(rgb: 0xe6eef6)])
        let expectedR = (QrStudioColor(rgb: 0xf0f4f8).r + QrStudioColor(rgb: 0xe6eef6).r) / 2
        XCTAssertEqual(QrStudioBackdrop.theme(lightTheme).glassBase.r, expectedR, accuracy: 0.0001)
    }

    func testLookBackdropPrecedence() {
        var look = QrStudioLook()
        let p1 = QrStudioPalette.profile(id: 1, center: 0xe0a364, edge: 0xc4725d)
        let b2 = QrStudioPalette.backdrop(id: 2, center: 0x6ec2b7, edge: 0x4891ad, pattern: 0x112233, text: 0xffffff)
        look.palettes = [p1]
        look.backdrops = [b2]
        XCTAssertEqual(look.palette, QrStudioPalette.fallback)
        look.colorId = 1
        XCTAssertEqual(look.palette, p1)
        XCTAssertEqual(look.backdrop.key, "color-\(p1.name)")
        XCTAssertFalse(look.backdrop.isLight)
        look.backdropId = 2
        XCTAssertEqual(look.palette, b2)
        XCTAssertEqual(look.ink, b2.ink)
    }

    func testGiftCanonicalItems() throws {
        let size = CGSize(width: 400, height: 740)
        let giftA = QrStudioGiftPatternView.canonicalExportItems(size: size)
        let giftB = QrStudioGiftPatternView.canonicalExportItems(size: size)
        XCTAssertEqual(giftA.count, giftB.count)
        XCTAssertTrue(giftA.contains { $0.content == .model })
        XCTAssertTrue(giftA.contains { $0.content == .symbol })
        let glow = giftA.filter { $0.content == .symbol }.map(\.opacity)
        XCTAssertTrue(glow.allSatisfy { (0.55 ... 1.0).contains($0) })
        XCTAssertGreaterThan((glow.max() ?? 0) - (glow.min() ?? 0), 0.3)
        for item in giftA where item.content == .symbol {
            let size = qrStudioFract(item.hash * 41.9), twinkle = (item.opacity - 0.55) / 0.45
            XCTAssertEqual(Double(item.side), 21 * (0.55 + 0.75 * size * size) * (1 + 0.1 * twinkle), accuracy: 0.0001)
        }
    }
}
