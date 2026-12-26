import Foundation
import LoomCore
import TelegramUtils
import XCTest

final class StartStoriesTests: XCTestCase {
    #if os(Windows)
    private static let program = "Telegram.exe"
    #else
    private static let program = "Telegram"
    #endif

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-stories-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let picture = try XCTUnwrap(compressImageToJPEG(LoomPixelImage(width: 64, height: 36, bytesPerRow: 256, pixels: .init(repeating: 200, count: 256 * 36))!, quality: 0.9))
        for name in ["photo.jpg", "photo.png"] { try picture.write(to: folder.appendingPathComponent(name)) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ arguments: [String]) throws -> (status: Int32, texts: Set<String>, log: String) {
        let tree = folder.appendingPathComponent("tree.json"), output = Pipe(), process = Process()
        try? FileManager.default.removeItem(at: tree)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent(Self.program)
        process.arguments = ["--root", folder.appendingPathComponent("root").path, "--day", "--size", "900x700", "--sample", folder.path, "--wait", "9"] + arguments + ["--shot", folder.appendingPathComponent("shot.png").path, "--tree", tree.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path, "TG_OFFLINE_SEED_STORIES": "1"]) { $1 }
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let elements = (try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]) ?? []
        return (process.terminationStatus, Set(elements.compactMap { $0["text"] as? String }), log)
    }

    private func texts(_ arguments: [String]) throws -> Set<String> {
        let result = try run(arguments)
        XCTAssertEqual(result.status, 0, result.log)
        return result.texts
    }

    private let anna = ["--story", "7770100", "--wait", "6"]

    func testTheChatListShowsThePeopleWithStoriesAndNoViewer() throws {
        let page = try texts([])
        XCTAssertTrue(page.contains { $0.hasPrefix("Anna") } && page.contains { $0.hasPrefix("Boris") }, "\(page)")
        XCTAssertFalse(page.contains("A story from the lab"), "the viewer is not open before somebody asks for it")
    }

    func testTheViewerOpensWithTheFirstStoryOfAPerson() throws {
        let page = try texts(anna)
        XCTAssertTrue(page.contains("A story from the lab"), "\(page)")
        XCTAssertFalse(page.contains("The second story"), "\(page)")
    }

    func testRightGoesToTheNextStoryAndLeftBack() throws {
        let next = try texts(anna + ["--key", "right", "--wait", "3"])
        XCTAssertTrue(next.contains("The second story") && !next.contains("A story from the lab"), "\(next)")
        let back = try texts(anna + ["--key", "right", "--wait", "3", "--key", "left", "--wait", "3"])
        XCTAssertTrue(back.contains("A story from the lab") && !back.contains("The second story"), "\(back)")
    }

    func testEscapeClosesTheViewerAndTheChatsAreThereAgain() throws {
        let page = try texts(anna + ["--key", "escape", "--wait", "3"])
        XCTAssertFalse(page.contains("A story from the lab"), "\(page)")
        XCTAssertTrue(page.contains("Archived Chats"), "\(page)")
    }

    func testAFilmStoryOpensWithItsCaption() throws {
        let page = try texts(["--story", "7770101", "--wait", "6"])
        XCTAssertTrue(page.contains("A film from the lab"), "\(page)")
    }
}
