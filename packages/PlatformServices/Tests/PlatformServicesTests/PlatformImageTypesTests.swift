import XCTest
import PlatformServices

final class PlatformImageTypesTests: XCTestCase {
    private let application = Platform.headless().application

    func testImageFormatRestrictionRetriesAndStaysAppliedPerInstance() {
        let app = ImageFormatRestriction(), helper = ImageFormatRestriction()
        var attempts = 0
        func install(_ types: [String]) -> Bool {
            XCTAssertEqual(types, ["public.jpeg", "public.png", "com.compuserve.gif", "public.heic", "public.heif", "org.webmproject.webp", "public.tiff", "com.apple.icns"])
            attempts += 1
            return attempts > 1
        }
        XCTAssertFalse(app.apply(if: false, using: install))
        XCTAssertFalse(app.apply(if: true, using: install))
        XCTAssertTrue(app.apply(if: true, using: install))
        XCTAssertTrue(app.apply(if: true, using: install))
        XCTAssertTrue(app.apply(if: false, using: install))
        XCTAssertEqual(attempts, 2)
        XCTAssertFalse(helper.apply(if: false, using: install))
        XCTAssertTrue(helper.apply(if: true, using: install))
        XCTAssertEqual(attempts, 3)
    }

    func testExtensionsResolveIgnoringCase() {
        let expected = [
            "jpg": "public.jpeg", "JPEG": "public.jpeg", "png": "public.png", "HEIC": "public.heic", "heif": "public.heif",
            "tif": "public.tiff", "tiff": "public.tiff", "gif": "com.compuserve.gif", "WebP": "org.webmproject.webp",
            "bmp": "com.microsoft.bmp", "ico": "com.microsoft.ico", "svg": "public.svg-image", "pdf": "com.adobe.pdf",
            "MOV": "com.apple.quicktime-movie", "mp4": "public.mpeg-4",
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
        XCTAssertTrue(application.typeIdentifier("public.mpeg-4", conformsTo: "public.movie"))
        XCTAssertFalse(application.typeIdentifier("public.mpeg-4", conformsTo: "public.image"))
        XCTAssertTrue(application.typeIdentifier("com.adobe.pdf", conformsTo: "public.data"))
        XCTAssertFalse(application.typeIdentifier("com.adobe.pdf", conformsTo: "public.image"))
        XCTAssertFalse(application.typeIdentifier("public.png", conformsTo: "public.jpeg"))
        XCTAssertFalse(application.typeIdentifier("public.plain-text", conformsTo: "public.image"))
        XCTAssertTrue(application.typeIdentifier("com.example.unknown", conformsTo: "com.example.unknown"))
    }

    func testDesktopMovieTypesRoundTrip() {
        for (ext, type) in [("m4v", "com.apple.m4v-video"), ("mkv", "org.matroska.mkv"),
                            ("webm", "org.webmproject.webm"), ("avi", "public.avi")] {
            XCTAssertEqual(application.typeIdentifier(forFileExtension: ext.uppercased()), type)
            XCTAssertEqual(application.preferredFilenameExtension(forTypeIdentifier: type), ext)
            for parent in ["public.movie", "public.audiovisual-content", "public.data"] {
                XCTAssertTrue(application.typeIdentifier(type, conformsTo: parent), "\(type) → \(parent)")
            }
            XCTAssertFalse(application.typeIdentifier(type, conformsTo: "public.image"), type)
        }
    }

    func testPhotoCopySelectsARepresentationAndUsesItsFileExtension() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pair = ["public.jpeg", "com.apple.quicktime-movie"], live = ["com.apple.live-photo"]
        for (types, name, selected, suffix) in [(pair, "a.qt", pair[1], "qt"), (live + pair, "a.JPG", pair[0], "JPG"),
                                                 (live + [pair[1]], "a", pair[1], "mov"), (["public.image"], "a", "public.image", "jpg"),
                                                 (["public.movie"], "a", "public.movie", "mov"), (["public.png"], "a.jpg", "public.png", "png"),
                                                 (["public.mpeg-4"], "a.mov", "public.mpeg-4", "mp4")] {
            let input = folder.appendingPathComponent(name), bytes = Data([1, 2, 3])
            try bytes.write(to: input)
            let photo = PlatformFilePhoto(typeIdentifiers: types) { type, receive in
                XCTAssertEqual(type, selected); receive(input); return nil
            }
            var result: URL?
            _ = photo.copy(into: folder) { result = $0 }
            let url = try XCTUnwrap(result)
            XCTAssertEqual(url.pathExtension, suffix)
            XCTAssertNotEqual(url, input)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
        let unsupported = PlatformFilePhoto(typeIdentifiers: ["public.plain-text"]) { _, _ in XCTFail("unexpected load"); return nil }
        var replies: [URL?] = []
        XCTAssertNil(unsupported.copy(into: folder) { replies.append($0) })
        XCTAssertEqual(replies, [nil])
    }

    func testReadableTypesAreTheConcreteImageTypes() {
        XCTAssertEqual(application.readableImageTypes, [
            "public.jpeg", "public.png", "public.heic", "public.heif", "public.tiff", "com.compuserve.gif",
            "org.webmproject.webp", "com.microsoft.bmp", "com.microsoft.ico", "public.svg-image",
        ])
    }
}
