import Cocoa
import LoomAppKit; import FoundationUtils; import TelegramTheme
import LoomUI
import TelegramContext
import Postbox
import WalletContext
import AppAnalytics
import InputDataUI
import LoomCore

private final class WalletPeerBalanceSource {
    weak var view: NSView?
    let frame: NSRect
    private weak var slotHost: LoomView?
    private var wasClipped: Bool?
    private var contentTransforms: [(view: NSView, transform: CATransform3D)] = []

    init?(view: NSView?) {
        guard let view, view.window != nil, !view.bounds.isEmpty else { return nil }
        self.view = view
        self.frame = view.convert(view.bounds, to: nil)
    }

    func lift(_ active: Bool) {
        if active { slotHost = view?.superview as? LoomView }
        slotHost?.handle("balanceSlot", [.bool(active)])
        if !active { slotHost = nil }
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
        let lift = Self.smooth(progress / (dismissing ? 0.4 : 0.3))
        let offset = (view.isFlipped ? -1.0 : 1.0) * view.bounds.height * lift
        contentTransforms.forEach { content in
            content.view.layer?.transform = CATransform3DConcat(content.transform, CATransform3DMakeTranslation(0, offset, 0))
        }
    }

    private static func smooth(_ value: CGFloat) -> CGFloat {
        let value = max(0, min(1, value))
        return value * value * (3 - 2 * value)
    }

    func restore() {
        lift(false)
        guard let wasClipped else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentTransforms.forEach { content in
            content.view.layer?.transform = content.transform
        }
        view?.layer?.masksToBounds = wasClipped
        CATransaction.commit()
        contentTransforms.removeAll()
        self.wasClipped = nil
    }
}

@available(macOS 10.15, *)
private final class WalletPeerBalanceFlight {
    private weak var modal: LoomScreenModal?
    private let card: WalletCardSession
    private let transitionSource: WalletPeerBalanceSource?
    private var animator: LoomFrameLink?
    private var progress: CGFloat = 0
    private var isDismissing = false
    private var usesFlight = false
    private var sourceVisible = false
    private var closing = false
    private var sourceFrame: CGRect = .zero
    private var transitionStart: CFTimeInterval = 0
    private var transitionTarget: CGFloat = 0

    init(_ modal: LoomScreenModal, source: WalletPeerBalanceSource?, card: WalletCardSession) {
        (self.card, self.transitionSource, self.modal) = (card, source, modal)
        modal.screen.onEvent = { [self] event, arguments in
            switch event {
            case "prepareFlight": self.modal?.view.superview?.layer?.isOpaque = false
            case "presentCard": animateIn()
            case "dismissCard": dismiss()
            case "hideCard": self.modal?.screen.handle("dim", [.double(CACurrentMediaTime()), .bool(self.modal?.screen.appearanceAnimated == true)])
            case "restoreCard": finishTransition(restoreSource: true)
            case "hold": holdSource()
            case "slot": transitionSource?.lift(arguments.first == .bool(true))
            case "flies": followFlight(duration: arguments.first?.asDouble ?? 0)
            case "left": finishClose()
            default: break
            }
        }
    }

    deinit {
        animator?.invalidate()
        transitionSource?.restore()
    }

    private func finishClose() { modal?.closeDirectly(animationType: .noneDelayed(duration: 0)) }

    private func dismiss() {
        guard !closing else { return }
        closing = true
        sourceVisible = measureSource(initial: false)
        usesFlight = false
        isDismissing = progress >= 1
        let handled = animate(to: 0)
        if !usesFlight && (!sourceVisible || !handled) { transitionSource?.restore() }
        if !handled { finishClose() }
    }

    private func measureSource(initial: Bool) -> Bool {
        guard let view = modal?.view, let source = transitionSource, let sourceView = source.view,
              let host = card.view, host.window != nil, sourceView.window === host.window else { return false }
        sourceFrame = initial ? host.convert(source.frame, from: nil) : host.convert(sourceView.bounds, from: sourceView)
        let visible = host.convert(view.bounds, from: view)
        return !sourceFrame.isEmpty && !host.bounds.isEmpty && visible.intersects(sourceFrame)
    }

    private func holdSource() { if sourceVisible { transitionSource?.hold(); usesFlight = true } }

    private func animateIn() {
        modal?.view.layoutSubtreeIfNeeded()
        modal?.screen.loomView?.layoutSubtreeIfNeeded()
        sourceVisible = measureSource(initial: true)
        animate(to: 1)
    }

    private func finishTransition(restoreSource: Bool) {
        animator?.invalidate(); animator = nil
        if restoreSource { transitionSource?.restore() }
    }

    private func flight() -> Value {
        func rect(_ rect: CGRect) -> Value {
            .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
        }
        return .record([
            "from": .double(Double(progress)), "since": .double(transitionStart),
            "dismissing": .bool(isDismissing), "source": sourceVisible ? rect(sourceFrame) : .null, "card": rect(card.view?.bounds ?? .zero),
            "inset": .double(Double(modal?.modal?.window.modalInset ?? 0)),
        ])
    }

    @discardableResult
    private func animate(to target: CGFloat) -> Bool {
        animator?.invalidate()
        transitionTarget = target
        transitionStart = CACurrentMediaTime()
        return modal?.screen.handle(target == 1 ? "enter" : "leave", [flight()]) == true
    }

    private func followFlight(duration: Double) {
        let from = progress, target = transitionTarget, start = transitionStart
        let animator = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in
            guard let self else { return }
            let fraction = min(1, (CACurrentMediaTime() - start) / max(0.001, duration))
            self.progress = from + (target - from) * CGFloat(fraction)
            if self.usesFlight { self.transitionSource?.update(progress: self.progress, dismissing: self.isDismissing) }
            if fraction >= 1 {
                self.finishTransition(restoreSource: target == 0)
                if target == 0 { self.finishClose() }
            }
        })
        self.animator = animator
    }
}

@available(macOS 10.15, *)
public func showWalletPeerBalance(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return }
    let card = WalletCardSession(account: context.account)
    let media = WalletCardMedia(card: card, context: context, wallet: walletContext, id: peer.id.toInt64(), name: environment.peerTitle(peer, compact: false))
    let libraries = LoomLibraries.walletNavigation(context: context, environment: environment, wallet: walletContext, peer: peer, media: media)
    let id = "wallet.peerBalance"
    let flight = LoomSkinHost.token("walletCardFlight", screen: id) ?? 0
    guard let controller = LoomScreens.make(.bundled(id: id, bundle: .module), environment: walletLoomEnvironment(base), account: context, state: ["cardMotion": .int(flight)],
                                           libraries: libraries, presentation: walletAlertPresentation) as? LoomScreenModal else { return }
    _ = controller.screen.hostObject("walletCard") { media }
    controller.screen.analyticsContext = origin
    controller.analyticsContext = origin
    _ = WalletPeerBalanceFlight(controller, source: WalletPeerBalanceSource(view: morphSource?()), card: card)
    let presentation = origin.beginPresentation()
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    LoomScreens.present(controller, for: context.window, style: .init(.none, animated: false), source: .region { nil })
}
