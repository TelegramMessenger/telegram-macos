import Cocoa
import LoomAppKit

final class SettingsSearchKeyboard: NSObject {
    private weak var window: Window?
    private weak var input: NSTextView?

    func activate(in window: Window, input: NSTextView, dismiss: @escaping () -> Void) {
        guard self.window !== window || self.input !== input else { return }
        deactivate()
        self.window = window
        self.input = input
        let activeInput = { [weak self, weak window, weak input] () -> NSTextView? in
            guard let self, let input, self.window === window, self.input === input,
                  window?.firstResponder === input else { return nil }
            return input
        }
        for key in SettingsSearchKeyRoute.keys {
            window.set(handler: { _ in
                switch SettingsSearchKeyRoute(key, isFocused: activeInput() != nil) {
                case .dismiss: dismiss(); return .invoked
                case .editor: return .invokeNext
                case .rejected: return .rejected
                }
            }, with: self, for: key, priority: .modal)
        }
        window.set(responder: activeInput, with: self, priority: .modal)
    }

    func deactivate() {
        window?.removeAllHandlers(for: self)
        window = nil
        input = nil
    }

    deinit {
        deactivate()
    }
}
