import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomUI

final class AIFloatingPanelView {
    static let size = NSSize(width: 380, height: 660)

    static let cornerRadius: CGFloat = 22

    private static let canvasInset: CGFloat = 24

    let sheets = AIFloatingSheetHost(frame: .zero)
    let icon = CALayer()
    let clip = CALayer()
    private var screen: LoomEmbeddedScreen!
    private var symbol: CGImage?

    var content: LoomView { screen.view }

    var frame: NSRect {
        didSet {
            guard frame != oldValue else { return }
            content.frame = frame.insetBy(dx: -AIFloatingPanelView.canvasInset, dy: -AIFloatingPanelView.canvasInset)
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
                clip.cornerRadius = AIFloatingPanelView.cornerRadius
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
        let inset = AIFloatingPanelView.canvasInset
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.panel", bundle: .module),
            environment: environment,
            account: account,
            frame: frame.insetBy(dx: -inset, dy: -inset),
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
        sheets.window?.invalidateCursorRects(for: sheets)
    }
}
