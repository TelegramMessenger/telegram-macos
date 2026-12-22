import AppKit
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI
import RichTextEditorCore
import TelegramCore
import XCTest
@testable import ChatUI
extension ChatHistoryMediaModeTests {
    @available(macOS 12, *)
    private func previewElement(_ source: String) throws -> Element {
        let doc = try LoomCompiler.compile("Media(\(String(reflecting: source))).id(\"preview\")")
        return try XCTUnwrap(LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 320, height: 300)).element(id: "preview"))
    }
    @available(macOS 12, *)
    func testAIComposePreviewKeepsItsMeasuredContentWhenReused() throws {
        UITestBootstrap.install()
        let fixture = try sharedCardAccount()
        let context = LoomMediaTestContext(account: fixture.account, accountManager: fixture.accountManager)
        ChatLoomScreens.register()
        let modal = try XCTUnwrap(LoomScreens.modal("chat.rich_editor.ai_compose", context: context, native: ["draft": RichMessageDraft(context, nil)]))
        let media = try XCTUnwrap(modal.screen.media)
        let measure = try XCTUnwrap(modal.screen.mediaMeasure)
        let draft: RichMessageDraft = try XCTUnwrap(modal.screen.host())
        _ = draft.page.swap((1, InstantPage(blocks: [.paragraph(.plain("This is a draft preview with enough words to wrap at a narrow width."))], media: [:], isComplete: true, rtl: false, url: "", views: nil)))
        let first = try previewElement("richTextCompose.preview:1")
        let control = try XCTUnwrap(media(first, { _ in }))
        let rich = try XCTUnwrap(control.view as? LoomView)
        var measuredHeights: [CGFloat] = []
        for width: CGFloat in [320, 94, 320] {
            let measurement = try XCTUnwrap(measure(first, width))
            control.update(first, theme: .light, animated: false)
            let frame = control.frame(for: CGRect(origin: CGPoint(x: 12, y: 30), size: measurement))
            control.view.frame = frame
            XCTAssertTrue(control.view === rich)
            XCTAssertNotNil(rich.runtime.value(of: "articleButtons"))
            XCTAssertEqual(frame.origin, CGPoint(x: 12, y: 30))
            XCTAssertEqual(frame.width, width)
            XCTAssertEqual(ceil(frame.height), measurement.height)
            measuredHeights.append(measurement.height)
        }
        XCTAssertEqual(measuredHeights[0], measuredHeights[2])
        XCTAssertGreaterThan(measuredHeights[1], measuredHeights[0])
        let last = rich.frame
        let next = try previewElement("richTextCompose.preview:2")
        XCTAssertNil(measure(next, 320))
        control.update(next, theme: .light, animated: true)
        XCTAssertEqual(control.frame(for: last), last)

        let inline = try previewElement("richTextCompose.inline:1")
        XCTAssertEqual(measure(inline, 320), CGSize(width: 320, height: 0))
    }

    @available(macOS 12, *)
    func testLegacyInlineButtonPreviewMountsTheLoomPill() throws {
        UITestBootstrap.install()
        let label = "Button title: enough text to truncate"
        let first = try previewElement("richTextButton.preview:url:primary:\(label)")
        let control = try XCTUnwrap(RichTextButtonPreview.control(first, button: .init(label: [], action: .url(""))))
        let loom = try XCTUnwrap(control.view as? LoomView)
        for width: CGFloat in [320, 94, 320] {
            let size = CGSize(width: width, height: 32)
            control.update(first, theme: .light, animated: false)
            loom.setFrameSize(size)
            loom.updateNow()
            let pill = try XCTUnwrap(loom.element(id: "button-preview-pill"))
            let ink = try XCTUnwrap(loom.element(id: "button-preview-ink"))
            XCTAssertEqual(loom.rect(of: pill).height, 32)
            XCTAssertEqual(loom.rect(of: pill).midX, width / 2, accuracy: 0.6)
            XCTAssertEqual(loom.runtime.value(of: "label")?.text, label)
            XCTAssertFalse(ink.style.text.isEmpty)
            XCTAssertEqual(ink.style.text == label, width == 320)
            XCTAssertNotNil(loom.element(id: "button-preview-icon"))
        }
        let second = try previewElement("richTextButton.preview:disabled:link:Unavailable")
        control.update(second, theme: .dark, animated: false)
        loom.updateNow()
        XCTAssertEqual(loom.runtime.value(of: "label")?.text, "Unavailable")
        XCTAssertNil(loom.element(id: "button-preview-fill"))
        XCTAssertNil(loom.element(id: "button-preview-icon"))
        XCTAssertTrue(loom.subviews.isEmpty)
    }
}
