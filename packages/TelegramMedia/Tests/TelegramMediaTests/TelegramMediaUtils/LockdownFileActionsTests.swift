import Foundation
import XCTest
import Postbox
import TelegramCore
import TelegramTheme
@testable import LockdownMode
@testable import TelegramMedia

final class LockdownFileActionsTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        setMimeTypesFileURL(testMimeTypes)
    }

    override class func tearDown() {
        setMimeTypesFileURL(nil)
        super.tearDown()
    }

    private func file(name: String, mimeType: String = "application/octet-stream") -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: 9001), partialReference: nil, resource: LocalFileMediaResource(fileId: 9001), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }

    func testAFileWithoutANameIsSavedUnderTheDate() throws {
        for type in ["audio/ogg", "video/mp4", "application/x-telegram-nothing"] {
            let nameless = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 9002), partialReference: nil, resource: LocalFileMediaResource(fileId: 9002), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: type, size: nil, attributes: [], alternativeRepresentations: [])
            let saved = try XCTUnwrap(downloadName(nameless)).fileName
            let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}\.[0-9]{2}\.[0-9]{2}\."# + (fileExt(type) ?? "file") + "$"
            XCTAssertNotNil(saved.range(of: pattern, options: .regularExpression), saved)
        }
    }

    func testNeverRefusesDownloadedRiskyFileCopy() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("already downloaded".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        try withLockdownRule(.never) {
            XCTAssertNil(lockdownFileTemporaryCopy(file(name: "attachment.sh"), path: source.path, fileName: "attachment.sh"))
        }
    }

    func testNeverStillAllowsOrdinaryDownloadedFileCopy() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let expected = Data("ordinary attachment".utf8)
        try expected.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        try withLockdownRule(.never) {
            let copy = try XCTUnwrap(lockdownFileTemporaryCopy(file(name: "attachment.txt", mimeType: "text/plain"), path: source.path, fileName: "attachment.txt"))
            defer { try? FileManager.default.removeItem(atPath: copy) }
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: copy)), expected)
        }
    }

    func testDefaultRuleDoesNotGateNewFileActions() throws {
        try withLockdownRule(.ask) {
            let risky = file(name: "attachment.sh")
            XCTAssertEqual(lockdownFileRule(risky, scope: .baseline), .ask)
            XCTAssertEqual(lockdownFileRule(risky, scope: .extended), .allow)
        }
    }

    func testOffDoesNotGateEitherFileScope() throws {
        try withLockdownRule(.never) {
            LockdownMode.isEnabled = false
            let risky = file(name: "attachment.sh")
            XCTAssertEqual(lockdownFileRule(risky, scope: .baseline), .allow)
            XCTAssertEqual(lockdownFileRule(risky, scope: .extended), .allow)
        }
    }

    func testRiskyMIMETypeCannotHideBehindOrdinaryName() throws {
        try withLockdownRule(.never) {
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.txt", mimeType: "text/html")), .never)
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.SVG", mimeType: "image/svg+xml")), .never)
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.txt", mimeType: "text/plain")), .allow)
        }
    }

    func testWarningFollowsTheNameTheFileGetsOnDisk() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("attachment".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let names = ["run.command.", "page.html.", " .command.", "run.command ", "run.command\n", "run.command .", "folder/run.command/", "run.command/ ",
                     String(repeating: "a", count: 112) + ".command " + String(repeating: "x", count: 100)]
        try withLockdownRule(.never) {
            LockdownMode.isEnabled = false
            let copies = try names.map { try XCTUnwrap(lockdownFileTemporaryCopy(file(name: $0), path: source.path, fileName: $0)) }
            LockdownMode.isEnabled = true
            for (name, copy) in zip(names, copies) {
                let saved = try XCTUnwrap(downloadName(file(name: name))).fileName
                if isRiskyFileExtension((saved as NSString).pathExtension.lowercased()) {
                    XCTAssertTrue(needsPreviewWarning(file(name: name)), name.debugDescription)
                }
                if isRiskyFileExtension((copy as NSString).pathExtension.lowercased()) {
                    XCTAssertNil(lockdownFileTemporaryCopy(file(name: name), path: source.path, fileName: name), name.debugDescription)
                }
            }
            XCTAssertTrue(canOpenRiskyFileInLockdown(file(name: "page.html.")))
            XCTAssertFalse(canOpenRiskyFileInLockdown(file(name: "run.command.", mimeType: "text/html")))
        }
    }

    func testANeutralNameHidesNoRiskyExtension() throws {
        for name in ["run\u{378}.command", "a\u{378}.SH", "a.settingcontent-ms", "page\u{378}.html.", "run.command ", "a.ex\u{378}e", "a.txt"] {
            let neutral = (try XCTUnwrap(downloadName(file(name: name))).neutral.fileName as NSString).pathExtension.lowercased()
            let original = (try XCTUnwrap(downloadName(file(name: name))).fileName as NSString).pathExtension.lowercased()
            XCTAssertTrue(neutral == original || neutral.isEmpty, name.debugDescription)
            if isRiskyFileExtension(original) { XCTAssertEqual(neutral, original, name.debugDescription) }
            if isRiskyFileExtension(neutral) { XCTAssertTrue(needsPreviewWarning(file(name: name)), name.debugDescription) }
        }
    }

    #if os(macOS)
    func testAFileWithARefusedNameIsStillCopiedForAnotherApp() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("attachment".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        for (name, expected) in [("a\u{378}.pdf", "file.pdf"), ("a\u{378}.sh", "file.sh"), ("a.p\u{378}df", "file")] {
            let copy = try XCTUnwrap(lockdownFileTemporaryCopy(file(name: name), path: source.path, fileName: name))
            XCTAssertEqual((copy as NSString).lastPathComponent, expected)
            XCTAssertEqual(try String(contentsOfFile: copy, encoding: .utf8), "attachment")
        }
    }
    #endif

    func testNamelessRiskyFilesAreRecognizedByTheirType() throws {
        let risky = ["image/svg+xml", "text/html; charset=utf-8", " Text/HTML ;charset=utf-8", "text/markdown", "text/x-python", "application/x-shellscript", "application/x-desktop", "application/x-executable", "application/x-7z-compressed", "application/vnd.rar", "application/gzip",
                     "application/vnd.android.package-archive", "application/java-archive", "application/x-apple-diskimage", "application/x-msdownload"]
        XCTAssertEqual(risky.filter { !needsPreviewWarning(file(name: "", mimeType: $0)) }, [])
        let ordinary = ["image/webp", "text/plain; charset=utf-8", "image/heic", "video/webm", "video/x-matroska", "audio/flac", "audio/mp4", "application/json", "application/epub+zip"]
        XCTAssertEqual(ordinary.filter { needsPreviewWarning(file(name: "", mimeType: $0)) }, [])
    }

    func testWithoutTheTableATypeIsNotTrusted() throws {
        setMimeTypesFileURL(nil)
        defer { setMimeTypesFileURL(testMimeTypes) }
        try withLockdownRule(.never) {
            XCTAssertEqual(lockdownFileRule(file(name: "attachment.txt", mimeType: "text/html")), .never)
        }
        try withLockdownRule(nil) {
            XCTAssertTrue(needsPreviewWarning(file(name: "", mimeType: "image/svg+xml")))
            XCTAssertFalse(needsPreviewWarning(file(name: "attachment.txt", mimeType: "text/plain")))
        }
    }
}
