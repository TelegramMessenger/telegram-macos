import Foundation
import MacPixels
import PlatformServices
import XCTest

final class MacPixelsTests: XCTestCase {
    func testCoreGraphicsReadsPortablePixelsTheSameWay() throws {
        let rows: [(PlatformPixelFormat, [UInt8])] = [
            (.rgba8, [10, 20, 30, 40, 50, 60, 70, 80]),
            (.bgra8, [30, 20, 10, 40, 70, 60, 50, 80]),
            (.rgba16, [10, 10, 20, 20, 30, 30, 40, 40, 50, 50, 60, 60, 70, 70, 80, 80]),
        ]
        for (format, row) in rows {
            for opaque in [false, true] {
                let layout = PlatformPixelLayout(width: 2, height: 2, bytesPerRow: row.count + 8, offset: 4, format: format, isOpaque: opaque)
                let image = try XCTUnwrap(PlatformImage(data: Data([1, 2, 3, 4] + (row + [UInt8](repeating: 9, count: 8)) + row.reversed() + [UInt8](repeating: 9, count: 8)), layout: layout))
                let native = try XCTUnwrap(image.cgImage)
                XCTAssertTrue(native === image.cgImage)
                XCTAssertEqual(PlatformImage(native).pixels, image.pixels, "\(format) \(opaque)")
            }
        }
    }
}
