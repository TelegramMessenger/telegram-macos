import AppKit
import LoomCore
import LoomUI

public final class LoomPluginSurfaceView: NSView {
    public static let chromeHeight: CGFloat = 44
    let chrome: LoomView
    let content = NSView()
    let pluginView: LoomView
    let session: LoomPluginSession
    var onClose: (() -> Void)?

    init(session: LoomPluginSession, pluginView: LoomView, chrome: LoomView) {
        self.session = session
        self.pluginView = pluginView
        self.chrome = chrome
        super.init(frame: NSRect(x: 0, y: 0, width: pluginView.frame.width, height: pluginView.frame.height + Self.chromeHeight))
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.addSubview(pluginView)
        addSubview(content)
        addSubview(chrome)
        chrome.onEmit = { [weak self] action, _ in
            if action == "close" { self?.onClose?() }
        }
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { false }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if subview !== chrome, chrome.superview === self { addSubview(chrome, positioned: .above, relativeTo: nil) }
    }

    public override func layout() {
        super.layout()
        let height = min(Self.chromeHeight, bounds.height)
        chrome.frame = NSRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
        content.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - height))
        pluginView.frame = content.bounds
    }

    func retheme(_ theme: LoomTheme) {
        pluginView.update(theme: session.uiContext(theme: theme))
        chrome.update(theme: LoomUIContext(theme: theme, localize: { $0 }))
    }

    public var badgeText: String? { chrome.element(id: "badge-text")?.style.text }
}

public final class LoomPluginPage {
    public let title: String
    public let view: LoomPluginSurfaceView
    public var onDismiss: (() -> Void)?
    private(set) var closed = false

    init(title: String, view: LoomPluginSurfaceView) {
        self.title = title
        self.view = view
    }

    public func close() { view.onClose?() }

    func finish() {
        guard !closed else { return }
        closed = true
        view.onClose = nil
        view.removeFromSuperview()
        let dismiss = onDismiss
        onDismiss = nil
        dismiss?()
    }
}

final class LoomPluginModal: NSObject, NSWindowDelegate {
    static let maximum = NSSize(width: 640, height: 720)
    static let preferred = NSSize(width: 440, height: 520)

    let window: LoomPluginModalWindow
    let surface: LoomPluginSurfaceView
    private weak var parent: NSWindow?
    var onClose: (() -> Void)?

    static func size(within parent: NSRect) -> NSSize {
        NSSize(width: max(320, min(preferred.width, maximum.width, parent.width * 0.9)).rounded(),
               height: max(240, min(preferred.height, maximum.height, parent.height * 0.9)).rounded())
    }

    init(surface: LoomPluginSurfaceView, title: String, parent: NSWindow) {
        self.surface = surface
        self.parent = parent
        let size = surface.frame.size
        let origin = NSPoint(x: (parent.frame.midX - size.width / 2).rounded(), y: (parent.frame.midY - size.height / 2).rounded())
        window = LoomPluginModalWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable],
                                       backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentMinSize = size
        window.contentMaxSize = Self.maximum
        window.delegate = self
        window.contentView = surface
        window.onEscape = { [weak self] in self?.onClose?() }
        surface.onClose = { [weak self] in self?.onClose?() }
        let centered = NSPoint(x: (parent.frame.midX - window.frame.width / 2).rounded(),
                               y: (parent.frame.midY - window.frame.height / 2).rounded())
        window.setFrameOrigin(centered)
    }

    func show() {
        parent?.addChildWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        if let onClose { onClose() } else { finish() }
    }

    func finish() {
        onClose = nil
        surface.onClose = nil
        window.onEscape = nil
        window.delegate = nil
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { onClose?(); return false }
}

final class LoomPluginModalWindow: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, let onEscape {
            onEscape()
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard screen != nil || !NSScreen.screens.isEmpty else { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}
