import Foundation
@testable import ImageCanvasUI
import ImageDecodeServer
import ImageDecodeXPC
import LoomCore
import LoomUI
import XCTest

final class EditImageExportTests: XCTestCase {
    private func image(space: CFString) throws -> LoomPixelImage {
        try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 255, count: 24 * 12 * 4), width: 24, height: 12, bytesPerRow: 24 * 4, space: XCTUnwrap(LoomColorSpace(name: space))))
    }

    private func exported(_ image: LoomPixelImage, as type: String) throws -> LoomPixelImage {
        let url = try XCTUnwrap(editImageExportToTemp(image))
        defer { try? FileManager.default.removeItem(at: url) }
        var options = ImageDecodeOptions()
        options.preserveSourceColorSpace = true
        let result = try XCTUnwrap(ImageDecodeResult(ImageDecodeEngine.decode(Data(contentsOf: url), options: options).get(), options: options))
        XCTAssertEqual([url.pathExtension, result.typeIdentifier], [type, "public." + type])
        XCTAssertEqual(result.image.map { [$0.width, $0.height] }, [24, 12])
        return try XCTUnwrap(result.image)
    }

    func testExportKeepsJPEGForStandardImagesAndTIFFForFloatImages() throws {
        XCTAssertFalse(try exported(image(space: LoomColorSpace.displayP3), as: "jpeg").bitmapInfo.contains(.floatComponents))
        let float = try exported(image(space: LoomColorSpace.rommrgb), as: "jpeg")
        XCTAssertTrue(float.bitmapInfo.contains(.floatComponents))
        XCTAssertTrue(try exported(float, as: "tiff").bitmapInfo.contains(.floatComponents))
    }

    func testExportToAMissingDirectoryFails() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(try editImageExportToTemp(image(space: LoomColorSpace.sRGB), directory: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
