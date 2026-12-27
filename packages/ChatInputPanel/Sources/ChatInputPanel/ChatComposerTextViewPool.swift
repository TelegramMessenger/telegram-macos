import Foundation
import InputView
import TelegramTheme
import PlatformServices

enum ChatComposerTextViewPool {
    private static var spare: (view: ChatInputTextView, theme: TelegramPresentationTheme)?
    private static var refillScheduled = false

    static func take(size: NSSize) -> ChatInputTextView? {
        defer {
            spare = nil
            scheduleRefill()
        }
        return spare.flatMap { $0.theme === theme && $0.view.scrollView.frame.size == size ? $0.view : nil }
    }

    private static func scheduleRefill() {
        guard spare == nil, !refillScheduled else { return }
        refillScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            refillScheduled = false
            guard spare == nil else { return }
            guard Platform.current.input.pressedMouseButtons == 0 else { return scheduleRefill() }
            spare = (ChatInputTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 50)), theme)
        }
    }
}
