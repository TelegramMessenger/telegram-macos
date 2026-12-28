import AppAnalytics
import ChatInputText
import ChatModeTypes
@testable import ChatUI
import TelegramCore
import XCTest

extension ChatHistoryMediaModeTests {
    func testAChatSendsWhatThePickersPick() throws {
        try cardContext { _, peer, chat in
            let picker: any ChatInteractionProtocol = chat, origin = Analytics.shared.unresolvedContext()
            func file(_ id: Int64) -> TelegramMediaFile { localTestFile(id, mime: "image/webp", attributes: []) }
            var sent: [String] = [], created: [Int64] = []
            chat.sendAppFile = { file, silent, _, scheduled, _, _, _ in sent.append("\(file.fileId.id) \(silent) \(scheduled)") }
            picker.sendFile(file(1), silent: true, scheduled: true, analyticsContext: origin)
            picker.sendCreatedSticker(file(2), analyticsContext: origin, request: nil)
            chat.sendCreatedStickerWithAnalytics = { file, _, _ in created.append(file.fileId.id) }
            picker.sendCreatedSticker(file(3), analyticsContext: origin, request: nil)
            chat.update { $0.updatingHeader { $0.peer = peer } }
            chat.sendMedia = { sent += $0.map { "\($0.path) \($0.isFile)" } }
            chat.photoStickerSender?("/cut.webp")
            XCTAssertEqual(sent, ["1 true true", "2 false false", "/cut.webp true"])
            XCTAssertEqual(created, [3])
            picker.appendTextObserved(Updated_ChatTextInputState(string: "hello", attributes: []), selectedRange: nil, analyticsContext: origin)
            XCTAssertEqual(chat.presentation.effectiveInput.inputText, "hello")
        }
    }
}
