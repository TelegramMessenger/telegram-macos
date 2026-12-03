import AppKit

final class ChatNeuralWindowWatch {
    private weak var window: NSWindow?
    private var observer: NSObjectProtocol?
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
    }

    func watch(_ window: NSWindow?) {
        guard window !== self.window || (window != nil && observer == nil) else {
            return
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        self.window = window
        if let window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                self?.changed()
            }
        }
    }

    static func isVisible(_ window: NSWindow?) -> Bool {
        guard let window else {
            return false
        }
        return window.occlusionState.contains(.visible)
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
