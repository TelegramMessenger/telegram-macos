import XCTest
@testable import WallpaperMedia
@testable import TelegramMediaUtils

final class PNGHeaderDepthTests: XCTestCase {
    private func header(depth: UInt8) -> Data {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52]
        bytes += [0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x04, 0x00, depth, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        return Data(bytes)
    }

    func testReadsDepthFromHeader() {
        XCTAssertEqual(pngHeaderChannelDepth(header(depth: 16)), 16)
        XCTAssertEqual(pngHeaderChannelDepth(header(depth: 8)), 8)
    }

    func testRejectsNonPNG() {
        XCTAssertNil(pngHeaderChannelDepth(Data([0xFF, 0xD8, 0xFF] + Array(repeating: 0, count: 30))))
        XCTAssertNil(pngHeaderChannelDepth(header(depth: 16).prefix(20)))
        XCTAssertNil(pngHeaderChannelDepth(header(depth: 7)))
    }
}
