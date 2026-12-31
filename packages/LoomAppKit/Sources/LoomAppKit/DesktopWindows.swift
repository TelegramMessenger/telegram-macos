import AppKit
import LoomApp

extension Window: DesktopWindow {
    public var isPutAway: Bool { isMiniaturized }
    public func deliver(_ event: LoomInputEvent) { (event as? NSEvent).map { sendEvent($0) } }
    public func slide(by offset: CGSize) { animator().setFrame(frame.offsetBy(dx: offset.width, dy: offset.height), display: true) }
    public func attach(_ child: DesktopWindow) { (child as? NSWindow).map { addChildWindow($0, ordered: .above) } }
    public func detach(_ child: DesktopWindow) { (child as? NSWindow).map(removeChildWindow) }
    public func makeBrowser(_ frame: CGRect) -> BrowserWindow { BrowserPanel(over: self, frame: frame) }

    public func makeOverlay(_ content: LoomHost?, size: CGSize) -> DesktopWindow {
        let window = Window(contentRect: CGRect(origin: .zero, size: size), styleMask: [], backing: .buffered, defer: true)
        window.backgroundColor = .clear
        if let view = content?.appKitView { window.contentView = view }
        window.contentView?.wantsLayer = true
        return window
    }
}

final class BrowserPanel: Window, BrowserWindow {
    private var hostedSize = CGSize.zero
    private var resized: ((CGSize) -> Void)?
    var staysHidden = true

    override func makeKeyAndOrderFront(_ sender: Any?) { if !staysHidden { super.makeKeyAndOrderFront(sender) } }

    init(over parent: Window, frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.fullSizeContentView, .titled, .borderless, .resizable], backing: .buffered, defer: true)
        minSize = frame.size
        modalInset = 10
        modalPresentationParent = parent
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
    }

    func host(_ content: LoomHost, resized: @escaping (CGSize) -> Void) {
        self.resized = resized
        guard let view = content.appKitView else { return }
        if contentView !== view {
            view.wantsLayer = true
            view.allowedTouchTypes = [.direct]
            contentView = view
        }
        hostedSize = view.bounds.size
        resized(hostedSize)
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        if let size = contentView?.bounds.size, size != hostedSize, let resized {
            hostedSize = size
            resized(size)
        }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(kind)?.isHidden = !isFullScreen }
    }
}
