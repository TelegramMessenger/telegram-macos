import PlatformServices
import Foundation
import FoundationUtils; import TelegramTheme
import LoomUI
import TelegramContext
import Postbox
import WalletContext
import AppAnalytics
import InputDataUI
import LoomCore

private final class WalletPeerBalanceSource {
    weak var view: PlatformHost?
    let frame: CGRect
    private weak var slotHost: LoomView?

    init?(view: PlatformHost?) {
        guard let view, view.hostWindow != nil, !view.bounds.isEmpty else { return nil }
        self.view = view
        self.frame = view.rect(view.bounds, toHost: nil)
    }

    func lift(_ active: Bool) {
        if active { slotHost = view?.parentHost as? LoomView }
        slotHost?.handle("balanceSlot", [.bool(active)])
        if !active { slotHost = nil }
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
            case "hideCard": self.modal?.screen.handle("dim", [.double(PlatformClock.now), .bool(self.modal?.screen.appearanceAnimated == true)])
            case "restoreCard": finishTransition(restoreSource: true)
            case "slot": transitionSource?.lift(arguments.first == .bool(true))
            case "flies": followFlight(duration: arguments.first?.asDouble ?? 0)
            case "left": finishClose()
            default: break
            }
        }
    }

    deinit {
        animator?.invalidate()
        transitionSource?.lift(false)
    }

    private func finishClose() { modal?.closeDirectly(animationType: .noneDelayed(duration: 0)) }

    private func dismiss() {
        guard !closing else { return }
        closing = true
        sourceVisible = measureSource(initial: false)
        isDismissing = progress >= 1
        let handled = animate(to: 0)
        if !sourceVisible || !handled { transitionSource?.lift(false) }
        if !handled { finishClose() }
    }

    private func measureSource(initial: Bool) -> Bool {
        guard let view = modal?.view, let source = transitionSource, let sourceView = source.view,
              let host = card.view, host.window != nil, sourceView.hostWindow === host.window else { return false }
        sourceFrame = initial ? host.convert(source.frame, from: nil) : host.rect(sourceView.bounds, fromHost: sourceView)
        let visible = host.convert(view.bounds, from: view)
        return !sourceFrame.isEmpty && !host.bounds.isEmpty && visible.intersects(sourceFrame)
    }

    private func animateIn() {
        modal?.view.layoutSubtreeIfNeeded()
        modal?.screen.loomView?.layoutSubtreeIfNeeded()
        sourceVisible = measureSource(initial: true)
        animate(to: 1)
    }

    private func finishTransition(restoreSource: Bool) {
        animator?.invalidate(); animator = nil
        if restoreSource { transitionSource?.lift(false) }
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
        transitionStart = PlatformClock.now
        return modal?.screen.handle(target == 1 ? "enter" : "leave", [flight()]) == true
    }

    private func followFlight(duration: Double) {
        let from = progress, target = transitionTarget, start = transitionStart
        let animator = LoomScreenFrames.shared.link(maxFps: 120, { [weak self] _ in
            guard let self else { return }
            let fraction = min(1, (PlatformClock.now - start) / max(0.001, duration))
            self.progress = from + (target - from) * CGFloat(fraction)
            if fraction >= 1 {
                self.finishTransition(restoreSource: target == 0)
                if target == 0 { self.finishClose() }
            }
        })
        self.animator = animator
    }
}

@available(macOS 10.15, *)
public func showWalletPeerBalance(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, morphSource: (() -> LoomHost?)? = nil, analyticsContext: AnalyticsContext) {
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
    _ = WalletPeerBalanceFlight(controller, source: WalletPeerBalanceSource(view: morphSource?() as? PlatformHost), card: card)
    let presentation = origin.beginPresentation()
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    LoomScreens.present(controller, for: context.window, style: .init(.none, animated: false), source: .region { nil })
}
