import XCTest
import PlatformServices

final class PlatformImageTypesTests: XCTestCase {
    private let application = Platform.headless().application

    func testExtensionsResolveIgnoringCase() {
        let expected = [
            "jpg": "public.jpeg", "JPEG": "public.jpeg", "png": "public.png", "HEIC": "public.heic", "heif": "public.heif",
            "tif": "public.tiff", "tiff": "public.tiff", "gif": "com.compuserve.gif", "WebP": "org.webmproject.webp",
            "bmp": "com.microsoft.bmp", "ico": "com.microsoft.ico", "svg": "public.svg-image", "pdf": "com.adobe.pdf",
        ]
        for (name, type) in expected { XCTAssertEqual(application.typeIdentifier(forFileExtension: name), type, name) }
        for name in ["", "zip", "txt", ".png", "public.png"] { XCTAssertNil(application.typeIdentifier(forFileExtension: name), name) }
    }

    func testTypesConformToThemselvesAndTheirParents() {
        for type in application.readableImageTypes {
            XCTAssertTrue(application.typeIdentifier(type, conformsTo: type), type)
            XCTAssertTrue(application.typeIdentifier(type, conformsTo: "public.image"), type)
            XCTAssertTrue(application.typeIdentifier(type, conformsTo: "public.data"), type)
            XCTAssertFalse(application.typeIdentifier("public.image", conformsTo: type), type)
        }
        XCTAssertTrue(application.typeIdentifier("com.adobe.pdf", conformsTo: "public.data"))
        XCTAssertFalse(application.typeIdentifier("com.adobe.pdf", conformsTo: "public.image"))
        XCTAssertFalse(application.typeIdentifier("public.png", conformsTo: "public.jpeg"))
        XCTAssertFalse(application.typeIdentifier("public.plain-text", conformsTo: "public.image"))
        XCTAssertTrue(application.typeIdentifier("com.example.unknown", conformsTo: "com.example.unknown"))
    }

    func testReadableTypesAreTheConcreteImageTypes() {
        XCTAssertEqual(application.readableImageTypes, [
            "public.jpeg", "public.png", "public.heic", "public.heif", "public.tiff", "com.compuserve.gif",
            "org.webmproject.webp", "com.microsoft.bmp", "com.microsoft.ico", "public.svg-image",
        ])
    }
}
