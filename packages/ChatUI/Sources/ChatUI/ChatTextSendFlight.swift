import PlatformServices; import FoundationUtils
import LoomAppKit
import LoomUI
import TelegramUtils
import InputTextView

struct ChatTextSendFlightSource {
    let contents: CGImage
    let fieldRect: NSRect
    let textRect: NSRect
    let baseline: NSPoint
}

final class ChatTextSendFlight {
    private weak var view: ChatControllerView?

    init(view: ChatControllerView) {
        self.view = view
    }

    var isActive: Bool {
        LoomFlights.isActive(ChatSendFlightIds.text, in: view?.window)
    }

    func finishAll() {
        LoomFlights.cancel(ChatSendFlightIds.text, in: view?.window, animated: false)
    }

    private func window(of view: ChatControllerView) -> Window? {
        guard !Platform.current.accessibility.reduceMotion, !TelegramUtilsHooks.shared.isLite(.animations),
              view.history.documentOffset.y < 20 else { return nil }
        return view.window
    }

    func launchChip(_ source: ChatTextSendFlightSource) {
        finishAll()
        guard let view, let window = window(of: view) else { return }
        launch(in: window, view: view, snapshot: source.contents, field: source.fieldRect, text: source.textRect, baseline: source.baseline)
    }

    func launch(compactSource: Bool = false) {
        finishAll()
        guard let view, let window = window(of: view) else { return }
        let textView = view.inputView.textView
        let scrollView = textView.scrollView
        let fieldView = view.inputView.textFieldContainer
        guard !fieldView.isHidden, !scrollView.bounds.isEmpty, let glyphBaseline = textView.firstGlyphBaselineInEditor else {
            return
        }
        let baseline = textView.windowPoint(fromEditor: glyphBaseline)
        guard let snapshot = textView.caretlessSnapshot() else {
            return
        }
        var fieldBounds = fieldView.bounds
        if compactSource, let usedRect = textView.usedTextRectInEditor {
            let textRect = fieldView.convert(textView.windowRect(fromEditor: usedRect), from: nil)
            let sourceWidth = ceil(textRect.maxX - fieldBounds.minX + 16)
            if sourceWidth > 0 {
                fieldBounds.size.width = min(fieldBounds.width, sourceWidth)
            }
        }
        launch(in: window, view: view, snapshot: snapshot, field: fieldView.convert(fieldBounds, to: nil), text: scrollView.convert(scrollView.bounds, to: nil), baseline: baseline)
    }

    private func launch(in window: Window, view: ChatControllerView, snapshot: CGImage, field: NSRect, text: NSRect, baseline: NSPoint) {
        view.loomHistoryList.list.flightWillLaunch(ChatSendFlightIds.text)
        LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.text, frame: field, snapshot: snapshot, snapshotFrame: text,
                                            anchors: ["baseline": baseline], timeout: ChatSendFlightIds.handOverTimeout), in: window)
    }
}
