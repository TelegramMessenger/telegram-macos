import TelegramCore
import PlatformServices
import Foundation
import FoundationUtils; import TelegramTheme
import LoomUI
import TelegramContext
import WalletContext
import AppAnalytics
import InputDataUI
import LoomCore

@available(macOS 10.15, *)
private final class WalletPeerBalanceFlight {
    private weak var source: PlatformHost?
    private weak var slotHost: (any LoomPageView)?
    private let initialFrame: CGRect?

    init(_ modal: LoomScreenModal, source: PlatformHost?, card: WalletCardSession) {
        if let source, source.hostWindow != nil, !source.bounds.isEmpty {
            self.source = source
            initialFrame = source.rect(source.bounds, toHost: nil)
        } else {
            initialFrame = nil
        }
        modal.screen.onEvent = { [self, weak modal] event, arguments in
            guard let modal else { return }
            switch event {
            case "prepareFlight": modal.view.superview?.layer?.isOpaque = false
            case "presentCard", "dismissCard":
                let entering = event == "presentCard"
                if entering {
                    modal.view.layoutSubtreeIfNeeded()
                    modal.screen.platformView?.layoutSubtreeIfNeeded()
                }
                let geometry = flight(modal, card: card, initial: entering)
                if !modal.screen.handle(entering ? "enter" : "leave", [geometry]), !entering {
                    lift(false)
                    modal.closeDirectly(animationType: .none)
                }
            case "hideCard": modal.screen.handle("dim", [.double(PlatformClock.now), .bool(modal.screen.appearanceAnimated)])
            case "slot": lift(arguments.first == .bool(true))
            case "left": modal.closeDirectly(animationType: .none)
            default: break
            }
        }
    }

    deinit { lift(false) }

    private func lift(_ active: Bool) {
        if active { slotHost = source?.parentHost as? any LoomPageView }
        _ = slotHost?.handleTaking("balanceSlot", [.bool(active)])
        if !active { slotHost = nil }
    }

    private func flight(_ modal: LoomScreenModal, card: WalletCardSession, initial: Bool) -> Value {
        func rect(_ rect: CGRect) -> Value {
            .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
        }
        var frame: Value = .null
        if let source, let initialFrame, let host = card.view, host.window != nil, source.hostWindow === host.window, !host.bounds.isEmpty {
            let bounds = initial ? host.convert(initialFrame, from: nil) : host.rect(source.bounds, fromHost: source)
            if !bounds.isEmpty, host.convert(modal.view.bounds, from: modal.view).intersects(bounds) {
                frame = rect(bounds)
            }
        }
        return .record([
            "since": .double(PlatformClock.now),
            "source": frame,
            "card": rect(card.view?.bounds ?? .zero),
            "inset": .double(Double(modal.modal?.window.modalInset ?? 0)),
        ])
    }
}

@available(macOS 10.15, *)
public func showWalletPeerBalance(context: any AccountContextProtocol, walletContext: WalletContext, peer: EnginePeer, morphSource: (() -> LoomHost?)? = nil, analyticsContext: AnalyticsContext) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return }
    let card = WalletCardSession()
    let media = WalletCardMedia(card: card, context: context, wallet: walletContext, peer: peer)
    let libraries = LoomLibraries.walletNavigation(context: context, wallet: walletContext, peer: peer, media: media)
    let id = "wallet.peerBalance"
    let flight = LoomSkinHost.token("walletCardFlight", screen: id) ?? 0
    guard let controller = LoomScreens.make(.bundled(id: id, bundle: .module), environment: walletLoomEnvironment(base), account: context, state: ["cardMotion": .int(flight)],
                                           libraries: libraries, presentation: walletAlertPresentation) as? LoomScreenModal else { return }
    _ = controller.screen.hostObject("walletCard") { media }
    controller.screen.analyticsContext = origin
    controller.analyticsContext = origin
    _ = WalletPeerBalanceFlight(controller, source: morphSource?() as? PlatformHost, card: card)
    let presentation = origin.beginPresentation()
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    LoomScreens.present(controller, for: context.window, style: .sheet.animated(false), source: .region { nil })
}
