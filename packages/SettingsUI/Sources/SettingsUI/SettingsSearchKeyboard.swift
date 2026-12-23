import Foundation
import LoomAppKit

final class SettingsSearchKeyboard: NSObject {
    private weak var window: Window?
    private weak var input: LoomHost?
    private var generation = 0

    func activate(in window: Window, input: LoomHost, dismiss: @escaping () -> Void) {
        guard self.window !== window || self.input !== input else { return }
        deactivate()
        self.window = window
        self.input = input
        let activeInput = { [weak self, generation] () -> LoomHost? in
            guard let self, self.generation == generation, let input = self.input else { return nil }
            return self.window?.focusTarget === input ? input : nil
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
        window.set(responder: { activeInput()?.appKitView }, with: self, priority: .modal)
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
