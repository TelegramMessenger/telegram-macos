import Foundation
import LoomNavigation
import LoomUI
import PlatformServices
import Strings

final class PortableAuxiliaryWindow: PortableWindow, PlatformAuxiliaryWindow {
    var onClose: (() -> Void)?
    var onEscape: (() -> Void)?
    weak var owner: PlatformWindow?
    let isManagedBySystem = true
    private let kind: PlatformAuxiliaryWindowKind

    init?(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) {
        guard kind != .effect else { return nil }
        self.kind = kind
        super.init(size: contentRect.size)
        (origin, isVisible, isKeyWindow) = (contentRect.origin, false, false)
        self.title = title
        if kind == .media {
            (isBorderless, staysOnTop) = (true, true)
            root.backgroundColor = .black
        }
        closeInterceptor = { [weak self] in self?.asksOwner() == true }
        guard kind == .dialog else { return }
        set(.Escape, nil, with: self) { [weak self] _ in
            guard let escape = self?.onEscape else { return .rejected }
            escape()
            return .invoked
        }
    }

    private func asksOwner() -> Bool {
        guard isVisible, let onClose else { return false }
        kind == .media ? hide() : onClose()
        return true
    }

    override func shownChanged(_ isShown: Bool) {
        super.shownChanged(isShown)
        if !isShown, kind == .media { onClose?() }
    }

    override func willClose() {
        super.willClose()
        if isVisible, kind != .media { onClose?() }
    }

    var content: PlatformHost? {
        get { root.subviews.first }
        set {
            root.subviews.forEach { $0.removeFromSuperview() }
            (newValue as? LoomHostView).map(fill)
        }
    }

    var minimumContentSize: CGSize {
        get { limits.minimum }
        set { limits.minimum = newValue }
    }

    var maximumContentSize: CGSize {
        get { limits.maximum }
        set { limits.maximum = newValue }
    }

    var aspectRatio: CGSize {
        get { limits.aspectRatio }
        set { limits.aspectRatio = newValue }
    }

    var isFloating: Bool {
        get { staysOnTop }
        set { staysOnTop = newValue }
    }

    func frameRect(forContentRect rect: CGRect) -> CGRect { rect }
    func contentRect(forFrameRect rect: CGRect) -> CGRect { rect }
    func setFrame(_ frame: CGRect) { setFrame(frame, display: true) }
    func glide(to frame: CGRect) { if !frame.isEmpty { setFrame(frame) } }

    func screenFrame(_ frame: CGRect) -> CGRect {
        guard let top = Platform.current.screens.primary?.frame.maxY else { return frame }
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }

    override var visibleScreenFrame: CGRect? {
        let screens = Platform.current.screens
        return (screens.screen(for: screenFrame(frame)) ?? screens.main).map { screenFrame($0.visibleFrame) }
    }

    func show(makingKey: Bool) { makingKey ? makeKeyAndOrderFront(nil) : orderFront(nil) }
    func hide() { orderOut(nil) }
    func drag(with event: PlatformInputEvent) { drag() }
}
