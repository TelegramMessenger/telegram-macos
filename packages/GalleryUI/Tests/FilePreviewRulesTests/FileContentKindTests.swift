import FilePreviewRules
import PlatformTestSupport
import XCTest

final class FileContentKindTests: XCTestCase {
    private let program: [UInt8] = [0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1]
    private let archive = Array("PK\u{3}\u{4}".utf8), document = Array("%PDF-1.7".utf8)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func mismatch(_ content: [UInt8], named name: String?, saved: String? = nil, allowed: Set<String> = []) throws -> FileContentKind? {
        let file = folder.appendingPathComponent(saved ?? name ?? "file")
        try Data(content).write(to: file)
        return fileContentMismatch(path: file.path, fileName: name, allowsExtension: allowed.contains)
    }

    func testANameThatHidesTheContentIsReported() throws {
        for content in [program, Array("\u{7F}ELF\u{2}\u{1}\u{1}\0".utf8)] { XCTAssertEqual(try mismatch(content, named: "photo.jpg"), .executable) }
        for name in ["report.docx", "map.xmind"] { XCTAssertEqual(try mismatch(Array("MZ\0\0".utf8), named: name), .executable, name) }
        XCTAssertEqual(try mismatch(Array("#!/bin/sh".utf8), named: "notes.TXT"), .script)
        for name in ["photo.jpg", "map.xmind.jpg", "invoice.pdf", "macros.dotm"] { XCTAssertEqual(try mismatch(archive, named: name), .archive, name) }
        XCTAssertEqual(try mismatch(document, named: "photo.jpg", saved: "photo.pdf"), .pdf)
    }

    func testAnHonestNameIsNot() throws {
        XCTAssertNil(try mismatch(Array("MZ\0\0".utf8), named: "setup.EXE", allowed: ["exe"]))
        for name in ["report.docx", "boarding.pkpass", "slides.ppsx", "drawing.odg", "comic.cbz", "map.xmind", "page.fig", "app.xd", "book.idml", "part.3mf", "print.xps", "print.oxps", "art.procreate", "art.kra", "art.ora"] { XCTAssertNil(try mismatch(archive, named: name), name) }
        XCTAssertNil(try mismatch(document, named: "a//report.pdf", saved: "report.pdf"))
        XCTAssertNil(try mismatch(Array("plain text".utf8), named: "photo.jpg"))
        XCTAssertNil(try mismatch([0x4d, 0x5a], named: "photo.jpg"))
        XCTAssertNil(fileContentMismatch(path: folder.path + "/missing", fileName: "photo.jpg", allowsExtension: { _ in false }))
    }

    func testAPipeIsNotWaitedFor() {
        XCTAssertFalse(NamedPipe.blocks(in: folder) { _ = fileContentMismatch(path: $0, fileName: "photo.jpg", allowsExtension: { _ in false }) })
    }

    func testANameWithoutAnExtensionIsJudgedByTheSavedFile() throws {
        XCTAssertNil(try mismatch(document, named: "Scan", saved: "Scan.pdf"))
        XCTAssertNil(try mismatch(document, named: nil, saved: "telegram-cloud-document-1.pdf"))
        XCTAssertEqual(try mismatch(program, named: "Scan"), .executable)
        XCTAssertEqual(try mismatch(program, named: "Scan", saved: "Scan.pdf"), .executable)
    }

    func testANameWithRepeatedBackslashesIsJudgedLikeAnyOther() throws {
        for name in ["a\\\\é", "\\\\é", "/\\\\é", "\\\\é/", "🦋\\\\🦋"] {
            XCTAssertNil(try mismatch(document, named: name, saved: "report.pdf"), name)
            XCTAssertEqual(try mismatch(program, named: name, saved: "Scan"), .executable, name)
        }
        XCTAssertNil(try mismatch(document, named: "a\\\\Отчёт.pdf", saved: "report"))
    }
}
