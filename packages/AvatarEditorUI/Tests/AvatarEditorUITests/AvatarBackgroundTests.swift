import XCTest
@testable import AvatarEditorUI

final class AvatarBackgroundTests: XCTestCase {
    func testStillDrawsStopsFromBottomToTopBehindZoomedForeground() throws {
        for side in [100, 640] {
            let foreground = try XCTUnwrap(avatarBackgroundImage([0xffffff], side: side))
            for stops in [[0x5aa8ea], [0xff0000, 0x0000ff], [0x0000ff, 0xff0000], [0xff0000, 0x00ff00, 0x0000ff]] {
                let background = try XCTUnwrap(avatarBackgroundImage(stops, side: side))
                let still = try XCTUnwrap(avatarCompositedImage(from: foreground, zoom: 0.5, offset: .zero, background: background))
                XCTAssertEqual([still.width, still.height], [side, side])
                let pixels = [UInt8](try XCTUnwrap(still.dataProvider?.data) as Data)
                for (row, color) in [(0, stops[stops.count - 1]), (side / 2, 0xffffff), (side - 1, stops[0])] {
                    for (channel, shift) in [16, 8, 0].enumerated() {
                        let value = Double(pixels[(row * side + side / 2) * 4 + channel])
                        XCTAssertEqual(value, Double(color >> shift & 255), accuracy: 6, "\(stops) row \(row) of \(side)")
                    }
                }
            }
        }
    }

    func testStillMovesTheForegroundByTheSameShareOfItsMarginAtEverySize() {
        for size in [CGSize(width: 160, height: 160), CGSize(width: 640, height: 640), CGSize(width: 512, height: 256)] {
            XCTAssertEqual(avatarDrawingFrame(size: size, zoom: 0.5, offset: CGPoint(x: 0.5, y: -0.25)),
                CGRect(x: size.width * 0.375, y: size.height * 0.3125, width: size.width / 2, height: size.height / 2))
        }
    }
}
