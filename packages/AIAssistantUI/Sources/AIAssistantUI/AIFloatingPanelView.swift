import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomUI

final class AIFloatingPanelView {
    let sheets = View(frame: .zero)
    let icon = CALayer()
    let clip = CALayer()
    private var screen: LoomEmbeddedScreen!
    private var symbol: CGImage?

    var content: LoomView { screen.view }
    var cornerRadius: CGFloat { sheets.layer?.cornerRadius ?? 0 }

    var frame: NSRect {
        didSet {
            guard frame != oldValue else { return }
            content.frame = AIFloatingPanelResize.canvas(frame)
            layoutChat()
        }
    }

    var isAttached: Bool {
        content.superview != nil
    }

    var clipping = false {
        didSet {
            guard clipping != oldValue, let layer = content.layer else { return }
            if clipping {
                clip.bounds = CGRect(origin: .zero, size: frame.size)
                clip.position = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                clip.cornerRadius = cornerRadius
            }
            layer.mask = clipping ? clip : nil
        }
    }

    convenience init?(frame: NSRect, context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        self.init(frame: frame, environment: environment, account: context as AnyObject)
    }

    init?(frame: NSRect, environment: LoomUIEnvironment, account: AnyObject?) {
        self.frame = frame
        sheets.isEventLess = true
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.panel", bundle: .module),
            environment: environment,
            account: account,
            frame: AIFloatingPanelResize.canvas(frame),
            media: { [weak self] element, _ in
                guard let self, element.style.image == "panel.chat" else { return nil }
                return LoomViewSlot(self.sheets)
            },
            prefetchImages: false
        ) else {
            return nil
        }
        self.screen = screen
        let view = screen.view
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            view.clipsToBounds = false
        }
        view.firstMouse = { event in (event?.window as? Window)?.acceptFirstMouse ?? true }
        view.hostHitTest = { [weak self] point, fallback in
            self?.frame.contains(point) == true ? fallback() : nil
        }
        view.pointerCursor = { [weak self] point in
            guard let frame = self?.sheets.frame, frame.contains(point) else { return nil }
            return AIFloatingPanelResize.grip(at: point, in: frame, slack: 0, flipped: true)?.cursor.nativeCursor
        }
        view.onHostLayout = { [weak self] in
            self?.layoutChat()
        }
        clip.backgroundColor = CGColor(gray: 0, alpha: 1)
        if #available(macOS 10.15, *) {
            clip.cornerCurve = .continuous
        }
        icon.zPosition = 10
        icon.opacity = 0
        icon.contentsScale = Platform.current.screens.main?.backingScaleFactor ?? 2
        view.layer?.addSublayer(icon)
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .semibold)) {
            self.symbol = symbol.precomposed(theme.colors.text, flipVertical: false)
        }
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

    private func layoutChat() {
        sheets.subviews.first?.frame = sheets.bounds
    }
}
