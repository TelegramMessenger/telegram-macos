import XCTest
import InputView
@testable import PreviewSenderUI

final class PreviewSenderCaptionRestorationTests: XCTestCase {
    private let original = ChatTextInputState(inputText: "A")
    private let edited = ChatTextInputState(inputText: "AB")

    private func restored(_ caption: ChatTextInputState?, currentInput: ChatTextInputState = ChatTextInputState()) -> ChatTextInputState? {
        previewSenderInputToRestore(
            original: original,
            currentInput: currentInput,
            initialCaption: original.withUpdatedRange(0..<0),
            captionAfterLastRemoval: caption
        )
    }

    func testRemovingLastAttachmentKeepsEditsIncludingDeletion() {
        XCTAssertEqual(restored(edited), edited)
        XCTAssertEqual(restored(ChatTextInputState()), ChatTextInputState())
    }

    func testFormattingChangeKeepsCaptionAndSelection() {
        let bold = ChatTextInputState(inputText: "A", selectionRange: 0..<1, attributes: [.bold(0..<1)])
        XCTAssertEqual(restored(bold), bold)
    }

    func testMovingCaretAlonePreservesOriginalSelection() {
        XCTAssertEqual(restored(original.withUpdatedRange(0..<0)), original)
    }

    func testDiscardRestoresOriginal() {
        XCTAssertEqual(restored(nil), original)
    }

    func testNewerInputSurvivesRemovalAndDiscard() {
        let newer = ChatTextInputState(inputText: "new draft")
        XCTAssertNil(restored(edited, currentInput: newer))
        XCTAssertNil(restored(nil, currentInput: newer))
    }

    func testCaptionWithNoPreviousText() {
        let empty = ChatTextInputState()
        XCTAssertEqual(previewSenderInputToRestore(
            original: empty, currentInput: empty, initialCaption: empty, captionAfterLastRemoval: edited
        ), edited)
    }

    func testSuppliedCaptionWithoutTransferredInput() {
        let initial = original.withUpdatedRange(0..<0)
        XCTAssertEqual(previewSenderInputToRestore(
            original: nil, currentInput: ChatTextInputState(), initialCaption: initial, captionAfterLastRemoval: original
        ), original)
        XCTAssertNil(previewSenderInputToRestore(
            original: nil, currentInput: ChatTextInputState(), initialCaption: initial, captionAfterLastRemoval: nil
        ))
    }
}
