import InputDataUI
import LoomCompiler
import LoomCore
import InstantPageRendering
import LoomUI
import RichTextEditorCore
import TelegramCore
import XCTest
@testable import ChatUI
private final class PreviewSurface: InstantPageInlineSurface {
    let view: any LoomPageView
    var height: CGFloat = 0
    var canCopy = false
    var destination: ((String) -> String?)?
    var openUrl: ((InstantPageUrlItem, Bool) -> Void)?
    var buttonTapped: ((InstantPageButton) -> Void)?
    var unsupportedTapped, pressPassed: (() -> Void)?
    var host: ((LoomMediaSlot) -> (any LoomNativeControl)?)?
    init(_ view: any LoomPageView) { self.view = view }
    func media(_ name: Substring) -> [InstantPageMedia] { [] }
    func update(page: InstantPage, theme: InstantPageTheme, width: CGFloat, limit: CGFloat?) -> (height: CGFloat, bottom: CGFloat, cut: CGFloat?)? { height = 19200 / width; return (height, height, nil) }
}
extension ChatHistoryMediaModeTests {
    @available(macOS 12, *)
    private func previewSlot(_ source: String) throws -> LoomMediaSlot {
        let doc = try LoomCompiler.compile("Media(\(String(reflecting: source))).id(\"preview\")")
        return try XCTUnwrap(LoomPlatformView.openPage(document: doc, frame: CGRect(x: 0, y: 0, width: 320, height: 300)).element(withId: "preview")).slot
    }
    @available(macOS 12, *)
    func testAIComposePreviewKeepsItsMeasuredContentWhenReused() throws {
        let context = try makeLoomContext()
        ChatLoomScreens.register()
        let hosted = try LoomPlatformView.openPage(document: LoomCompiler.compile("Spacer()"), frame: .zero), makeSurface = InstantPageInlineHooks.makeSurface
        InstantPageInlineHooks.makeSurface = { _ in PreviewSurface(hosted) }
        defer { InstantPageInlineHooks.makeSurface = makeSurface }
        let modal = try XCTUnwrap(LoomScreens.modal("chat.rich_editor.ai_compose", context: context, native: ["draft": RichMessageDraft(context, nil)]))
        let media = try XCTUnwrap(modal.screen.media)
        let measure = try XCTUnwrap(modal.screen.mediaMeasure)
        let draft: RichMessageDraft = try XCTUnwrap(modal.screen.host())
        _ = draft.page.swap((1, InstantPage(blocks: [.paragraph(.plain("This is a draft preview with enough words to wrap at a narrow width."))], media: [:], isComplete: true, rtl: false, url: "", views: nil)))
        let first = try previewSlot("richTextCompose.preview:1")
        let control = try XCTUnwrap(media(first, { _ in }))
        let rich = try XCTUnwrap(control.view as? any LoomPageView)
        var measuredHeights: [CGFloat] = []
        for width: CGFloat in [320, 94, 320] {
            let measurement = try XCTUnwrap(measure(first, width))
            control.update(first, theme: .light, animated: false)
            let frame = control.frame(for: CGRect(origin: CGPoint(x: 12, y: 30), size: measurement))
            control.view.frame = frame
            XCTAssertTrue(control.view === rich)
            rich.updateNow()
            XCTAssertNotNil(rich.element(withId: "inlineArticle"))
            XCTAssertEqual(frame.origin, CGPoint(x: 12, y: 30))
            XCTAssertEqual(frame.width, width)
            XCTAssertEqual(ceil(frame.height), measurement.height)
            measuredHeights.append(measurement.height)
        }
        XCTAssertEqual(measuredHeights[0], measuredHeights[2])
        XCTAssertGreaterThan(measuredHeights[1], measuredHeights[0])
        let last = rich.frame
        let next = try previewSlot("richTextCompose.preview:2")
        XCTAssertNil(measure(next, 320))
        control.update(next, theme: .light, animated: true)
        XCTAssertEqual(control.frame(for: last), last)
    }

    @available(macOS 12, *)
    func testLegacyInlineButtonPreviewMountsTheLoomPill() throws {
        let label = "Button title: enough text to truncate"
        let first = try previewSlot("richTextButton.preview:url:primary:\(label)")
        let control = try XCTUnwrap(RichTextButtonPreview.control(first, button: .init(label: [], action: .url(""))))
        let loom = try XCTUnwrap(control.view as? any LoomPageView)
        for width: CGFloat in [320, 94, 320] {
            let size = CGSize(width: width, height: 32)
            control.update(first, theme: .light, animated: false)
            loom.setFrameSize(size)
            loom.updateNow()
            let pill = try XCTUnwrap(loom.pageRect(id: "button-preview-pill"))
            let ink = try XCTUnwrap(loom.visualStyle(ofElement: "button-preview-ink"))
            XCTAssertEqual(pill.height, 32)
            XCTAssertEqual(pill.midX, width / 2, accuracy: 0.6)
            XCTAssertEqual(loom.runtime.value(of: "label")?.text, label)
            XCTAssertFalse(ink.text.isEmpty)
            XCTAssertEqual(ink.text == label, width == 320)
            XCTAssertNotNil(loom.pageRect(id: "button-preview-icon"))
        }
        let second = try previewSlot("richTextButton.preview:disabled:link:Unavailable")
        control.update(second, theme: .dark, animated: false)
        loom.updateNow()
        XCTAssertEqual(loom.runtime.value(of: "label")?.text, "Unavailable")
        XCTAssertNil(loom.pageRect(id: "button-preview-fill"))
        XCTAssertNil(loom.pageRect(id: "button-preview-icon"))
        XCTAssertTrue(loom.subviews.isEmpty)
    }
}
