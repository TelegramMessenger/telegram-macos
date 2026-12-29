import Foundation
@testable import QrStudioUI
import XCTest

final class QrStudioColorTests: XCTestCase {
    func testInksOfPalettes() {
        let palettes = [QrStudioPalette.profile(id: 0, center: 0xe0a364, edge: 0xc4725d), QrStudioPalette.profile(id: 1, center: 0x6ec2b7, edge: 0x4891ad), QrStudioPalette.profile(id: 2, center: 0x2c2c2e, edge: 0x1c1c1e)]
        XCTAssertEqual(palettes.map { $0.colors.count }, [9, 9, 9])
        XCTAssertEqual(palettes.map { $0.ink.hex }, ["#ad6b50", "#448593", "#2d2d30"])
        XCTAssertEqual(palettes[0].name, "profile-0-14721892-12874333")
        XCTAssertEqual(QrStudioColor(rgb: 0xB8BCC4).ink.hex, "#747c8c")
    }

    func testMixLabEndpoints() {
        let x = QrStudioColor(rgb: 0x9662D4), y = QrStudioColor(rgb: 0x1E7E66)
        XCTAssertEqual(QrStudioColor.mixLab(x, y, 0).rgb, x.rgb)
        XCTAssertEqual(QrStudioColor.mixLab(x, y, 1).rgb, y.rgb)
    }

    func testSwatchPixels() {
        let palette = QrStudioPalette.fallback
        let side = 33
        let pixels = qrStudioSwatchPixels(colors: palette.colors, side: side)
        XCTAssertEqual(pixels.count, side * side * 4)
        XCTAssertEqual(pixels[3], 0)
        XCTAssertEqual(pixels[(side * side - 1) * 4 + 3], 0)
        let center = ((side / 2) * side + side / 2) * 4
        XCTAssertEqual(pixels[center + 3], 255)
        let expected = palette.colors[4]
        XCTAssertEqual(Double(pixels[center]) / 255.0, Double(expected.r), accuracy: 0.02)
        XCTAssertEqual(Double(pixels[center + 1]) / 255.0, Double(expected.g), accuracy: 0.02)
        XCTAssertEqual(Double(pixels[center + 2]) / 255.0, Double(expected.b), accuracy: 0.02)
    }

    func testSwatchPixelsRejectsShortPalette() {
        XCTAssertTrue(qrStudioSwatchPixels(colors: [], side: 8).isEmpty)
    }

    func testPastelAndBackdropInk() {
        XCTAssertEqual(QrStudioColor(rgb: 0xFF0000).pastel.hex, "#f5a3a3")
        XCTAssertEqual(QrStudioColor(rgb: 0x808080).pastel.hex, "#cccccc")
        let black = QrStudioPalette.backdrop(id: 0, center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91)
        XCTAssertEqual(black.ink, QrStudioColor(0.02, 0.02, 0.025))
        let colored = QrStudioPalette.backdrop(id: 3, center: 0x6ec2b7, edge: 0x4891ad, pattern: 0x112233, text: 0xffffff)
        XCTAssertEqual(colored.ink, QrStudioColor.ink(center: QrStudioColor(rgb: 0x6ec2b7), edge: QrStudioColor(rgb: 0x4891ad)))
        XCTAssertEqual(qrStudioSwatchPixels(colors: colored.colors, side: 32).count, 4096)
        XCTAssertTrue(qrStudioSwatchPixels(colors: [], side: 32).isEmpty)
    }
}
