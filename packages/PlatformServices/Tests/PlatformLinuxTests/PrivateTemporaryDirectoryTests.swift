import Foundation
import PlatformServices
import XCTest

final class PrivateTemporaryDirectoryTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/"), shared = URL(fileURLWithPath: "/"), earlier: String?

    override func setUpWithError() throws {
        earlier = ProcessInfo.processInfo.environment["TMPDIR"]
        root = FileManager.default.temporaryDirectory.appendingPathComponent("private-temporary-" + UUID().uuidString, isDirectory: true)
        shared = root.appendingPathComponent("shared", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    }

    override func tearDownWithError() throws {
        if let earlier { setenv("TMPDIR", earlier, 1) } else { unsetenv("TMPDIR") }
        try FileManager.default.removeItem(at: root)
    }

    private func mode(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber).intValue
    }

    private func file(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data(name.utf8), attributes: [.posixPermissions: 0o644]))
        return url
    }

    private func start() throws -> URL {
        setenv("TMPDIR", shared.path, 1)
        return try XCTUnwrap(PlatformFiles.usePrivateTemporaryDirectory())
    }

    private var variable: String? { getenv("TMPDIR").map { String(cString: $0) } }

    func testTheTemporaryFolderBecomesOneThatOnlyTheUserOpens() throws {
        let folder = try start()
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL.path, shared.standardizedFileURL.path)
        XCTAssertNotNil(folder.lastPathComponent.range(of: "^telegram-session-[A-Za-z0-9]{6}$", options: .regularExpression))
        XCTAssertEqual(try mode(folder), 0o700)
        XCTAssertEqual(URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path, folder.standardizedFileURL.path)
        XCTAssertEqual(FileManager.default.temporaryDirectory.standardizedFileURL.path, folder.standardizedFileURL.path)
    }

    func testATemporaryFolderOfTheUserAloneStays() throws {
        let folder = try start()
        XCTAssertNil(try PlatformFiles.usePrivateTemporaryDirectory())
        XCTAssertEqual(variable, folder.path)
    }

    func testAMissingTemporaryFolderIsReportedAndLeftAsItIs() {
        let missing = root.appendingPathComponent("missing").path
        setenv("TMPDIR", missing, 1)
        XCTAssertThrowsError(try PlatformFiles.usePrivateTemporaryDirectory())
        XCTAssertEqual(variable, missing)
    }

    func testTheCleanerOfTheSystemFindsTheFolderLocked() throws {
        let descriptor = open(try start().path, O_RDONLY)
        defer { close(descriptor) }
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), -1)
    }

    private func assertClosed(_ names: [String], line: UInt = #line) throws {
        let files = try names.map { try file($0, in: shared) }
        _ = try start()
        for url in files {
            XCTAssertEqual(try mode(url), 0o600, url.lastPathComponent, line: line)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), url.lastPathComponent, line: line)
        }
    }

    func testAPastedPictureOfAnEarlierStartIsClosed() throws {
        try assertClosed(["tg_image_4025337891.jpeg", "tg_image_7.gif", "tg_image_\(UUID().uuidString).tiff"])
    }

    func testAnAvatarOfAnEarlierStartIsClosed() throws {
        try assertClosed(["tg_avatar_12345678901234567.jpg"])
    }

    func testEditorAndScanFilesOfAnEarlierStartAreClosed() throws {
        try assertClosed(["avatar_\(UUID().uuidString).mp4", "avatar_\(UUID().uuidString).jpg", "tgs_\(UUID().uuidString).mp4", "tgs_\(UUID().uuidString).jpg",
                          "edited_\(UUID().uuidString).mp4", "edited_video_\(UUID().uuidString).mp4", "edited_video_4025337891.mp4",
                          "edited_video_stream_7.mp4", "ios_scan_4025337891.pdf", "subject_sticker_-4025337891.webp", "subject_sticker_7.webp"])
    }

    func testASendPreviewOfAnEarlierStartIsClosed() throws {
        try assertClosed(["tg_preview_-5123_42.pdf", "tg_preview_placeholder_17.png"])
    }

    func testASharedPictureOfAnEarlierStartIsClosed() throws {
        try assertClosed(["loom-image-\(UUID().uuidString).png"])
    }

    func testACalendarEventOfAnEarlierStartIsClosed() throws {
        try assertClosed(["telegram_event_\(UUID().uuidString).ics"])
    }

    func testATrimmedVoiceMessageOfAnEarlierStartIsClosed() throws {
        try assertClosed(["voice_trim_\(UUID().uuidString).ogg", "voice_trim_source_\(UUID().uuidString).ogg"])
    }

    func testOnlyTheFolderOfAnEndedStartIsRemoved() throws {
        let running = try start(), names = ["telegram-session-ended1", "telegram-session-unsent", "telegram-session-queued", "telegram-session-start1", "telegram-session-notes", "telegram-session-shared", "tg-photos"]
        for name in names + [running.lastPathComponent] {
            let folder = shared.appendingPathComponent(name), archive = folder.appendingPathComponent("tg_temp_archive_1_2")
            let date = name == "telegram-session-start1" ? Date() : Date(timeIntervalSinceNow: name == "telegram-session-queued" ? -365 * 86_400 : -31 * 86_400)
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            _ = try file("preview", in: folder)
            if name != "telegram-session-unsent" && name != "telegram-session-ended1" { try Data().write(to: archive.appendingPathExtension("account.binding.writing.queued")) }
            try FileManager.default.setAttributes([.posixPermissions: name == "telegram-session-shared" ? 0o755 : 0o700, .modificationDate: date], ofItemAtPath: folder.path)
        }
        XCTAssertEqual(PlatformFiles.queuedMarks(owner: "account").filter { $0.path.contains("queued/") }.count, 1)
        XCTAssertEqual(try Set(names.dropFirst(2) + [running, start()].map(\.lastPathComponent)), try Set(FileManager.default.contentsOfDirectory(atPath: shared.path)))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: shared.appendingPathComponent("telegram-session-queued").path)), ["tg_temp_archive_1_2", "tg_temp_archive_1_2.account.binding.writing.queued"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: running.appendingPathComponent("preview").path))
    }

    func testForeignFilesWithSimilarNamesStayAsTheyWere() throws {
        let names = ["notes.txt", "film.mp4", "\(UUID().uuidString).mp4", "\(UUID().uuidString).png", "tg_image_cat.jpeg", "tg_notes.txt",
                     "tg_avatar_me.jpg", "loom-image-draft.png", "telegram_event_party.ics", "voice_\(UUID().uuidString).ogg", "edited_film.mp4", "avatar_1.jpg", "tgs_pack.jpg",
                     "edited_video_final.mp4", "ios_scan_report.pdf", "subject_sticker_cat.webp",
                     "tg_image_1.jpeg.bak.d"]
        let others = try names.map { try file($0, in: shared) }
        let link = shared.appendingPathComponent("tg_image_1.jpeg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: others[0])
        let folder = shared.appendingPathComponent("tg_image_2.jpeg", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        let twice = try file("twice", in: shared)
        try FileManager.default.linkItem(at: twice, to: shared.appendingPathComponent("tg_image_3.jpeg"))
        _ = try start()
        for url in others + [twice] { XCTAssertEqual(try mode(url), 0o644, url.lastPathComponent) }
        XCTAssertEqual(try mode(folder), 0o755)
    }

    func testNothingWrittenAfterTheStartAppearsInTheSharedFolder() throws {
        let folder = try start()
        let name = UUID().uuidString
        XCTAssertTrue(FileManager.default.createFile(atPath: NSTemporaryDirectory() + "tg_image_1.jpeg", contents: Data([1])))
        try Data([1]).write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name + ".png"), options: .atomic)
        try Data([1]).write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name + ".mp4"))
        try FileManager.default.createDirectory(atPath: NSTemporaryDirectory() + "tg_temp_archive_1", withIntermediateDirectories: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shared.path), [folder.lastPathComponent])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 4)
    }
}
