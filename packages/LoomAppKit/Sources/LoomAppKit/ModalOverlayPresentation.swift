import AppKit

public final class ModalOverlayPresentation {
    private final class OverlayWindow: Window {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    public static func resolve(for requestedWindow: Window) -> ModalOverlayPresentation? {
        if let existing = requestedWindow.modalOverlayPresentation {
            return existing.isClosing ? nil : existing
        }
        let hostWindow: Window?
        let mainWindow: Window
        if let parent = requestedWindow.modalPresentationParent {
            hostWindow = requestedWindow
            mainWindow = parent
        } else {
            mainWindow = requestedWindow
            let keyWindow = NSApp.keyWindow as? Window
            hostWindow = keyWindow?.modalPresentationParent === requestedWindow ? keyWindow : nil
        }
        if let existing = mainWindow.modalOverlayPresentation,
           hostWindow == nil || existing.hostWindow === hostWindow {
            return existing.isClosing ? nil : existing
        }
        guard let hostWindow, hostWindow.isVisible else { return nil }
        return ModalOverlayPresentation(mainWindow: mainWindow, hostWindow: hostWindow)
    }

    public let window: Window
    public private(set) weak var hostWindow: Window?
    public private(set) weak var mainWindow: Window?
    private var observers: [NSObjectProtocol] = []
    private var closeHandler: ((Window) -> Void)?
    private var closingObservers: [UUID: () -> Void] = [:]
    private var isClosing = false

    public init(mainWindow: Window, hostWindow: Window) {
        self.mainWindow = mainWindow
        self.hostWindow = hostWindow
        self.window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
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
        mainWindow.modalOverlayPresentation = self
        window.modalOverlayPresentation = self
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: mainWindow, queue: .main) { [weak self] _ in
                self?.updateFrame()
            })
        }
        for owner in [mainWindow, hostWindow, window] {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: owner, queue: .main) { [weak self, weak owner] _ in
                guard let owner else { return }
                self?.windowWillClose(owner)
            })
        }
    }

    public func contains(_ window: Window) -> Bool {
        return self.window === window || mainWindow === window || hostWindow === window
    }

    public func setCloseHandler(_ close: @escaping (Window) -> Void) {
        closeHandler = close
    }

    public func observeClosing(_ observer: @escaping () -> Void) -> () -> Void {
        let id = UUID()
        closingObservers[id] = observer
        return { [weak self] in
            self?.closingObservers.removeValue(forKey: id)
        }
    }

    private func windowWillClose(_ owner: Window) {
        guard !isClosing else { return }
        isClosing = true
        let observers = Array(closingObservers.values)
        closingObservers.removeAll()
        closeHandler?(owner)
        observers.forEach { $0() }
    }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }

    deinit {
        let wasKey = window.isKeyWindow
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        if wasKey, let hostWindow, hostWindow.isVisible {
            hostWindow.makeKey()
        }
    }

}
