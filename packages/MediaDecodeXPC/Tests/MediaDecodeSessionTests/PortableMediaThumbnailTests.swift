import Foundation
import MediaDecodeValidation
import XCTest
@testable import MediaDecodeServer
@testable import MediaDecodeXPC

final class PortableMediaThumbnailTests: XCTestCase {
    func testAThumbnailIsTurnedAndKeepsItsSizeAndColors() throws {
        let bytes = (0 ..< MediaPlaneBuffer.byteCount(.videoRangeAlpha, width: 6, height: 4)).map { UInt8($0 * 37 % 256) }
        let source = try XCTUnwrap(MediaPlaneBuffer(format: .videoRangeAlpha, width: 6, height: 4, bytes: bytes))
        source.color = .init(matrix: 2, primaries: 1, transfer: 1)
        for (turns, matrix) in [[1.0, 0, 0, 1], [0, 1, -1, 0], [-1, 0, 0, -1], [0, -1, 1, 0]].enumerated() {
            let numbers = [0, 2] + matrix + [0, 0], size: (width: Double, height: Double) = turns % 2 == 0 ? (6, 4) : (4, 6)
            let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([3, 4, 0, 0, 1000, 1000] + numbers.map(MediaDecodeWire.word) + [1])))
            let answer = try XCTUnwrap(source.thumbnail(info, maximum: CGSize(width: 6, height: 6)))
            XCTAssertEqual(answer.surface?.bytes, source.bgra(turns: turns))
            XCTAssertEqual(answer.reply.data, MediaDecodeReply(.picture, values: [0, MediaDecodeWire.word(size.width), MediaDecodeWire.word(size.height)]).data)
            XCTAssertEqual(source.thumbnail(info, maximum: CGSize(width: 3, height: 3))?.surface.map { [$0.width, $0.height] }, turns % 2 == 0 ? [3, 2] : [2, 3])
        }
    }
}
