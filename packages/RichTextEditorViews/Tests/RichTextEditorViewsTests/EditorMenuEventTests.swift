import Foundation
import PlatformServices
import RichTextEditorCore
@testable import RichTextEditorViews
import Testing

private final class MenuClick: PlatformInputEvent {
    let kind: PlatformEventKind = .mouseDown
    let timestamp: TimeInterval = 1
    let hostWindow: PlatformWindow? = nil
    let clickCount = 1, stage = 0
    let isARepeat = false, hasPreciseScrollingDeltas = false
    let characters: String? = nil, charactersIgnoringModifiers: String? = nil
    let scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
    let keyPress: UInt16? = nil
    let modifiers: PlatformModifierFlags = []
    let locationInWindow = CGPoint(x: 32, y: 13)
    let scrollPhase: PlatformScrollPhase = .none, momentumScrollPhase: PlatformScrollPhase = .none
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0
}

@MainActor
struct EditorMenuEventTests {
    private let button = ButtonRef(label: [TextRun(text: "Open")], action: .url("https://example.com"))

    @Test func menusKeepTheOriginalPlatformEvent() throws {
        guard #available(macOS 12, *) else { return }
        let canvas = makeCanvas([para("p", "Text"), .buttonRow(ButtonRowBlock(id: BlockID("row"), buttons: [button]))])
        let row = try #require(canvas.boxes.last as? ButtonRowBox)
        let event = MenuClick()
        var request: RichTextEditorMenuRequest?
        canvas.buttonEditRequested = { _, _, _ in Issue.record("Menu click started editing a button") }
        canvas.menuPresenter = { request = $0 }
        let rect = row.menuButtonCanvasRect()
        let point = CGPoint(x: rect.midX, y: rect.midY)
        #expect(canvas.handleButtonClickIfNeeded(at: point, event: event))
        let menu = try #require(request)
        #expect(menu.event === event)
        menu.pick("center")
        #expect(row.alignment == .center)

        request = nil
        canvas.contextMenuRequested = { _, _, _, input in input === event }
        canvas.presentContextMenu(for: event)
        #expect(request == nil)
        canvas.contextMenuRequested = nil
        canvas.pasteboard = FakePasteboard()
        canvas.presentContextMenu(for: event)
        #expect(request?.event === event)
    }

    @Test func staleInlineEditCannotRemoveAReplacement() throws {
        guard #available(macOS 12, *) else { return }
        let (canvas, start) = canvasWith("Link")
        canvas.selectedGlobalRange = (start, start + 4)
        canvas.makeSelectionInlineButton(with: button)
        let region = try #require(canvas.allLeafRegions().first)
        let rect = try #require(region.layout.selectionRects(start: 0, end: 1).first)
        let point = CGPoint(x: region.canvasOrigin.x + rect.midX, y: region.canvasOrigin.y + rect.midY)
        var finish: ((ButtonRef?) -> Void)?
        canvas.buttonEditRequested = { _, _, done in finish = done }
        #expect(canvas.handleButtonClickIfNeeded(at: point, event: MenuClick()))
        let complete = try #require(finish)
        let replacement = ButtonRef(label: [TextRun(text: "Copy")], action: .copyText("value"))
        canvas.replaceInlineButton(at: start, matching: button, with: replacement)
        complete(nil)
        #expect(runs(canvas, "p").first?.attributes.button == replacement)
    }
}
