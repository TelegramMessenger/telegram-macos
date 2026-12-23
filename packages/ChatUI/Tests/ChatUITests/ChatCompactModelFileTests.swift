import Foundation
import ChatCore
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testPreviewableModelFileKeepsItsFileRowInsteadOfASummaryBubble() throws {
        ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, _, _ in fileName == "ring.stl" }))
        try cardContext { _, peer, interaction in
            let model = localTestFile(21, mime: "model/stl", attributes: [.FileName(fileName: "ring.stl")])
            XCTAssertTrue(ChatModelPreviewHooks.canPreview(model))
            let entry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [model]))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
        }
    }
}
