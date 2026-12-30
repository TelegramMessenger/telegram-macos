import Foundation
import LoomCore
import TelegramUtils
import XCTest

final class StartStoriesTests: FolderTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        let picture = try XCTUnwrap(compressImageToJPEG(LoomPixelImage(width: 64, height: 36, bytesPerRow: 256, pixels: .init(repeating: 200, count: 256 * 36))!, quality: 0.9))
        for name in ["photo.jpg", "photo.png"] { try picture.write(to: folder.appendingPathComponent(name)) }
    }

    private func texts(_ arguments: [String] = []) throws -> Set<String> {
        let result = try run(["--day", "--size", "900x700", "--sample", folder.path, "--wait", "9"] + arguments, environment: ["TG_OFFLINE_SEED_STORIES": "1"])
        XCTAssertEqual(result.status, 0, result.log)
        return texts(result.elements)
    }

    private let anna = ["--story", "7770100", "--wait", "6"]

    func testTheChatListShowsThePeopleWithStoriesAndNoViewer() throws {
        let page = try texts()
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
