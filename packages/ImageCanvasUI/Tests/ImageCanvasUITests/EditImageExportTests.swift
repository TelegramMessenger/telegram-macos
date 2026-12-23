import AppKit
@testable import ImageCanvasUI
import XCTest

final class EditImageExportTests: XCTestCase {
    private func image(space: CFString) throws -> CGImage {
        try XCTUnwrap(editImageCanvasGenerateImage(CGSize(width: 24, height: 12), colorSpace: CGColorSpace(name: space)) { size, context in
            context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
        })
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

    func testExportToAMissingDirectoryFails() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(try editImageExportToTemp(image(space: CGColorSpace.sRGB), directory: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
