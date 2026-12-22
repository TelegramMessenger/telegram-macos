import Cocoa; import PlatformServices
import LoomAppKit; import PlatformLoom; import FoundationUtils; import TelegramTheme

public final class DetachedWindowControls {
    private static let registry = NSMapTable<Window, DetachedWindowControls>.weakToStrongObjects()

    @discardableResult
    public static func install(on window: Window) -> DetachedWindowControls {
        if let existing = registry.object(forKey: window) { return existing }
        let controls = DetachedWindowControls(window: window)
        registry.setObject(controls, forKey: window)
        return controls
    }

    public static func reservedWidth(in window: PlatformWindow?) -> CGFloat {
        (window as? Window).flatMap { registry.object(forKey: $0)?.reservedWidth } ?? 0
    }
    private weak var window: Window?
    private let glass = Platform.current.glass.group(frame: .zero, flipped: true, spacing: 5)
    private let capsule = Platform.current.glass.surface(palette: presentation.colors, frame: .zero, cornerRadius: DetachedWindowHeaderLayout.height / 2, hasShadow: true, hasBorder: true, tintAlpha: 0.4)
    private var layout: DetachedWindowHeaderLayout?
    private var observers: [NSObjectProtocol] = [], fullScreenTransition = false
    public var reservedWidthChanged: ((CGFloat) -> Void)? { didSet { reservedWidthChanged?(reservedWidth) } }
    private init(window: Window) {
        self.window = window
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let toolbar = NSToolbar(identifier: "detached-window")
        (toolbar.allowsUserCustomization, toolbar.showsBaselineSeparator) = (false, false)
        window.toolbar = toolbar
        if #available(macOS 11.0, *) { window.toolbarStyle = .unified }
        glass.addGhost(capsule)
        place()
        window.set(mouseHandler: { [weak self] event in
            guard let self, let window = self.window, self.startsDrag(event) else { return .rejected }
            (event as? NSEvent).map(window.performDrag)
            return .invoked
        }, with: glass, for: .mouseDown)
        let notifications = NotificationCenter.default
        observers.append(notifications.addObserver(forName: Platform.current.application.notification(.windowWillEnterFullScreen), object: window, queue: .main) { [weak self] _ in
            self?.fullScreenTransition = true
            self?.glass.isHidden = true
            self?.notifyReservedWidth()
        })
        observers.append(notifications.addObserver(forName: Platform.current.application.notification(.windowDidExitFullScreen), object: window, queue: .main) { [weak self] _ in
            self?.fullScreenTransition = false
            self?.glass.isHidden = false
            self?.notifyReservedWidth()
            self?.window?.contentView?.needsLayout = true
        })
    }
    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        window?.remove(object: glass, for: .mouseDown)
        glass.removeFromSuperview()
    }
    private func startsDrag(_ event: PlatformInputEvent) -> Bool {
        guard glass.superview != nil, !glass.isHidden, let frameView = window?.contentView?.superview,
              let hit = frameView.hitTest(frameView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) else { return false }
        return hit === glass || hit.isDescendant(of: glass)
    }

    public var reservedWidth: CGFloat {
        guard let window, let layout, !window.isFullScreen, !fullScreenTransition else { return 0 }
        return layout.reservedWidth
    }

    public func bringToFront() {
        guard let contentView = window?.contentView else { return }
        contentView.addSubview(glass, positioned: .above, relativeTo: nil)
    }
    public func updateTheme(_ theme: PresentationTheme) { capsule.applyPalette(theme.colors) }
    private func place() {
        guard let window, let contentView = window.contentView else { return }
        contentView.superview?.layoutSubtreeIfNeeded()
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        guard let titlebar = buttons.first?.superview else { return }
        let height = window.frame.height
        let topLeft: (NSRect) -> NSRect = { rect in return NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height) }
        let buttonsFrame = buttons.map { $0.convert($0.bounds, to: nil) }.reduce(NSRect.null) { $0.union($1) }
        let layout = DetachedWindowHeaderLayout(buttonsFrame: topLeft(buttonsFrame), titlebarFrame: topLeft(titlebar.convert(titlebar.bounds, to: nil)))
        self.layout = layout
        window.setTrafficLightsInset(layout.buttonsOffset)
        let capsuleFrame = layout.capsuleFrame
        if contentView.isFlipped {
            glass.frame = capsuleFrame
            glass.autoresizingMask = [.maxXMargin, .maxYMargin]
        } else {
            glass.frame = NSRect(x: capsuleFrame.minX, y: contentView.bounds.height - capsuleFrame.maxY, width: capsuleFrame.width, height: capsuleFrame.height)
            glass.autoresizingMask = [.maxXMargin, .minYMargin]
        }
        glass.layout(size: glass.bounds.size)
        glass.setGhostFrame(capsule, frame: glass.bounds, transition: .immediate)
        bringToFront()
        notifyReservedWidth()
    }
    private func notifyReservedWidth() { reservedWidthChanged?(reservedWidth) }
}
