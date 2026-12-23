import IOSurface
import BoundedMemory
import PlatformRasterMac
import XCTest

final class MacRasterTests: XCTestCase {
    private func surface(rowBytes: Int = 64, height: Int = 1) throws -> IOSurface {
        try XCTUnwrap(IOSurface(properties: [.width: rowBytes / 4, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: kCVPixelFormatType_32BGRA]))
    }

    func testSurfaceContextsAreBoundedByTheAllocation() throws {
        let target = try surface(rowBytes: 16, height: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        XCTAssertNil(SurfaceBytes.context(target, width: 4, height: target.allocationSize / 16 + 1, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, offset: 1, width: 4, height: target.allocationSize / 16, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, width: 0, height: 1, bytesPerRow: 16, space: space, bitmapInfo: info))
        XCTAssertNil(SurfaceBytes.context(target, width: 4, height: 1, bytesPerRow: 15, space: space, bitmapInfo: info))
        let context = try XCTUnwrap(SurfaceBytes.context(target, width: 4, height: 4, bytesPerRow: 16, space: space, bitmapInfo: info))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let pixel = try XCTUnwrap(SurfaceBytes.copy(target, offset: 0, count: 4))
        XCTAssertGreaterThan(pixel[2], 200)
        XCTAssertEqual(pixel[3], 255)
        XCTAssertNotNil(SurfaceBytes.pixelBuffer(target))
    }

    func testHeapRenderAllocatesExactlyAndRejectsInvalidSizes() throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let prefix = Data([1, 2, 3])
        for (width, height, row, limit) in [(0, 1, 4, 64), (1, 0, 4, 64), (1, 1, 0, 64), (1, 1, 3, 64), (2, 2, 8, 18), (Int.max, 2, Int.max, Int.max), (1, 1, 4, 0)] {
            XCTAssertNil(HeapBytes.render(prefix: prefix, width: width, height: height, bytesPerRow: row, space: space, bitmapInfo: info, limit: limit) { _ in true }, "\(width) \(height) \(row) \(limit)")
        }
        XCTAssertNil(HeapBytes.render(prefix: prefix, width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: info, limit: 64) { _ in false })
        let small = try XCTUnwrap(HeapBytes.render(prefix: prefix, width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: info, limit: 7) { context in
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        })
        XCTAssertEqual(small.count, 7)
        XCTAssertEqual(small.prefix(3), prefix)
        XCTAssertEqual(small.last, 255)
        XCTAssertGreaterThan(small[5], 200)
        let large = try XCTUnwrap(HeapBytes.render(width: 64, height: 64, bytesPerRow: 256, space: space, bitmapInfo: info, limit: 1 << 20) { _ in true })
        XCTAssertEqual(large.count, 256 * 64)
        XCTAssertTrue(large.allSatisfy { $0 == 0 })
        var escaped: CGContext?
        let kept = HeapBytes.render(width: 2, height: 2, bytesPerRow: 8, space: space, bitmapInfo: info, limit: 64) { context in
            escaped = context
            return true
        }
        XCTAssertEqual(kept?.count, 16)
        escaped?.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        escaped = nil
    }

    private func gradient(width: Int, height: Int) throws -> CGImage {
        try XCTUnwrap(MacRaster.image(width: width, height: height, space: CGColorSpaceCreateDeviceRGB()) { context in
            for y in 0 ..< height {
                context.setFillColor(CGColor(red: CGFloat(y) / CGFloat(height), green: 0.4, blue: 0.9, alpha: 1))
                context.fill(CGRect(x: 0, y: y, width: width, height: 1))
            }
        })
    }

    func testStripsJoinIntoTheWholePicture() throws {
        let image = try gradient(width: 5, height: 11), space = CGColorSpaceCreateDeviceRGB()
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, 20)
        var strips: [Data] = []
        XCTAssertTrue(image.visitStrips(of: 4, in: space) { strips.append(Data($0 as Data)); return true })
        XCTAssertEqual(strips.map(\.count), [4 * row, 4 * row, 3 * row])
        XCTAssertEqual(strips.reduce(Data(), +), image.bytes(in: space, bytesPerRow: row, limit: .max))
        XCTAssertFalse(image.visitStrips(of: 4, in: space) { _ in false })
        XCTAssertFalse(image.visitStrips(of: 0, in: space) { _ in true })
        XCTAssertNil(image.bytes(in: space, limit: 5 * 11 * 4 - 1))
        XCTAssertEqual(image.bytes(in: space, size: (2, 3), prefix: Data([7]), limit: 1024)?.count, 25)
    }

    func testDrawingInASurfaceClearsItsPadding() throws {
        let image = try gradient(width: 5, height: 4), space = CGColorSpaceCreateDeviceRGB()
        let target = try XCTUnwrap(IOSurface(properties: [.width: 5, .height: 4, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: kCVPixelFormatType_32BGRA]))
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xff, count: target.allocationSize), to: target, at: 0))
        XCTAssertTrue(SurfaceBytes.draw(image, in: target, space: space, .rgba))
        let expected = try XCTUnwrap(image.bytes(in: space, bytesPerRow: target.bytesPerRow, limit: target.allocationSize))
        XCTAssertEqual(SurfaceBytes.copy(target, offset: 0, count: target.allocationSize), expected + Data(count: target.allocationSize - expected.count))
    }
}
