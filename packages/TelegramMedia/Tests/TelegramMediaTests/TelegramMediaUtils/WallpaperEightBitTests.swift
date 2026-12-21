import AppKit
import ImageDecodeXPC
import ImageIO
import XCTest
@testable import TelegramMedia

final class WallpaperEightBitTests: XCTestCase {
    private var directory: String!
    private var xpc: TestImageDecodeXPC!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = NSTemporaryDirectory() + "wallpaper-8bit-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        xpc = TestImageDecodeXPC(installShared: true, cachesResults: false)
    }

    override func tearDown() { xpc?.invalidate(); xpc = nil; try? FileManager.default.removeItem(atPath: directory); super.tearDown() }

    private func offMain<T>(_ work: @escaping () -> T) -> T? {
        let done = expectation(description: "decode queue"); var result: T?
        ImageDecodeClient.synchronousQueue.async { result = work(); done.fulfill() }
        wait(for: [done], timeout: 30); return result
    }

    private func writePatternMask(bits: Int, name: String) -> String {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let info = bits == 16 ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(data: nil, width: 400, height: 800, bitsPerComponent: bits, bytesPerRow: 0, space: space, bitmapInfo: info)!
        ctx.setShouldAntialias(true)
        for i in 0 ..< 40 {
            let x = CGFloat((i * 37) % 360), y = CGFloat((i * 53) % 760)
            ctx.setFillColor(CGColor(colorSpace: space, components: [0, 0, 0, CGFloat(i % 10 + 1) / 10])!)
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: 23.5, height: 31.25))
            ctx.setStrokeColor(CGColor(colorSpace: space, components: [0, 0, 0, 0.7])!); ctx.setLineWidth(1.5)
            ctx.stroke(CGRect(x: y / 2, y: x * 2, width: 17.3, height: 9.7))
        }
        let path = directory + "/" + name
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
        return path
    }

    private func decode(_ path: String) -> CGImage {
        CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!, 0, [kCGImageSourceShouldCache: false] as CFDictionary)!
    }

    private func displayPixels(_ image: CGImage) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array((ctx.makeImage()!.dataProvider!.data! as Data).prefix(image.width * image.height * 4))
    }

    func testSixteenBitRewriteAndEightBitNoOp() throws {
        let path16 = writePatternMask(bits: 16, name: "light_isDark__0.png")
        XCTAssertEqual(imageChannelDepth(atPath: path16), 16)
        let before = decode(path16), pixelsBefore = displayPixels(before)
        XCTAssertEqual(offMain { rewritePNGWithEightBitChannels(atPath: path16) }, true)
        XCTAssertEqual(imageChannelDepth(atPath: path16), 8)
        let after = decode(path16), pixelsAfter = displayPixels(after)
        XCTAssertEqual([after.width, after.height], [before.width, before.height])
        XCTAssertEqual(after.colorSpace?.name, before.colorSpace?.name)
        XCTAssertEqual(after.bytesPerRow * after.height * 2, before.bytesPerRow * before.height)
        XCTAssertLessThanOrEqual(zip(pixelsBefore, pixelsAfter).map { abs(Int($0) - Int($1)) }.max() ?? 0, 1)
        XCTAssertGreaterThan(Set(pixelsAfter).count, 50)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path16 + ".8bit"))

        let path8 = writePatternMask(bits: 8, name: "dark_isDark__1.png"), bytes = try Data(contentsOf: URL(fileURLWithPath: path8))
        XCTAssertEqual(offMain { rewritePNGWithEightBitChannels(atPath: path8) }, false)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path8)), bytes)
        XCTAssertNil(imageWithEightBitChannels(decode(path8)))
    }

    func testDirectoryMigrationAndMissingDirectory() throws {
        let sixteen = writePatternMask(bits: 16, name: "a_isDark__0.png"), eight = writePatternMask(bits: 8, name: "a_isDark__1.png")
        let meta = directory + "/a-gift-metadata.json"; try Data("{}".utf8).write(to: URL(fileURLWithPath: meta))
        let eightBytes = try Data(contentsOf: URL(fileURLWithPath: eight))
        XCTAssertEqual(offMain { migrateWallpapersToEightBitChannels(directory: self.directory) }, 1)
        XCTAssertEqual(imageChannelDepth(atPath: sixteen), 8)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: eight)), eightBytes)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: meta)), Data("{}".utf8))
        XCTAssertEqual(offMain { migrateWallpapersToEightBitChannels(directory: self.directory) }, 0)
        XCTAssertEqual(offMain { migrateWallpapersToEightBitChannels(directory: self.directory + "/missing") }, 0)
    }
}
