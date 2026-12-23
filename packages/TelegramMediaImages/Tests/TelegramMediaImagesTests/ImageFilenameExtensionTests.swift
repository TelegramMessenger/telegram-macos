import XCTest
@testable import TelegramMediaImages

final class ImageFilenameExtensionTests: XCTestCase {
    func testStandardAndExtendedImageTypes() {
        XCTAssertEqual(imageFilenameExtension(for: "public.jpeg", fallback: "bin"), "jpeg")
        XCTAssertEqual(imageFilenameExtension(for: "public.png", fallback: "bin"), "png")
        XCTAssertEqual(imageFilenameExtension(for: "public.heif-standard", fallback: "bin"), "heif")
        XCTAssertEqual(imageFilenameExtension(for: "public.jpeg-xl", fallback: "bin"), "jxl")
        XCTAssertEqual(imageFilenameExtension(for: "public.heics", fallback: "bin"), "heics")
        XCTAssertEqual(imageFilenameExtension(for: "org.khronos.ktx2", fallback: "bin"), "ktx2")
        XCTAssertEqual(imageFilenameExtension(for: "org.nema.dicom", fallback: "bin"), "dcm")
        XCTAssertEqual(imageFilenameExtension(for: "PUBLIC.JPEG-XL", fallback: "bin"), "jxl")
    }

    func testRawTypesAndFallback() {
        XCTAssertEqual(imageFilenameExtension(for: "com.canon.cr3-raw-image", fallback: "bin"), "cr3")
        XCTAssertEqual(imageFilenameExtension(for: "com.nikon.raw-image", fallback: "bin"), "nef")
        XCTAssertEqual(imageFilenameExtension(for: "com.fuji.raw-image", fallback: "bin"), "raf")
        XCTAssertEqual(imageFilenameExtension(for: "com.olympus.or-raw-image", fallback: "bin"), "orf")
        XCTAssertEqual(imageFilenameExtension(for: "com.hasselblad.3fr-raw-image", fallback: "bin"), "3fr")
        XCTAssertEqual(imageFilenameExtension(for: "com.dxo.raw-image", fallback: "bin"), "dxo")
        XCTAssertEqual(imageFilenameExtension(for: "com.nikon.nef-raw-image", fallback: "jpeg"), "jpeg")
        XCTAssertEqual(imageFilenameExtension(for: "com.example.unknown", fallback: "jpeg"), "jpeg")
    }
}
