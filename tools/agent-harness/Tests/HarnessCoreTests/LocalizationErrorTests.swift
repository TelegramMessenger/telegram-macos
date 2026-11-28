import XCTest
@testable import HarnessCore

final class LocalizationErrorTests: XCTestCase {
    func testWrappingKeepsEnglishDiagnosticsAndLocalizedPresentation() {
        let text = CoreL10n.message("agentLink.notConnected", language: "ru")
        let original = HarnessFailure(text, retryable: true)
        let wrapped = HarnessFailure(original as Error, retryable: original.retryable)
        XCTAssertEqual(wrapped.message, "the VM is not running")
        XCTAssertEqual(wrapped.description, original.description)
        XCTAssertEqual(wrapped.localizedMessage, "ВМ не запущена")
        XCTAssertEqual(HarnessMessage.text(wrapped), "ВМ не запущена")
        XCTAssertEqual(HarnessMessage.diagnostic(wrapped), "the VM is not running")
        XCTAssertTrue(wrapped.retryable)
        XCTAssertFalse(HarnessFailure(original as Error).retryable)
    }

    func testClipboardDiagnosticsKeepTheOriginalActionAndStatus() {
        let error = DictationPasteError.pasteboard("open the clipboard", -1)
        XCTAssertEqual(HarnessMessage.diagnostic(error), "Dictator couldn't open the clipboard (status -1)")
    }

    func testReviewWidgetUsesDirectionalLayoutAndKeepsActionProtocol() {
        let html = ReviewCard(text: "A draft").html
        XCTAssertTrue(html.contains(CoreL10n.isRightToLeft ? "<html dir=\"rtl\">" : "<html dir=\"ltr\">"))
        XCTAssertTrue(html.contains("border-inline-start:"))
        XCTAssertTrue(html.contains("class=\"text\" dir=\"auto\""))
        XCTAssertFalse(html.contains("{{DIRECTION}}"))
        XCTAssertTrue(html.contains("data-ask=\"Send it\""))
    }

    func testBuiltInMCPGuideUsesDisplayCopyAndCustomGuideIsPreserved() throws {
        let english = CoreL10n.string("localMCP.files.guide", language: "en")
        var server = MacMCPServer(id: "files", name: "Files", command: "npx", args: [], setupHint: english)
        XCTAssertEqual(server.localizedSetupHint, CoreL10n.tr("localMCP.files.guide"))
        XCTAssertEqual(server.setupHint, english)
        XCTAssertEqual(server.localizedName, CoreL10n.tr("service.files.name"))
        server.setupHint = "My own instructions"
        XCTAssertEqual(server.localizedSetupHint, "My own instructions")
    }
}
