import AppKit
import LoomUI
import PlatformServices

public final class PassThroughWindow: Window {
    public var closeRequest: (() -> Void)?
    public var passesAccessibility: ((CGPoint) -> Bool)?
    public var scrollRoute: ((PlatformInputEvent) -> Bool)?

    public init(frame: CGRect, title: String) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canHide = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        self.title = title
        _canBecomeKey = false
        _canBecomeMain = false
        ignoresMouseEvents = true
        contentView?.wantsLayer = true
        setFrame(frame, display: false)
    }

    public var displayFrame: CGRect? { screen?.frame }

    public var displayRate: Int? {
        guard #available(macOS 12.0, *) else { return nil }
        return screen?.maximumFramesPerSecond
    }

    public func follow(_ appearance: PlatformAppearance) { self.appearance = appearance.nsAppearance }

    public func place(_ frame: CGRect, contentOrigin: CGPoint, display: Bool) {
        setFrame(frame, display: display)
        contentView?.setBoundsOrigin(contentOrigin)
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, scrollRoute?(event) == true { return }
        super.sendEvent(event)
    }

    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard passesAccessibility?(point) == true else { return super.accessibilityHitTest(point) }
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: windowNumber)
        guard let below = NSApp.window(withWindowNumber: number), below !== self else { return nil }
        return below.accessibilityHitTest(point)
    }

    public func keyDownInFirstResponder(_ event: PlatformInputEvent) -> Bool {
        guard let responder = firstResponder, let event = event as? NSEvent else { return false }
        responder.keyDown(with: event)
        return true
    }

    public override func close() {
        guard let closeRequest else { return super.close() }
        closeRequest()
    }

    public override func performClose(_ sender: Any?) { close() }
}

public extension PlatformWindow {
    var openMenuFrames: [CGRect] {
        let hosts = contentHost?.subhosts ?? []
        return hosts.filter { ($0.subhosts.first as? NSUserInterfaceItemIdentification)?.identifier == LoomMenuPanel.identifier }
            .map { convertToScreen($0.rect($0.bounds, toHost: nil)) }
    }
}
