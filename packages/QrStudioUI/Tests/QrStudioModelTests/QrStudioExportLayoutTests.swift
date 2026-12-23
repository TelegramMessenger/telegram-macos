import Foundation
import QrStudioModel
import XCTest

final class QrStudioExportLayoutTests: XCTestCase {
    private let canvas = QrStudioExportCanvas.story.size
    private let cardSize = CGSize(width: 264.0, height: 318.0)

    func testStoryCanvas() {
        XCTAssertEqual(QrStudioExportCanvas.story.pixelSize, CGSize(width: 1080.0, height: 1920.0))
    }

    func testCardIsCentredAndFits() {
        let card = QrStudioExportLayout.cardRect(canvas: self.canvas, cardSize: self.cardSize)
        XCTAssertEqual(card.midX, self.canvas.width * 0.5, accuracy: 0.001)
        XCTAssertEqual(card.midY, self.canvas.height * 0.5, accuracy: 0.001)
        XCTAssertLessThanOrEqual(card.width, self.canvas.width * 0.74 + 0.001)
        XCTAssertLessThanOrEqual(card.height, self.canvas.height * 0.62 + 0.001)
    }

    func testScreenCanvasKeepsTheScreenCard() {
        let screen = CGSize(width: 402.0, height: 874.0)
        let screenCard = CGRect(x: 69.0, y: 250.0, width: 264.0, height: 318.0)
        let card = QrStudioExportLayout.cardRect(canvas: screen, cardSize: screenCard.size, screenSize: screen, screenCard: screenCard)
        XCTAssertEqual(card, screenCard)
    }

    func testPatternPointsFollowTheCard() {
        let screen = CGSize(width: 402.0, height: 874.0)
        let screenCard = CGRect(x: 69.0, y: 250.0, width: 264.0, height: 318.0)
        let card = QrStudioExportLayout.cardRect(canvas: self.canvas, cardSize: screenCard.size, screenSize: screen, screenCard: screenCard)
        let point = CGPoint(x: screenCard.midX + 40.0, y: screenCard.minY - 30.0)
        let mapped = QrStudioExportLayout.map(point, screenCard: screenCard, card: card)
        let scale = card.width / screenCard.width
        XCTAssertEqual(mapped.x, card.midX + 40.0 * scale, accuracy: 0.001)
        XCTAssertEqual(mapped.y, card.midY - (screenCard.height * 0.5 + 30.0) * scale, accuracy: 0.001)
    }

    func testFrameStepKeepsThirtyFramesPerSecond() {
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 60.0), 2)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 30.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 24.0), 1)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 1.0 / 120.0), 4)
        XCTAssertEqual(QrStudioExportMotion.frameStep(frameDuration: 0.0), 1)
    }
}
