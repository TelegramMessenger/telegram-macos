import Cocoa
import TGUIKit
import TelegramContext
import Postbox
import WalletContext
import AppAnalytics
import InputDataUI
import LoomCore

private let walletPeerBalanceButtonGap: CGFloat = 12

private final class WalletPeerBalanceSource {
    weak var view: NSView?
    let frame: NSRect
    private var wasClipped: Bool?
    private var contentTransforms: [(view: NSView, transform: CATransform3D)] = []

    init?(view: NSView?) {
        guard let view, view.window != nil, !view.bounds.isEmpty else { return nil }
        self.view = view
        self.frame = view.convert(view.bounds, to: nil)
    }

    func hold() {
        guard let view, let layer = view.layer, wasClipped == nil else { return }
        wasClipped = layer.masksToBounds
        layer.masksToBounds = true
        contentTransforms = view.subviews.compactMap { content in
            content.layer.map { (view: content, transform: $0.transform) }
        }
    }

    func update(progress: CGFloat, dismissing: Bool) {
        guard let view, wasClipped != nil else { return }
        let lift = WalletPeerCardFlight.smooth(progress / (dismissing ? 0.4 : 0.3))
        let offset = (view.isFlipped ? -1.0 : 1.0) * view.bounds.height * lift
        contentTransforms.forEach { content in
            content.view.layer?.transform = CATransform3DConcat(content.transform, CATransform3DMakeTranslation(0, offset, 0))
        }
    }

    func restore() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentTransforms.forEach { content in
            content.view.layer?.transform = content.transform
        }
        if let wasClipped { view?.layer?.masksToBounds = wasClipped }
        CATransaction.commit()
        contentTransforms.removeAll()
        wasClipped = nil
    }

    deinit {
        restore()
    }
}

@available(macOS 10.15, *)
final class WalletPeerBalanceModalController: WalletLoomModalController {
    private let cardHost: () -> WalletPeerBalanceCardHost?
    private let transitionSource: WalletPeerBalanceSource?
    private let cardMask = CAShapeLayer()
    private var animator: ConstantDisplayLinkAnimator?
    private var progress: CGFloat = 0
    private var backdropMotion = (from: CGFloat(0), to: CGFloat(0), start: CFTimeInterval(0), duration: CFTimeInterval(0))
    private var isDismissing = false
    private var usesFlight = false
    private var closing = false
    private var sourceFrame: CGRect = .zero
    private var transitionCompletion: (() -> Void)?

    init(_ screen: LoomScreenController, size: NSSize, source: NSView?, cardHost: @escaping () -> WalletPeerBalanceCardHost?) {
        self.cardHost = cardHost
        self.transitionSource = WalletPeerBalanceSource(view: source)
        super.init(screen, modalInteractions: nil, size: size)
    }

    deinit {
        animator?.invalidate()
        transitionSource?.restore()
    }

    override var containerBackground: NSColor { .clear }
    override var hasBorder: Bool { false }

    private var reduceMotion: Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        modal?.containerView.shadow = nil
        modal?.containerView.layer?.shouldRasterize = false
        view.superview?.layer?.isOpaque = false
        applyProgress()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        animateIn()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dimBackdrop(animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelTransition()
    }

    private func finishClose() {
        super.close(animationType: .noneDelayed(duration: 0))
    }

    override func close(animationType: ModalAnimationCloseBehaviour = .common) {
        guard !closing else { return }
        closing = true
        animateOut { [weak self] in
            self?.finishClose()
        }
    }

    private func prepareSource(initial: Bool) -> Bool {
        guard !reduceMotion, let source = transitionSource, let sourceView = source.view,
              let host = cardHost(), host.window != nil, sourceView.window === host.window else { return false }
        sourceFrame = initial ? host.convert(source.frame, from: nil) : host.convert(sourceView.bounds, from: sourceView)
        let visible = host.convert(view.bounds, from: view)
        guard !sourceFrame.isEmpty, !host.bounds.isEmpty, visible.intersects(sourceFrame) else { return false }
        source.hold()
        return true
    }

    private func animateIn() {
        view.layoutSubtreeIfNeeded()
        screen.loomView?.layoutSubtreeIfNeeded()
        usesFlight = prepareSource(initial: true)
        isDismissing = false
        applyProgress()
        animate(to: 1, duration: reduceMotion ? 0.25 : (usesFlight ? 0.79 : 0.65)) {}
    }

    private func animateOut(completion: @escaping () -> Void) {
        cardHost()?.card.userInteractionEnabled = false
        let canReturn = prepareSource(initial: false)
        isDismissing = progress >= 1
        if canReturn {
            usesFlight = true
            animate(to: 0, duration: max(0.06, 0.3 * Double(progress)), completion: completion)
        } else {
            animator?.invalidate()
            animator = nil
            transitionSource?.restore()
            dimBackdrop(animated: true)
            view.layer?.animateAlpha(from: 1, to: 0, duration: 0.15, removeOnCompletion: false, completion: { _ in completion() })
        }
    }

    private func cancelTransition() {
        animator?.invalidate()
        animator = nil
        transitionSource?.restore()
        let completion = transitionCompletion
        transitionCompletion = nil
        completion?()
    }

