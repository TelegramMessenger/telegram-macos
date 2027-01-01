import AppKit
import SharedCore

final class ModalOverlayPresentation: ModalOverlay {
    private final class OverlayWindow: Window {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    static func resolve(for requested: Window) -> ModalOverlayPresentation? {
        if let existing = requested.modalOverlayPresentation { return existing.isClosing ? nil : existing }
        let parent = requested.modalPresentationParent, key = NSApp.keyWindow as? Window, main = parent ?? requested
        let host = parent != nil ? requested : key?.modalPresentationParent === requested ? key : nil
        if let existing = main.modalOverlayPresentation, host == nil || existing.hostWindow === host { return existing.isClosing ? nil : existing }
        return host.flatMap { $0.isVisible ? ModalOverlayPresentation(mainWindow: main, hostWindow: $0) : nil }
    }

    private let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    private weak var hostWindow: Window?, mainWindow: Window?
    private var observers: [NSObjectProtocol] = [], closeHandler: ((HandlerWindow) -> Void)?, isClosing = false
    var overlay: HandlerWindow { window }
    var main: HandlerWindow? { mainWindow }

    private init(mainWindow: Window, hostWindow: Window) {
        (self.mainWindow, self.hostWindow) = (mainWindow, hostWindow)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.level = hostWindow.level
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.appearance = mainWindow.contentView?.appearance ?? mainWindow.appearance
        window.contentView?.wantsLayer = true
        updateFrame()
        hostWindow.addChildWindow(window, ordered: .above)
        (mainWindow.modalOverlayPresentation, window.modalOverlayPresentation) = (self, self)
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: mainWindow, queue: .main) { [weak self] _ in self?.updateFrame() })
        }
        for owner in [mainWindow, hostWindow, window] {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: owner, queue: .main) { [weak self, weak owner] _ in
                guard let self, let owner, !isClosing else { return }
                isClosing = true
                closeHandler?(owner)
            })
        }
    }

    func covers(_ window: HandlerWindow) -> Bool { [self.window, mainWindow, hostWindow].contains { $0 === window } }
    func onClose(_ close: @escaping (HandlerWindow) -> Void) { closeHandler = close }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }

    deinit {
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        if wasKey, let hostWindow, hostWindow.isVisible { hostWindow.makeKey() }
    }
}
