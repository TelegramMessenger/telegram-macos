import Foundation
import TelegramThemeShare
import XCTest

final class MimeTypesTests: XCTestCase {
    private let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../Resources/data/mime-types.txt").standardizedFileURL

    func testAFileWithoutAnExtensionGetsAnOrdinaryOneOrNone() {
        setMimeTypesFileURL(bundled)
        defer { setMimeTypesFileURL(nil) }
        let expected = ["text/plain": "txt", "text/html": "html", "application/rtf": "rtf", "application/vnd.ms-excel": "xls",
                        "application/vnd.ms-powerpoint": "ppt", "audio/mpeg": "mp3", "video/quicktime": "mov", "image/jpeg": "jpg"]
        XCTAssertEqual(expected, Dictionary(uniqueKeysWithValues: expected.keys.compactMap { type in fileExt(type).map { (type, $0) } }))
        XCTAssertNil(fileExt("application/octet-stream"))
        XCTAssertEqual(["mp3", "mov", "txt", "xls"].map { MIMEType($0, isExt: true) }, ["audio/mpeg3", "video/mov", "text/plain", "application/x-msexcel"])
    }

    func testCurrentTypesHaveAnExtensionOfTheirOwn() {
        setMimeTypesFileURL(bundled)
        defer { setMimeTypesFileURL(nil) }
        let expected = ["image/webp": "webp", "image/heic": "heic", "image/heif": "heif", "image/avif": "avif", "image/svg+xml": "svg",
                        "video/webm": "webm", "video/x-matroska": "mkv", "video/3gpp": "3gp",
                        "audio/mp3": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/flac": "flac", "audio/aac": "aac", "audio/opus": "opus", "audio/ogg": "ogg",
                        "application/json": "json", "text/csv": "csv", "text/markdown": "md", "text/vcard": "vcf", "text/calendar": "ics", "application/epub+zip": "epub",
                        "application/vnd.openxmlformats-officedocument.wordprocessingml.document": "docx",
                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": "xlsx",
                        "application/vnd.openxmlformats-officedocument.presentationml.presentation": "pptx",
                        "application/x-7z-compressed": "7z", "application/vnd.rar": "rar", "application/x-rar-compressed": "rar", "application/gzip": "gz",
                        "application/vnd.android.package-archive": "apk", "application/x-msdownload": "exe"]
        for (type, ext) in expected {
            XCTAssertEqual(fileExt(type), ext, type)
        }
    }

    func testSentTypesOfFormatsWithSeveralNamesStayTheSame() {
        setMimeTypesFileURL(bundled)
        defer { setMimeTypesFileURL(nil) }
        XCTAssertEqual(["wav", "mp4", "mkv", "bmp", "gz", "exe", "psd"].map { MIMEType($0, isExt: true) },
                       ["audio/x-wav", "video/mp4", "video/mkv", "image/x-windows-bmp", "application/x-gzip", "application/octet-stream", "application/octet-stream"])
        XCTAssertEqual(["opus", "m4a", "wma", "rar", "yaml", "php", "vcf", "flac"].map { MIMEType($0, isExt: true) },
                       ["audio/ogg", "audio/x-m4a", "video/x-ms-wma", "application/x-rar", "application/x-yaml", "text/php", "text/vcard", "audio/flac"])
    }

    func testBundledMappingsKeepLastEntryInEachDirection() throws {
        let file = bundled
        let text = try String(contentsOf: file, encoding: .utf8)
        var types: [String: String] = [:]
        var extensions: [String: String] = [:]
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let fields = line.components(separatedBy: ":")
            guard fields.count == 2 else {
                continue
            }
            types[fields[0]] = fields[1]
            extensions[fields[1]] = fields[0]
        }
        XCTAssertFalse(extensions.isEmpty)
        setMimeTypesFileURL(file)
        defer { setMimeTypesFileURL(nil) }
        for (ext, type) in types where !ext.isEmpty && ext.lowercased() == ext {
            XCTAssertEqual(MIMEType(ext, isExt: true), type, ext)
        }
        for (type, ext) in extensions where type != "application/octet-stream" {
            XCTAssertEqual(fileExt(type), ext, type)
        }
        let type = try XCTUnwrap(extensions.keys.sorted().first)
        let completed = expectation(description: "MIME lookup completes")
        let subscription = resourceType(mimeType: type).start(next: { ext in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(ext, extensions[type])
        }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 2)
        subscription.dispose()
    }

    func testSeparatorsEmptyFieldsDuplicatesAndCacheReplacement() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let input = "a:x\r\nb:x\u{0B}a:y\u{0C}:z\nempty:\rbroken\na:bad:row\n\nu:o\u{308}\nü:ö"
        try Data(input.utf8).write(to: file)
        setMimeTypesFileURL(file)
        defer {
            setMimeTypesFileURL(nil)
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertEqual(MIMEType("A", isExt: true), "y")
        XCTAssertEqual(MIMEType("b", isExt: true), "x")
        XCTAssertEqual(fileExt("x"), "b")
        XCTAssertEqual(fileExt("y"), "a")
        XCTAssertEqual(fileExt("z"), "")
        XCTAssertEqual(fileExt(""), "empty")
        XCTAssertEqual(fileExt("Ö"), "ü")
        XCTAssertEqual(Array(MIMEType("u", isExt: true).utf8), Array("o\u{308}".utf8))
        XCTAssertEqual(Array(MIMEType("ü", isExt: true).utf8), Array("ö".utf8))
        XCTAssertNil(fileExt("bad"))
        XCTAssertNil(fileExt("bad:row"))
        #if os(macOS)
        XCTAssertEqual(MIMEType("jpeg", isExt: true), "image/jpeg")
        #endif
        XCTAssertEqual(MIMEType("telegram-mime-fixture-unregistered", isExt: true), "application/octet-stream")
        let folder = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(MIMEType(folder.path), "application/zip")
        try Data("new:x".utf8).write(to: file)
        XCTAssertEqual(fileExt("x"), "b")
        setMimeTypesFileURL(file)
        XCTAssertEqual(fileExt("x"), "new")
        XCTAssertNil(fileExt("y"))
    }

    func testAliasesShareLongTypeStorage() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let type = "application/vnd.example.shared"
        let rows = (0..<256).map { "e\($0):\(type)" }
        try Data(rows.joined(separator: "\n").utf8).write(to: file)
        defer {
            setMimeTypesFileURL(nil)
            try? FileManager.default.removeItem(at: file)
        }
        setMimeTypesFileURL(file)
        XCTAssertEqual(fileExt(type), "e255")
        XCTAssertEqual(MIMEType("e0", isExt: true), type)
        #if os(macOS)
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        setMimeTypesFileURL(nil)
        malloc_zone_statistics(nil, &after)
        XCTAssertGreaterThan(Int(before.size_in_use) - Int(after.size_in_use), rows.count * MemoryLayout<String>.stride)
        XCTAssertLessThan(Int(before.blocks_in_use) - Int(after.blocks_in_use), rows.count / 2)
        #endif
    }
}
