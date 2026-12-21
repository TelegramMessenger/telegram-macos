import Foundation
import InputView
import TelegramTheme
import PlatformServices

enum ChatComposerTextViewPool {
    private static var spare: (view: ChatInputTextView, theme: TelegramPresentationTheme)?
    private static var refill: Timer?
    private static let spareSize = NSMakeSize(100, 50)

    static func take(size: NSSize) -> ChatInputTextView? {
        defer { scheduleRefill() }
        guard let current = spare else { return nil }
        spare = nil
        guard current.theme === theme, current.view.scrollView.frame.size == size else { return nil }
        return current.view
    }

    private static func scheduleRefill() {
        guard spare == nil, refill == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
            refill = nil
            guard spare == nil else { return }
            guard Platform.current.input.pressedMouseButtons == 0 else { return scheduleRefill() }
            spare = (ChatInputTextView(frame: NSRect(origin: .zero, size: spareSize)), theme)
        }
        RunLoop.main.add(timer, forMode: .default)
        refill = timer
    }
}
