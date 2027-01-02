import XCTest
@testable import PlatformServices

final class PortableQRCodeReadingTests: XCTestCase {
    func testEveryCodeComesWithItsTextBytesAndCorners() throws {
        let rows: [UInt32] = [
            0x1fc7357f, 0x10470641, 0x1757535d, 0x1757165d, 0x175ce85d, 0x1059f941, 0x1fd5557f, 0x0016ad00, 0x17c9627c, 0x1d2637d1,
            0x02670570, 0x12aa507a, 0x11fc140c, 0x1d09eb71, 0x01fff83c, 0x15bdaea2, 0x1958610c, 0x1c9037f5, 0x10de0504, 0x15805322,
            0x15ed15f7, 0x001ee91f, 0x1fc6fb5c, 0x105baf10, 0x175061f4, 0x175c360c, 0x175386de, 0x104e515a, 0x1fdb96bc,
        ]
        let link = "https://t.me/telegram", width = 320, height = 200, side = rows.count * 4
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for left in [20, 180] {
            for y in 0 ..< side {
                for x in 0 ..< side where rows[y / 4] >> (28 - x / 4) & 1 == 1 {
                    for channel in 0 ..< 3 { pixels[((40 + y) * width + left + x) * 4 + channel] = 0 }
                }
            }
        }
        let image = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))))
        let codes = HeadlessPlatform().qrCodes.codes(in: image).sorted { $0.topLeft.x < $1.topLeft.x }
        XCTAssertEqual(codes.map(\.text), [link, link])
        for (code, left) in zip(codes, [20, 180]) {
            XCTAssertEqual(code.bytes, Data(link.utf8))
            for (corner, x, y) in [(code.topLeft, left, 40), (code.topRight, left + side, 40), (code.bottomLeft, left, 40 + side), (code.bottomRight, left + side, 40 + side)] {
                XCTAssertEqual(Double(corner.x) * Double(width), Double(x), accuracy: 0.6)
                XCTAssertEqual((1 - Double(corner.y)) * Double(height), Double(y), accuracy: 0.6)
            }
        }
        let blank = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 255]))))
        XCTAssertEqual(HeadlessPlatform().qrCodes.codes(in: blank), [])
    }
}
