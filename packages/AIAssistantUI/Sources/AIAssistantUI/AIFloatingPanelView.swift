import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

class AIFloatingPlainView: NSView {
    override var isFlipped: Bool {
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.disableActions()
        if #available(macOS 10.15, *) {
            layer?.cornerCurve = .continuous
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityChildren() -> [Any]? {
        return super.accessibilityChildren().map(TGUIKitAccessibility.inReadingOrder)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return (event?.window as? Window)?.acceptFirstMouse ?? true
    }
}

final class AIFloatingPanelView: AIFloatingPlainView {
    static let size = NSSize(width: 380, height: 660)

    static let cornerRadius: CGFloat = 22

    private static let canvasInset: CGFloat = 24

    let container = AIFloatingPlainView(frame: .zero)
    let host = AIFloatingPlainView(frame: .zero)
    let sheets = AIFloatingSheetHost(frame: .zero)
    let icon = CALayer()
    private var screen: LoomEmbeddedScreen?
    private var symbol: CGImage?

    init(frame frameRect: NSRect, context: any AccountContextProtocol) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        container.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            container.clipsToBounds = false
        }
        addSubview(container)
        installScreen(context: context)
        container.addSubview(host)
        container.addSubview(sheets)
        sheets.layer?.cornerRadius = AIFloatingPanelView.cornerRadius
        host.layer?.cornerRadius = AIFloatingPanelView.cornerRadius
        host.layer?.masksToBounds = true
        icon.zPosition = 10
        icon.opacity = 0
        icon.contentsGravity = .center
        icon.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(icon)
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .semibold)) {
            self.symbol = symbol.precomposed(theme.colors.text, flipVertical: false)
        }
        setAvatar(nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func installScreen(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return
        }
        let inset = AIFloatingPanelView.canvasInset
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.panel", bundle: .module),
            environment: environment,
            account: context as AnyObject,
            frame: bounds.insetBy(dx: -inset, dy: -inset),
            prefetchImages: false
        ) else {
            return
        }
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            screen.view.clipsToBounds = false
        }
        screen.view.setAccessibilityElement(false)
        screen.view.setAccessibilityHidden(true)
        container.addSubview(screen.view)
        self.screen = screen
    }

    func setAvatar(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image {
            let side = AIFloatingBubbleView.avatarSize
            icon.contents = image
            icon.contentsGravity = .resizeAspectFill
            icon.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            icon.cornerRadius = side / 2
            icon.masksToBounds = true
        } else if let symbol {
            icon.contents = symbol
            icon.contentsGravity = .center
            icon.bounds = CGRect(origin: .zero, size: CGSize(width: CGFloat(symbol.width) / icon.contentsScale, height: CGFloat(symbol.height) / icon.contentsScale))
            icon.cornerRadius = 0
            icon.masksToBounds = false
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        container.frame = bounds
        let inset = AIFloatingPanelView.canvasInset
        screen?.view.frame = bounds.insetBy(dx: -inset, dy: -inset)
        host.frame = bounds
        host.subviews.first?.frame = host.bounds
        sheets.frame = bounds
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for zone in AIFloatingPanelResize.cursorRects(in: bounds, flipped: isFlipped) {
            addCursorRect(zone.rect, cursor: AIFloatingPanelResize.cursor(for: zone.edges))
        }
    }
}
