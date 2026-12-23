import CoreVideo
import LoomAppKit
import XCTest
@testable import AvatarEditorUI

final class AvatarBackgroundTests: XCTestCase {
    private func assertPixels(_ image: CGImage, _ expected: [(x: Int, y: Int, color: Int)], line: UInt = #line) throws {
        let pixels = [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data)
        for (x, y, color) in expected {
            for (channel, shift) in [0, 8, 16].enumerated() {
                XCTAssertEqual(Double(pixels[y * image.bytesPerRow + x * 4 + channel]), Double(color >> shift & 255), accuracy: 6, "\(x), \(y)", line: line)
            }
        }
    }

    func testStillKeepsGradientDirectionAndSizeInTheVideoFrame() throws {
        for side in [100, 640] {
            let foreground = try XCTUnwrap(avatarBackgroundImage([0xffffff], side: side))
            for stops in [[0x5aa8ea], [0xff0000, 0x0000ff], [0x0000ff, 0xff0000], [0xff0000, 0x00ff00, 0x0000ff]] {
                let background = try XCTUnwrap(avatarBackgroundImage(stops, side: side))
                let still = try XCTUnwrap(avatarCompositedImage(from: foreground, zoom: 0.5, offset: .zero, background: background))
                let buffer = try XCTUnwrap(PlatformImage(still).opaquePixelBuffer)
                XCTAssertEqual([still.width, still.height, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)], [side, side, side, side])
                try assertPixels(still, [(side / 2, 0, stops[stops.count - 1]), (side / 2, side / 2, 0xffffff), (side / 2, side - 1, stops[0])])
                let monogram = try XCTUnwrap(avatarMonogramImage("", size: 150, background: background))
                try assertPixels(monogram, [(0, 0, stops[0]), (0, side - 1, stops[stops.count - 1])])
            }
        }
    }

    func testStillMovesTheForegroundByTheSameShareOfItsMarginAtEverySize() throws {
        let (white, red) = (0xffffff, 0xff0000)
        let background = try XCTUnwrap(avatarBackgroundImage([red], side: 640))
        for side in [160, 640] {
            let foreground = try XCTUnwrap(avatarBackgroundImage([white], side: side))
            let still = try XCTUnwrap(avatarCompositedImage(from: foreground, zoom: 0.5, offset: CGPoint(x: 0.5, y: -0.25), background: background))
            let (left, top, half) = (side * 3 / 8, side * 3 / 16, side / 2)
            try assertPixels(still, [(left - 2, top + 9, red), (left + 2, top + 9, white), (left + half - 2, top + 9, white), (left + half + 2, top + 9, red),
                (left + 9, top - 2, red), (left + 9, top + 2, white), (left + 9, top + half - 2, white), (left + 9, top + half + 2, red)])
        }
    }
}
