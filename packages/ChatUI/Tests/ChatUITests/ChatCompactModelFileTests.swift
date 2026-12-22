import AppKit
import ChatCore
import ChatHistoryModel
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

private final class StubModelPreviewView: ChatModelPreviewView {
    let slot = LoomViewSlot(NSView())
    var openHandler: (() -> Void)?
    var fetchHandler: (() -> Void)?
    var fallbackHandler: (() -> Void)?
    func open(_ request: ChatModelPreviewOpenRequest) {}
    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: NSColor, foregroundColor: NSColor, isDark: Bool) {}
}

extension ChatHistoryMediaModeTests {
    func testPreviewableModelFileKeepsItsFileRowInsteadOfASummaryBubble() throws {
        ChatModelPreviewHooks.install(ChatModelPreviewHooks(canPreview: { fileName, _, _ in fileName == "ring.stl" }, makeView: { StubModelPreviewView() }))
        try cardContext { _, peer, interaction in
            let model = localTestFile(21, mime: "model/stl", attributes: [.FileName(fileName: "ring.stl")])
            XCTAssertTrue(ChatModelPreviewHooks.canPreview(model))
            let entry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [model]))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
        }
    }
}
