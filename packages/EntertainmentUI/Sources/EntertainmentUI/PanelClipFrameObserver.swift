import AppKit

final class PanelClipFrameObserver {
    private weak var observed: NSView?
    private var token: NSObjectProtocol?

    func update(_ view: NSView?, handler: @escaping () -> Void) {
        guard let view else {
            self.remove()
            return
        }
        if view === self.observed, self.token != nil {
            return
        }
        self.remove()
        self.observed = view
        self.token = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil, using: { _ in
            handler()
        })
    }

    func remove() {
        if let token = self.token {
            NotificationCenter.default.removeObserver(token)
        }
        self.token = nil
        self.observed = nil
    }

    deinit {
        self.remove()
    }
}
