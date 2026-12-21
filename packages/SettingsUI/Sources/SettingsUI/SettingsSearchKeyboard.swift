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
        window.set(escape: { _ in
            guard activeInput() != nil else { return .rejected }
            dismiss()
            return .invoked
        }, with: self, priority: .modal)
        let routeArrow: (NSEvent) -> KeyHandlerResult = { _ in activeInput() == nil ? .rejected : .invokeNext }
        window.set(handler: routeArrow, with: self, for: .LeftArrow, priority: .modal)
        window.set(handler: routeArrow, with: self, for: .RightArrow, priority: .modal)
        window.set(responder: activeInput, with: self, priority: .modal)
    }

    func deactivate() {
        window?.removeAllHandlers(for: self)
        window?.removeObserver(for: self)
        window = nil
        input = nil
    }

    deinit {
        deactivate()
    }
}