    private func dimBackdrop(animated: Bool) {
        let now = CACurrentMediaTime()
        let from = animated ? backdrop(at: now) : 0
        backdropMotion = (from, 0, now, animated ? 0.25 : 0)
        let track: Value = .record(["opacity": .list([.double(Double(from)), .double(0)]), "times": .list([.double(0), .double(1)]), "duration": .double(animated ? 0.25 : 0.001), "since": .double(now)])
        screen.handle("dim", [track])
    }

    private func backdrop(at time: CFTimeInterval) -> CGFloat {
        let motion = backdropMotion
        guard motion.duration > 0 else { return motion.to }
        let fraction = CGFloat(min(1, max(0, (time - motion.start) / motion.duration)))
        return motion.from + (motion.to - motion.from) * fraction
    }

    private func buttonProgress(at progress: CGFloat) -> CGFloat {
        if usesFlight, let host = cardHost(), !host.bounds.isEmpty {
            return WalletPeerCardFlight.frame(progress: progress, dismissing: isDismissing, source: sourceFrame, card: host.bounds).buttonProgress
        }
        return 1 - pow(1 - min(1, progress / 0.77), 3)
    }

    private func timeline(from: CGFloat, to target: CGFloat, duration: Double, start: CFTimeInterval) -> Value {
        let motion = !reduceMotion
        let samples = min(120, max(2, Int(ceil(duration * 60))))
        var offsets: [Value] = []
        var opacities: [Value] = []
        var times: [Value] = []
        for index in 0 ... samples {
            let fraction = Double(index) / Double(samples)
            let value = from + (target - from) * CGFloat(fraction)
            let button = buttonProgress(at: value)
            offsets.append(.double(motion ? Double(walletPeerBalanceButtonGap * (1 - button)) : 0))
            opacities.append(.double(motion ? Double(min(1, max(0, button))) : Double(value)))
            times.append(.double(fraction))
        }
        let backdropFrom = backdrop(at: start)
        let backdropDuration = target == 0 ? min(0.32, duration) : 0.25
        backdropMotion = (backdropFrom, target, start, backdropDuration)
        return .record([
            "inset": .double(Double(modal?.window.modalInset ?? 0)),
            "button": .record(["y": .list(offsets), "opacity": .list(opacities), "times": .list(times), "duration": .double(duration), "since": .double(start)]),
            "backdrop": .record(["opacity": .list([.double(Double(backdropFrom)), .double(Double(target))]), "times": .list([.double(0), .double(1)]), "duration": .double(backdropDuration), "since": .double(start)]),
        ])
    }

    private func animate(to target: CGFloat, duration: Double, completion: @escaping () -> Void) {
        animator?.invalidate()
        transitionCompletion = completion
        let from = progress
        let start = CACurrentMediaTime()
        screen.handle(target == 1 ? "enter" : "leave", [timeline(from: from, to: target, duration: duration, start: start)])
        let animator = ConstantDisplayLinkAnimator(update: { [weak self] in
            guard let self else { return }
            let elapsed = CACurrentMediaTime() - start
            let fraction = min(1, elapsed / duration)
            self.progress = from + (target - from) * CGFloat(fraction)
            self.applyProgress()
            if fraction >= 1 {
                self.animator?.invalidate()
                self.animator = nil
                if target == 0 { self.transitionSource?.restore() }
                let completion = self.transitionCompletion
                self.transitionCompletion = nil
                completion?()
            }
        }, fps: 120)
        self.animator = animator
        animator.isPaused = false
    }

    private func applyProgress() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let host = cardHost(), !host.bounds.isEmpty {
            let card = host.bounds
            if usesFlight {
                let flight = WalletPeerCardFlight.frame(progress: progress, dismissing: isDismissing, source: sourceFrame, card: card)
                let offset = CGPoint(x: flight.center.x - card.midX, y: flight.center.y - card.midY)
                host.flightOffset = offset
                host.layoutSubtreeIfNeeded()
                host.card.layer?.transform = flight.transform
                host.alphaValue = flight.alpha
                if let edge = flight.maskEdge {
                    let span = max(view.bounds.width, view.bounds.height) * 3
                    cardMask.path = CGPath(rect: CGRect(x: -span, y: edge + offset.y, width: span * 2, height: span), transform: nil)
                    host.layer?.mask = cardMask
                } else {
                    host.layer?.mask = nil
                }
                transitionSource?.update(progress: progress, dismissing: isDismissing)
            } else {
                host.flightOffset = .zero
                host.layer?.mask = nil
                host.card.layer?.transform = CATransform3DIdentity
                host.alphaValue = progress
            }
            host.card.userInteractionEnabled = !isDismissing && progress >= (usesFlight ? 0.6 : 1)
        }
    }
}

@available(macOS 10.15, *)
func WalletPeerBalanceController(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, source: NSView?, analyticsContext: AnalyticsContext) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let balance = WalletPeerBalanceLoomLibrary.make(context: context, baseEnvironment: base, environment: environment, walletContext: walletContext, peer: peer)
    return LoomScreens.make(.bundled(id: "wallet.peerBalance", bundle: .module), environment: balance.environment, account: context,
                            libraries: balance.libraries,
                            media: balance.media,
                            mediaMeasure: balance.mediaMeasure,
                            modal: { screen, _, size in
                                screen.analyticsContext = analyticsContext
                                let modal = WalletPeerBalanceModalController(screen, size: size, source: source, cardHost: balance.cardHost)
                                modal.analyticsContext = analyticsContext
                                return modal
                            }) as? ModalViewController
}
