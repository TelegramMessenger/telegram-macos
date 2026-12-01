import Cocoa

private final class ChatLiftOverlay: NSView {
    override var isFlipped: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
}

final class ChatOverlayLift {
    private weak var view: NSView?
    private weak var home: NSView?
    private let overlay = ChatLiftOverlay(frame: .zero)
    private let arrange: (NSView, NSView, NSRect) -> Void
    private let settle: (NSView, NSRect) -> Void
    private var follower: Timer?
    private var homeFrame: NSRect = .zero
    private(set) var isLifted = false

    init(view: NSView, home: NSView, arrange: @escaping (NSView, NSView, NSRect) -> Void, settle: @escaping (NSView, NSRect) -> Void) {
        self.view = view
        self.home = home
        self.arrange = arrange
        self.settle = settle
        overlay.wantsLayer = true
        overlay.autoresizingMask = [.width, .height]
    }

    static func neural(_ view: ChatNeuralActivityView, home: NSView) -> ChatOverlayLift {
        return ChatOverlayLift(view: view, home: home, arrange: { view, overlay, rect in
            (view as? ChatNeuralActivityView)?.stretch(to: overlay.bounds, cloudCenter: NSPoint(x: rect.midX, y: rect.midY))
        }, settle: { view, frame in
            (view as? ChatNeuralActivityView)?.stretch(to: frame, cloudCenter: nil)
        })
    }

    static func widened(_ view: NSView, home: NSView, margin: CGFloat) -> ChatOverlayLift {
        return ChatOverlayLift(view: view, home: home, arrange: { view, _, rect in
            let frame = rect.insetBy(dx: -margin, dy: -margin)
            let origin = NSPoint(x: -margin, y: -margin)
            guard view.frame != frame || view.bounds.origin != origin else {
                return
            }
            view.frame = frame
            view.setBoundsOrigin(origin)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
        }, settle: { view, frame in
            view.frame = frame
            view.setBoundsOrigin(.zero)
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
        })
    }

    deinit {
        follower?.invalidate()
        overlay.removeFromSuperview()
    }

    func place(_ frame: NSRect) {
        homeFrame = frame
        if isLifted {
            follow()
        } else if let view, view.frame != frame {
            view.frame = frame
        }
    }

    func lift() {
        guard !isLifted, let view, let home, view.superview === home, let window = home.window, let host = window.contentView else {
            return
        }
        isLifted = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.frame = host.bounds
        overlay.layer?.zPosition = 1000
        host.addSubview(overlay, positioned: .above, relativeTo: nil)
        overlay.addSubview(view)
        follow()
        CATransaction.commit()
        let follower = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.follow()
        }
        RunLoop.main.add(follower, forMode: .common)
        self.follower = follower
    }

    func land() {
        guard isLifted else {
            return
        }
        isLifted = false
        follower?.invalidate()
        follower = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let view, let home, view.superview === overlay {
            home.addSubview(view)
            settle(view, homeFrame)
        }
        overlay.removeFromSuperview()
        CATransaction.commit()
    }

    private func follow() {
        guard isLifted, let view, let home else {
            return
        }
        guard let window = home.window, window === overlay.window, view.superview === overlay else {
            land()
            return
        }
        arrange(view, overlay, overlay.convert(homeFrame, from: home))
    }
}
