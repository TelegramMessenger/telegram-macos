import AppKit
import XCTest
@testable import ChatUI

final class ChatLoomDrawnEmptyPeerTests: XCTestCase {
    private typealias Geometry = ChatLoomDrawnEmptyPeerGeometry

    func testTextMeasureWidthFollowsLegacyMetrics() {
        XCTAssertEqual(Geometry.textMeasureWidth(rowWidth: 600, hasStandImage: false), 250)
        XCTAssertEqual(Geometry.textMeasureWidth(rowWidth: 300, hasStandImage: false), 220)
        XCTAssertEqual(Geometry.textMeasureWidth(rowWidth: 300, hasStandImage: true), 280)
    }

    func testStandImageFrameKeepsSideWidthAndFittedHeight() {
        XCTAssertEqual(Geometry.standFrameSize(image: CGSize(width: 300, height: 200), side: 300), CGSize(width: 300, height: 200))
        XCTAssertEqual(Geometry.standFrameSize(image: CGSize(width: 40, height: 80), side: 50), CGSize(width: 50, height: 50))
        XCTAssertEqual(Geometry.aspectRect(image: CGSize(width: 40, height: 80), in: CGRect(x: 0, y: 0, width: 50, height: 50)),
                       CGRect(x: 12.5, y: 0, width: 25, height: 50))
    }

    func testPlainSingleLineIsCentredCapsule() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 200, height: 18), singleLine: true))
        XCTAssertEqual(geometry?.background, CGRect(x: 190, y: 381, width: 220, height: 38))
        XCTAssertEqual(geometry?.text, CGRect(x: 10, y: 10, width: 200, height: 18))
        XCTAssertEqual(geometry?.radius, 9)
    }

    func testMultilineTextUsesTwentyRadius() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 230, height: 91), singleLine: false))
        XCTAssertEqual(geometry?.background, CGRect(x: 175, y: 345, width: 250, height: 111))
        XCTAssertEqual(geometry?.text.origin, CGPoint(x: 10, y: 10))
        XCTAssertEqual(geometry?.radius, 20)
    }

    func testPremiumRequiredStacksImageTextAndButton() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 250, height: 36), singleLine: false,
                                      stand: CGSize(width: 100, height: 100), button: CGSize(width: 120, height: 38)))
        XCTAssertEqual(geometry?.background, CGRect(x: 150, y: 278, width: 300, height: 244))
        XCTAssertEqual(geometry?.stand, CGRect(x: 100, y: 20, width: 100, height: 100))
        XCTAssertEqual(geometry?.text, CGRect(x: 25, y: 130, width: 250, height: 36))
        XCTAssertEqual(geometry?.button, CGRect(x: 90, y: 176, width: 120, height: 38))
        XCTAssertEqual(geometry?.radius, 20)
    }

    func testMonoforumOffsetMovesBackgroundAndAgainButtonInsideIt() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 250, height: 36), singleLine: false,
                                      stand: CGSize(width: 100, height: 100), button: CGSize(width: 120, height: 38), xOffset: 40))
        XCTAssertEqual(geometry?.background.minX, 190)
        XCTAssertEqual(geometry?.stand?.minX, 100)
        XCTAssertEqual(geometry?.button?.minX, 130)
    }

    func testCustomLinkPlacesLinkEightBelowText() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 280, height: 36), singleLine: false,
                                      stand: CGSize(width: 50, height: 50), link: CGSize(width: 150, height: 18)))
        XCTAssertEqual(geometry?.background, CGRect(x: 150, y: 319, width: 300, height: 162))
        XCTAssertEqual(geometry?.text.origin, CGPoint(x: 10, y: 80))
        XCTAssertEqual(geometry?.link, CGRect(x: 75, y: 124, width: 150, height: 18))
    }

    func testBotInfoMediaSitsFlushAtTop() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 280, height: 54), singleLine: false,
                                      media: CGSize(width: 300, height: 200)))
        XCTAssertEqual(geometry?.background, CGRect(x: 150, y: 263, width: 300, height: 274))
        XCTAssertEqual(geometry?.media, CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(geometry?.text.origin, CGPoint(x: 10, y: 210))
        XCTAssertEqual(geometry?.radius, 20)
    }

    func testBusinessIntroStickerUnderTextAndInfoBelowBackground() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 230, height: 40), singleLine: false,
                                      sticker: CGSize(width: 150, height: 150), intro: CGSize(width: 260, height: 30)))
        XCTAssertEqual(geometry?.background, CGRect(x: 175, y: 290, width: 250, height: 220))
        XCTAssertEqual(geometry?.text.origin, CGPoint(x: 10, y: 10))
        XCTAssertEqual(geometry?.sticker, CGRect(x: 50, y: 60, width: 150, height: 150))
        XCTAssertEqual(geometry?.intro, CGRect(x: 170, y: 520, width: 260, height: 30))
    }

    func testSingleLineWithStickerKeepsCapsuleRadius() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 200, height: 18), singleLine: true,
                                      sticker: CGSize(width: 150, height: 150)))
        XCTAssertEqual(geometry?.radius, 9)
    }

    func testBottomObstructionLiftsBackground() {
        let input = Geometry.Input(size: CGSize(width: 600, height: 800), text: CGSize(width: 200, height: 18), singleLine: true, obstruction: 400)
        XCTAssertEqual(Geometry(input)?.background.minY, 346)
        var covered = input
        covered.obstruction = 900
        XCTAssertEqual(Geometry(covered)?.background.minY, 0)
        var low = input
        low.obstruction = 10
        XCTAssertEqual(Geometry(low)?.background.minY, 381)
    }

    func testRadiusIsClampedToHalfTheShortSide() {
        let geometry = Geometry(.init(size: CGSize(width: 600, height: 800), text: CGSize(width: 10, height: 60), singleLine: true))
        XCTAssertEqual(geometry?.radius, 15)
    }

    func testUnpositionedLegacyCombinationsStayHosted() {
        let size = CGSize(width: 600, height: 800)
        let text = CGSize(width: 200, height: 18)
        XCTAssertNil(Geometry(.init(size: size, text: text, singleLine: true, stand: CGSize(width: 50, height: 50), sticker: CGSize(width: 150, height: 150))))
        XCTAssertNil(Geometry(.init(size: size, text: text, singleLine: true, stand: CGSize(width: 50, height: 50), media: CGSize(width: 300, height: 200))))
        XCTAssertNil(Geometry(.init(size: size, text: text, singleLine: true, media: CGSize(width: 300, height: 200), sticker: CGSize(width: 150, height: 150))))
    }

    func testMediaTokenRevisionEncodesMediaId() {
        XCTAssertEqual(ChatLoomDrawnEmptyPeerMedia.revision(nil), "none")
    }
}
