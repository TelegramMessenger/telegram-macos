import Cocoa
import XCTest
import TelegramCore
@testable import QrStudioUI

final class QrStudioCompactBehaviorTests: XCTestCase {
    func testNormalizedEmojiStripsVariationAndOptionalSkinTone() {
        XCTAssertEqual(qrStudioNormalizedEmoji("❤️"), "❤")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽"), "👍🏽")
        XCTAssertEqual(qrStudioNormalizedEmoji("👍🏽", removingSkinTone: true), "👍")
        XCTAssertEqual(qrStudioNormalizedEmoji("✨\u{FE0E}"), "✨")
    }

    func testColorHslPastelAndBackdropInk() {
        for rgb: UInt32 in [0x9662D4, 0x2F5FC6, 0xFFC36A, 0x808080, 0x000000, 0xFFFFFF] {
            let color = QrStudioColor(rgb: rgb)
            let (h, s, l) = color.hsl
            let back = QrStudioColor(h: h, s: s, l: l)
            XCTAssertEqual(back.r, color.r, accuracy: 0.002)
            XCTAssertEqual(back.g, color.g, accuracy: 0.002)
            XCTAssertEqual(back.b, color.b, accuracy: 0.002)
        }
        let pastel = QrStudioColor(rgb: 0xFF0000).pastel
        XCTAssertEqual(pastel.hsl.l, 0.8, accuracy: 0.01)
        XCTAssertLessThanOrEqual(pastel.hsl.s, 0.81)
        let black = QrStudioPalette.backdrop(id: 0, center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91)
        XCTAssertEqual(black.ink, QrStudioColor(0.02, 0.02, 0.025))
        let colored = QrStudioPalette.backdrop(id: 3, center: 0x6ec2b7, edge: 0x4891ad, pattern: 0x112233, text: 0xffffff)
        XCTAssertEqual(colored.ink, QrStudioColor.ink(center: QrStudioColor(rgb: 0x6ec2b7), edge: QrStudioColor(rgb: 0x4891ad)))
        let swatch = qrStudioSwatchImage(colors: colored.colors, side: 32)
        XCTAssertEqual(swatch?.width, 32)
        XCTAssertEqual(swatch?.height, 32)
        XCTAssertNil(qrStudioSwatchImage(colors: [], side: 32))
    }

    func testBackdropGlassBaseAndPrecedence() {
        XCTAssertEqual(QrStudioBackdrop.color(.fallback).glassBase, QrStudioBackdrop.color(.fallback).baseColor)
        let lightTheme = QrStudioTheme(id: "a", wallpaper: .color(0xf0f4f8), colors: [QrStudioColor(rgb: 0xf0f4f8), QrStudioColor(rgb: 0xe6eef6)])
        let expectedR = (QrStudioColor(rgb: 0xf0f4f8).r + QrStudioColor(rgb: 0xe6eef6).r) / 2
        XCTAssertEqual(QrStudioBackdrop.theme(lightTheme).glassBase.r, expectedR, accuracy: 0.0001)
    }

    func testLookBackdropPrecedenceAndMetrics() {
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
        XCTAssertEqual(QrStudioCardMetrics.height(showsUsername: false), 300)
        XCTAssertEqual(QrStudioCardMetrics.height(showsUsername: true), 319)
    }

    func testQrCodeMatrixAndPaths() throws {
        let matrix = try XCTUnwrap(qrCodeMatrix(string: "https://t.me/telegram", ecl: "Q"))
        XCTAssertGreaterThanOrEqual(matrix.size, 21)
        XCTAssertTrue(QrCodeMatrix.isEye(x: 0, y: 0, size: matrix.size))
        XCTAssertTrue(QrCodeMatrix.isEye(x: matrix.size - 1, y: 0, size: matrix.size))
        XCTAssertFalse(QrCodeMatrix.isEye(x: matrix.size / 2, y: matrix.size / 2, size: matrix.size))
        XCTAssertTrue(QrStudioCodePaths.isInLogo(x: matrix.size / 2, y: matrix.size / 2, size: matrix.size))
        let paths = QrStudioCodePaths(matrix: matrix, side: 200)
        XCTAssertFalse(paths.body.isEmpty)
        XCTAssertFalse(paths.frames.isEmpty)
        XCTAssertFalse(paths.balls.isEmpty)
        XCTAssertGreaterThan(paths.logoDiameter, 20)
    }

