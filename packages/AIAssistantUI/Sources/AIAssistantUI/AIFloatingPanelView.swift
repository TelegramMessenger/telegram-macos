import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomUI

final class AIFloatingPanelView {
    let sheets = View(frame: .zero)
    let clip = CALayer()
    private var screen: LoomEmbeddedScreen!
    private let avatar = Avatar()
    private var filled = NSSize.zero

    var content: LoomView { screen.view }
    var cornerRadius: CGFloat { sheets.layer?.cornerRadius ?? 0 }

    var frame: NSRect {
        didSet {
            guard frame != oldValue else { return }
            settled()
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
            images: AIDuckImages(prefix: Avatar.prefix, image: { [avatar] in $0.hasSuffix(":\(avatar.revision)") ? avatar.image : nil }),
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
            return AIFloatingPanelResize.cursor(at: point, in: frame, flipped: true)?.nativeCursor
        }
        view.onHostLayout = { [weak self] in
            self?.layoutChat()
        }
        clip.backgroundColor = CGColor(gray: 0, alpha: 1)
        if #available(macOS 10.15, *) {
            clip.cornerCurve = .continuous
        }
    }

    func setAvatar(_ image: CGImage?) {
        guard image !== avatar.image else { return }
        avatar.image = image
        avatar.revision += 1
        content.runtime.set("avatar", .string(image == nil ? "" : "\(Avatar.prefix)\(avatar.revision)"))
        content.updateNow()
    }

    func grab(at point: NSPoint, slack: CGFloat, flipped: Bool) -> PlatformCursorShape? {
        settled()
        content.handle("grab", [.double(point.x), .double(point.y), AIFloatingPanelResize.rect(frame), .double(slack), .bool(flipped)])
        return AIFloatingPanelResize.cursor(plan?["name"])
    }

    func drag(to point: NSPoint, bounds: NSRect, margin: CGFloat) -> NSRect? {
        content.handle("drag", [.double(point.x), .double(point.y), AIFloatingPanelResize.rect(bounds), .double(margin)])
        return plan?.frame("frame")
    }

    func interruptResize() {
        settled()
        content.handle("interrupt")
    }

    func settle(in frame: NSRect) {
        guard frame != self.frame, let layer = content.layer else { return }
        func rect() -> Value { AIFloatingPanelResize.rect(CGRect(origin: layer.position, size: layer.bounds.size)) }
        let from = rect()
        self.frame = frame
        if let track = AIFloatingAssistant.panelMotion("settle", from, rect())["settle"] {
            LoomHostedKeyframes.run(track, on: layer, key: "settle")
        }
    }

    private func settled() {
        for key in ["settle.position", "settle.bounds"] { content.layer?.removeAnimation(forKey: key) }
    }

    private var plan: LoomRecord? {
        guard case let .record(plan)? = content.runtime.value(of: "plan") else { return nil }
        return plan
    }

    private func layoutChat() {
        let size = sheets.bounds.size
        for child in sheets.subviews where child === sheets.subviews.first || child.frame.size == filled {
            child.frame = sheets.bounds
        }
        filled = size
    }

    private final class Avatar {
        static let prefix = "panel-avatar:"
        var image: CGImage?
        var revision = 0
    }
}
