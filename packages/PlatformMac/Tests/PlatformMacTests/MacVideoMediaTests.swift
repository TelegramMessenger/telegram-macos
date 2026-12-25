import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacVideoMediaTests: XCTestCase {
    func testAWrittenFilmHasAPreview() throws {
        let media = MacVideoMedia(), size = CGSize(width: 128, height: 96)
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try XCTUnwrap(MacPlatform.makePlatformServices().image(try XCTUnwrap(context.makeImage())))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("film-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try XCTUnwrap(media.makeFrameWriter(url: url, size: size, fps: 30))
        for frame in 0 ..< 6 { XCTAssertTrue(writer.append(picture, atFrame: frame)) }
        XCTAssertTrue(writer.finish(frameCount: 6))

        let preview = try XCTUnwrap(media.previewImage(path: url.path, pathExtension: "", maximumSize: size, seconds: 0.1, openByteSource: nil))
        XCTAssertEqual([preview.width, preview.height], [128, 96])
    }

    func testEveryFrameOfAWrittenFilmIsReadBackAtItsIndex() throws {
        let media = MacVideoMedia(), side = 64, count = 20
        func level(_ index: Int) -> UInt8 { UInt8(20 + index * 10) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("frames-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try XCTUnwrap(media.makeFrameWriter(url: url, size: CGSize(width: side, height: side), fps: 30))
        for index in 0 ..< count {
            let gray = (0 ..< side * side).flatMap { _ -> [UInt8] in [level(index), level(index), level(index), 255] }
            XCTAssertTrue(writer.append(try XCTUnwrap(PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(gray)))), atFrame: index))
        }
        XCTAssertTrue(writer.finish(frameCount: count))
        XCTAssertEqual(AVURLAsset(url: url).duration.seconds, Double(count) / 30, accuracy: 0.001)

        let reader = try XCTUnwrap(media.makeFrameReader(path: url.path, pathExtension: "mp4", targetFps: 30))
        XCTAssertEqual(reader.frameCount, count)
        func shown(_ index: Int) throws -> Int {
            let image = try XCTUnwrap(reader.image(at: index)?.cgImage), context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)[0])
        }
        var levels: [Int] = []
        for index in 0 ..< count { levels.append(try shown(index)) }
        XCTAssertEqual(levels, levels.sorted())
        XCTAssertEqual(Set(levels).count, count)
        XCTAssertEqual(try shown(3), levels[3])
        XCTAssertEqual(try shown(count + 5), levels[count - 1])
    }
}
