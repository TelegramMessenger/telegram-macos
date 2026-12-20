import XCTest
import TelegramCore
@testable import ShareUI

final class ShareFolderTabTests: XCTestCase {
    func testCustomEmojiKeepsItsFileIdAndFolderAnimationSetting() throws {
        let fileId: Int64 = 5_123_456_789_012_345_678
        let entity = MessageTextEntity(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: fileId))
        for animated in [true, false] {
            let title = ChatFolderTitle(text: "💼", entities: [entity], enableAnimations: animated)
            guard case let .record(tab) = ShareModalLoomLibrary.folderTab(id: 42, title: title, isPremium: true),
                  case let .record(span)? = tab["spans"]?.asList?.first else { return XCTFail("Missing folder emoji") }
            XCTAssertEqual(tab["title"]?.text, title.text)
            XCTAssertEqual(span["emoji"]?.text, animated ? "\(fileId)" : "\(fileId):still")
        }
    }
}
