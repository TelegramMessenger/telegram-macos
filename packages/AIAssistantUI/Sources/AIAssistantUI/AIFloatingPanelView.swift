import Foundation; import PlatformServices; import LoomApp
import FoundationUtils; import Colors
import TelegramContext
import InputDataUI
import LoomUI

final class AIFloatingPanelView {
    let sheets = LoomHostView(frame: .zero)
    let clip = SimpleLayer()
    private var screen: LoomEmbeddedScreen!
    private var avatar: (name: String, image: LoomPixelImage?) = ("", nil)
    private var avatarRevision = 0
    private var filled = NSSize.zero

    var content: any LoomPageView { screen.platformView }
    var cornerRadius: CGFloat { sheets.layer?.cornerRadius ?? 0 }

    var frame: NSRect {
        didSet {
            guard frame != oldValue else { return }
            settled()
            if plan?["frame"] != AIFloatingPanelResize.rect(frame) { screen.handle("interrupt") }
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
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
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
            images: LoomChainedImageSource(.prefix("panel-avatar:")) { [weak self] name, _, _, _, update in
                update(self?.avatar.name == name ? self?.avatar.image : nil, false)
                return nil
            },
            media: { [weak self] element, _ in
                guard let self, element.image == "panel.chat" else { return nil }
                return LoomViewSlot(self.sheets)
            },
            prefetchImages: false
        ) else {
            return nil
        }
        self.screen = screen
        let view = content
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            view.clipsToBounds = false
        }
        view.firstMouse = { event in (event?.window as? FirstMouseWindow)?.acceptFirstMouse ?? true }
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
        clip.backgroundColor = .black
        if #available(macOS 10.15, *) {
            clip.cornerCurve = .continuous
        }
    }

    func fly(_ track: Value) { screen.handle("fly", [track]) }

    func setAvatar(_ image: LoomPixelImage?) {
        guard image !== avatar.image else { return }
        avatarRevision += 1
        avatar = (image == nil ? "" : "panel-avatar:\(avatarRevision)", image)
        screen.set("avatar", .string(avatar.name))
        content.updateNow()
    }

    func grab(at point: NSPoint, slack: CGFloat, flipped: Bool) -> PlatformCursorShape? {
        settled()
        screen.handle("grab", [.double(point.x), .double(point.y), AIFloatingPanelResize.rect(frame), .double(slack), .bool(flipped)])
        return AIFloatingPanelResize.cursor(plan?["name"])
    }

    func drag(to point: NSPoint, bounds: NSRect, margin: CGFloat) -> NSRect? {
        screen.handle("drag", [.double(point.x), .double(point.y), AIFloatingPanelResize.rect(bounds), .double(margin)])
        return plan?.frame("frame")
    }

    func interruptResize() {
        settled()
        screen.handle("interrupt")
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
        guard case let .record(plan)? = screen.slotValue("plan") else { return nil }
        return plan
    }

    private func layoutChat() {
        let size = sheets.bounds.size
        for child in sheets.subviews where child === sheets.subviews.first || child.frame.size == filled {
            child.frame = sheets.bounds
        }
        filled = size
    }
}