    func testExportRendererAndGiftCanonicalItems() throws {
        let size = CGSize(width: 400, height: 740)
        let giftA = QrStudioGiftPatternView.canonicalExportItems(size: size)
        let giftB = QrStudioGiftPatternView.canonicalExportItems(size: size)
        XCTAssertEqual(giftA.count, giftB.count)
        XCTAssertTrue(giftA.contains { $0.content == .model })
        XCTAssertTrue(giftA.contains { $0.content == .symbol })

        let cardSize = CGSize(width: 300, height: 300)
        let cardState = QrStudioCardState(size: cardSize, ink: QrStudioColor(0.1, 0.2, 0.3), fillColors: [QrStudioColor(0.2, 0.4, 0.8)], username: nil)
        let card = try XCTUnwrap(QrStudioCardExport.image(state: cardState, code: QrStudioCodeView(), scale: 1, plane: nil))
        let tinted = try XCTUnwrap(qrStudioTinted(card, color: .white))
        XCTAssertEqual(tinted.width, card.width)
        let canvas = QrStudioExportCanvas.screen(size: CGSize(width: 200, height: 300), scale: 1)
        let screenCard = CGRect(x: 50, y: 100, width: 100, height: 100)
        for bg in [
            QrStudioExportScene.Background.mesh(QrStudioPalette.fallback.colors),
            .image(card),
            .emoji(colors: QrStudioPalette.fallback.colors, stickers: [], items: []),
            .gift(inner: QrStudioColor(0.3, 0.4, 0.5), outer: QrStudioColor(0.1, 0.2, 0.3), symbol: nil, model: nil, items: []),
        ] {
            let scene = QrStudioExportScene(background: bg, card: card, screenSize: size, screenCard: screenCard, isLight: false)
            let out = try XCTUnwrap(qrStudioExportImage(scene, canvas: canvas))
            XCTAssertEqual(out.width, 200)
            XCTAssertEqual(out.height, 300)
        }
    }

    func testDriftAndBurnGeometry() {
        let drift = QrStudioDrift()
        let p0 = drift.path(at: 0)
        let p1 = drift.path(at: 1)
        XCTAssertGreaterThan(hypot(p1.x - p0.x, p1.y - p0.y), 0.5)
        drift.record(0, SIMD2(0, 0), SIMD2(0, 0))
        drift.record(0.4, SIMD2(2, 4), SIMD2(10, 20))
        let mid = drift.sample(at: 0.2)
        XCTAssertEqual(mid.w.x, 1, accuracy: 0.001)
        XCTAssertEqual(mid.flow.y, 10, accuracy: 0.001)

        let rect = CGRect(x: 0, y: 0, width: 160, height: 24)
        XCTAssertNil(QrStudioBurn.cutPath(front: 0, rect: rect, time: 1, liquid: 0))
        XCTAssertNotNil(QrStudioBurn.cutPath(front: 80, rect: rect, time: 1, liquid: 0.5))
        XCTAssertNotNil(QrStudioBurn.cutPath(front: 200, rect: rect, time: 1, liquid: 0))
        XCTAssertEqual(QrStudioBurn.capsuleLeft(12, height: 24), 0, accuracy: 0.001)
        XCTAssertEqual(QrStudioBurn.capsuleRight(12, pill: CGSize(width: 100, height: 24)), 100, accuracy: 0.001)
    }
}
