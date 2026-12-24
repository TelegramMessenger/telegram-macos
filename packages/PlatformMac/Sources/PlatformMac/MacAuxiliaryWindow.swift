import AppKit
import PlatformServices

class MacAuxiliaryWindow: NSPanel, NSWindowDelegate, PlatformAuxiliaryWindow {
    var onClose: (() -> Void)?
    var onEscape: (() -> Void)?
    var onFrameChange: (() -> Void)?
    var onResizeEnd: (() -> Void)?

    static func make(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) -> MacAuxiliaryWindow {
        let window: MacAuxiliaryWindow
        switch kind {
        case .panel:
            window = MacAuxiliaryWindow(contentRect: contentRect, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        case .dialog:
            window = MacDialogWindow(contentRect: contentRect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        case .window:
            window = MacAuxiliaryWindow(contentRect: contentRect, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        case .effect:
            window = MacEffectWindow(contentRect: contentRect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        case .media:
            window = MacMediaWindow(contentRect: contentRect, styleMask: [.resizable, .nonactivatingPanel], backing: .buffered, defer: true)
        }
        window.title = title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.delegate = window
        return window
    }

    var content: PlatformHost? {
        get { contentHost }
        set { contentView = nativeHost(newValue) }
    }

    var minimumContentSize: CGSize {
        get { contentMinSize }
        set { contentMinSize = newValue }
    }

    var maximumContentSize: CGSize {
        get { contentMaxSize }
        set { contentMaxSize = newValue }
    }

    var isFloating: Bool {
        get { level == .floating }
        set { level = newValue ? .floating : .normal }
    }

    var owner: PlatformWindow? {
        get { parent }
        set {
            parent?.removeChildWindow(self)
            (newValue as? NSWindow)?.addChildWindow(self, ordered: .above)
        }
    }

    func setFrame(_ frame: CGRect) { setFrame(frame, display: true) }
    func glide(to frame: CGRect) { setFrame(frame, display: true, animate: true) }
    func show(makingKey: Bool) { makingKey ? makeKeyAndOrderFront(nil) : orderFront(nil) }
    func hide() { orderOut(nil) }
    func drag(with event: PlatformInputEvent) { (event as? NSEvent).map(performDrag) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let onClose else { return true }
        onClose()
        return false
    }

    func windowDidMove(_ notification: Notification) { onFrameChange?() }
    func windowDidResize(_ notification: Notification) { onFrameChange?() }
    func windowDidEndLiveResize(_ notification: Notification) { onResizeEnd?() }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard screen != nil || !NSScreen.screens.isEmpty else { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}

final class MacDialogWindow: MacAuxiliaryWindow {
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, let onEscape { onEscape(); return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

final class MacMediaWindow: MacAuxiliaryWindow {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backing, defer: flag)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        level = .modalPanel
        isMovableByWindowBackground = true
        backgroundColor = .clear
    }

    override var isResizable: Bool { true }
    override func animationResizeTime(_ frame: CGRect) -> TimeInterval { 0.2 }
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        onClose?()
    }
}

final class MacEffectWindow: MacAuxiliaryWindow {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        ignoresMouseEvents = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
