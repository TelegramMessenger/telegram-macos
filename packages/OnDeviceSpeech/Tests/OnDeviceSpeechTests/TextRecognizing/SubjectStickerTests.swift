import XCTest
@testable import OnDeviceSpeech

final class SubjectStickerTests: XCTestCase {
    func testBridgeForwardsLayoutAndOutline() {
        let sticker = SubjectSticker(width: 300, height: 600, outline: true)
        XCTAssertEqual([sticker.canvasWidth, sticker.canvasHeight, sticker.inset], [266, 512, 10])
        var pixels: [UInt8] = [0, 0, 0, 0, 127, 0, 255, 255]
        SubjectSticker.outline(&pixels, width: 2, height: 1, bytesPerRow: 8)
        XCTAssertEqual(pixels, [255, 255, 255, 255, 127, 0, 255, 255])
        var unchanged: [UInt8] = [0, 0, 0, 128]
        SubjectSticker.outline(&unchanged, width: 0, height: 1, bytesPerRow: 4)
        XCTAssertEqual(unchanged, [0, 0, 0, 128])
    }
}
