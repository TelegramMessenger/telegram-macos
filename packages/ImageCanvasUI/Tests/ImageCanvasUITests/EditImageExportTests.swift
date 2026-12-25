import LoomCore
import PhotoEditing
@testable import ImageCanvasUI
import XCTest

final class EditImageExportTests: XCTestCase {
    #if os(macOS)
    private func image(space: CFString) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: space)), isFloat = CGColorSpaceUsesExtendedRange(space)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (isFloat ? CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue : 0)
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 12, bitsPerComponent: isFloat ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: info))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 12))
        return try XCTUnwrap(context.makeImage())
    }

    func testExportKeepsJPEGForStandardImagesAndTIFFForFloatImages() throws {
        for (space, fileExtension, isFloat) in [(CGColorSpace.displayP3, "jpeg", false), (CGColorSpace.extendedSRGB, "tiff", true)] {
            let url = try XCTUnwrap(editImageExportToTemp(image(space: space)))
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(url.pathExtension, fileExtension)
            let exported = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
            XCTAssertEqual([exported.width, exported.height], [24, 12])
            XCTAssertEqual(exported.bitmapInfo.contains(.floatComponents), isFloat)
        }
    }
    #endif

    func testExportWritesAJPEGOfThePhotosSize() throws {
        let url = try XCTUnwrap(editImageExportToTemp(canvasBitmap(24, 12)))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "jpeg")
        let saved = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(Array(saved.prefix(2)), [0xff, 0xd8])
        let frame = try XCTUnwrap(saved.indices.dropLast(9).first { saved[$0] == 0xff && [0xc0, 0xc2].contains(saved[$0 + 1]) })
        XCTAssertEqual(Array(saved[frame + 5 ..< frame + 9]), [0, 12, 0, 24])
    }

    func testAnExportedPartHasThePixelsOfTheSharedCut() throws {
        let width = 5, height = 3
        let source = (0 ..< UInt8(width * height)).flatMap { (index: UInt8) -> [UInt8] in [index * 16, 255 - index * 16, index * 8, 255] }
        let photo = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(source)))?.cgImage)
        for turn in [nil, .right, .down, .left] as [PhotoCut.Turn?] {
            for isMirrored in [false, true] {
                for crop in [nil, CGRect(x: 1, y: 0, width: 2, height: 3)] {
                    let name = "\(String(describing: turn)) \(isMirrored) \(String(describing: crop))"
                    let cut = try XCTUnwrap(PhotoCut(width: width, height: height, turn: turn, isMirrored: isMirrored, crop: crop), name)
                    let edit = EditedImageData(originalUrl: URL(fileURLWithPath: "/unused"), orientation: turn, isHorizontalFlipped: isMirrored)
                    let drawn = PlatformImage(try XCTUnwrap(edit.composed(photo, crop: crop), name))
                    XCTAssertEqual([drawn.width, drawn.height], [cut.columns, cut.rows], name)
                    let pixels = [UInt8](try XCTUnwrap(drawn.pixels, name).premultipliedRGBA), expected = try XCTUnwrap(cut.pixels(source), name)
                    XCTAssertEqual(pixels.count, expected.count, name)
                    for (value, wanted) in zip(pixels, expected) { XCTAssertEqual(Int(value), Int(wanted), accuracy: 1, name) }
                }
            }
        }
    }

    func testExportToAMissingDirectoryFails() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(try editImageExportToTemp(canvasBitmap(24, 12), directory: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
