import InputDataUI; import Foundation
import LoomCore; import LoomUI; import PlatformServices

final class SettingsSearchKeyboard {
    private weak var window: HandlerWindow?
    private var input: (() -> LoomFocusTarget?)?
    private var generation = 0

    func activate(in window: HandlerWindow, input: @autoclosure @escaping () -> LoomFocusTarget?, submit: @escaping () -> KeyHandlerResult = { .invokeNext }, dismiss: @escaping () -> Void) {
        guard self.window !== window || self.input?() !== input() else { return }
        deactivate()
        self.window = window
        self.input = input
        let activeInput = { [weak self, generation] () -> LoomFocusTarget? in
            guard let self, self.generation == generation, let input = self.input?() else { return nil }
            return self.window?.focusTarget === input ? input : nil
        }
        for key in SettingsSearchKeyRoute.keys {
            window.set(key, nil, with: self, priority: .modal) { _ in
                switch SettingsSearchKeyRoute(key, isFocused: activeInput() != nil) {
                case .dismiss: dismiss(); return .invoked
                case .submit: return submit()
                case .editor: return .invokeNext
                case .rejected: return .rejected
                }
            }
        }
        window.set(responder: activeInput, with: self, priority: .modal, ignoreKeys: [])
    }

    func deactivate() {
        generation &+= 1
        window?.removeAllHandlers(for: self)
        window = nil
        input = nil
    }

    deinit {
        deactivate()
    }
}
