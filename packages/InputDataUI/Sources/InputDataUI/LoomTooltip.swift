import Foundation
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices; import FoundationUtils; import Colors

public enum LoomTooltip {
    static let screenId = "app.tooltip"

    #if DEBUG
    public static var onShow: ((InteractionContentAnchor.Region, String, LoomTextAlignment) -> Void)?
    #endif
    fileprivate static let hints = NSMapTable<AnyObject, Hint>.weakToStrongObjects()
    private static var vacated: VacatedArea?

    public static func install() { LoomScreenSource.bundled(id: screenId, bundle: .module).prepareDocumentOffMain() }

    public static func show(at region: InteractionContentAnchor.Region, text: String, markdown: Bool = false, openLink: @escaping (Any) -> Void = { _ in }, button: (String, () -> Void)? = nil, maxWidth: CGFloat = 350, pointsAtMouse: Bool = false, offset: NSPoint = .zero, timeout: Double = 3, secondsLeft: Int32 = 0, alignment: LoomTextAlignment = .center) {
        #if DEBUG
        if let onShow { return onShow(region, text, alignment) }
        #endif
        guard let window = region.view.window as? HandlerWindow, let content = region.view.window?.contentView, let hint = hints.object(forKey: window) ?? Hint(content.bounds) else { return }
        hints.setObject(hint, forKey: window)
        (hint.button, hint.openLink) = (button?.1, openLink)
        let page = hint.screen.platformView
        page.setFrameSize(content.bounds.size)
        page.isHidden = false
        if content.subviews.last !== page { content.addSubview(page) }
        let anchor = region.view.convert(region.rect, to: page), pointer = page.convert(window.pointerLocation, from: nil)
        hint.screen.handle("open", [.record([
            "text": .string(text), "markdown": .bool(markdown), "button": .string(button?.0 ?? ""), "maxWidth": .double(Double(maxWidth)),
            "align": .string(alignment == .leading ? "left" : alignment == .trailing ? "right" : "center"), "seconds": .double(timeout), "left": .int(Int(secondsLeft)),
            "at": ["x": .double(anchor.minX), "y": .double(anchor.minY), "width": .double(anchor.width), "height": .double(anchor.height)],
            "point": pointsAtMouse ? .double(pointer.x) : .null, "gap": .double(offset.y)
        ])])
        page.updateNow()
        hint.watch(window, region.view)
    }

    static func follows(hovering: Bool, at region: InteractionContentAnchor.Region) -> Bool {
        guard let window = region.view.window as? HandlerWindow else { return hovering }
        if hovering { return vacated?.holdsPointer(of: window) != true }
        let area = region.view.convert(region.rect, to: nil)
        if area.contains(window.pointerLocation) {
            vacated = VacatedArea(area, in: window) { vacated = nil }
            hints.object(forKey: window)?.close()
        }
        return false
    }
}

private final class VacatedArea {
    private let area: NSRect
    private weak var window: HandlerWindow?

    init(_ area: NSRect, in window: HandlerWindow, left: @escaping () -> Void) {
        (self.area, self.window) = (area, window)
        for kind: PlatformEventKind in [.mouseMoved, .mouseDragged] {
            window.set(kind, with: self, priority: .supreme) { event in
                if !area.contains(event.locationInWindow) { left() }
                return .rejected
            }
        }
    }

    func holdsPointer(of window: HandlerWindow) -> Bool { self.window === window && area.contains(window.pointerLocation) }
}

private final class Hint {
    let screen: LoomEmbeddedScreen
    var button: (() -> Void)?, openLink: ((Any) -> Void)?
    private var anchorLeaves: PlatformObservation?, skipsMouseUp = false
    private weak var window: HandlerWindow?

    init?(_ frame: CGRect) {
        guard let environment = InputDataUIHooks.loomEnvironment(theme), let screen = LoomEmbeddedScreen(.bundled(id: LoomTooltip.screenId, bundle: .module), environment: environment, account: nil, frame: frame) else { return nil }
        self.screen = screen
        let page = screen.platformView
        page.allowsHitTest = { [weak page] in page?.pageRect(id: "content")?.contains($0) == true }
        screen.onEvent = { [weak self] name, args in
            switch name {
            case "button": self?.button?()
            case "link": if let target = args.first?.asString, target.utf8.count <= 2048 { self?.openLink?(target) }
            case "timeout": self?.close()
            case "closed": self?.hide()
            default: break
            }
        }
    }

    func watch(_ window: HandlerWindow, _ anchor: LoomPlatformView) {
        skipsMouseUp = self.window != nil || Platform.current.input.pressedMouseButtons & 1 != 0
        self.window?.removeAllHandlers(for: self)
        self.window = window
        anchorLeaves = anchor.observeHostWindow { [weak self] in if $0 == nil { self?.close() } }
        window.set(.mouseUp, with: self, priority: .supreme) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.skipsMouseUp { self.close() }
                self.skipsMouseUp = false
            }
            return .rejected
        }
        window.set(.scroll, with: self, priority: .supreme) { [weak self] _ in self?.close(animated: false); return .rejected }
        window.set(.All, nil, with: self, priority: .supreme) { [weak self] _ in self?.close(animated: false); return .rejected }
    }

    func close(animated: Bool = true) {
        guard let window else { return }
        anchorLeaves = nil
        window.removeAllHandlers(for: self)
        self.window = nil
        screen.handle("close", [.bool(animated)])
    }

    private func hide() {
        (button, openLink) = (nil, nil)
        #if DEBUG
        let page = screen.platformView
        if let window = page.window { LoomTooltip.hints.removeObject(forKey: window) }
        page.removeFromSuperview()
        #else
        screen.platformView.isHidden = true
        #endif
    }
}
