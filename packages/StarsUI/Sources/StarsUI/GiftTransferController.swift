import AppAnalytics
import Foundation
import LoomCore
import TelegramUtils
import FeatureNavigation
import InputDataUI
import SwiftSignalKit
import LoomAppKit; import TelegramTheme
import TelegramContext
import TelegramCore

func presentGiftTransfer(
    context: any AccountContextProtocol,
    window: Window,
    analyticsPeerId: EnginePeer.Id,
    inherited: AnalyticsContext?,
    gift: StarGift.UniqueGift,
    reference: StarGiftReference,
    giftsContext: ProfileGiftsContext,
    canExportDate: Int32?,
    transferStars: Int64?,
    transfer: @escaping (Bool, EnginePeer.Id) -> Signal<Never, TransferStarGiftError>?,
    transferred: @escaping () -> Void
) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: analyticsPeerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
    let destination = (StarsHooks.shared.restrictGiftResaleToStars ? nil : canExportDate).flatMap { _ in
        AppActions.perform(.starsGiftTransferBlockchainOption, context, (window, gift, reference, giftsContext, analyticsContext)) ?? nil
    }
    let state: Value = destination.map { ["title": .string($0.title), "icon": .string($0.icon), "unlockAt": .int(Int(canExportDate ?? 0))] } ?? .null
    guard let controller = LoomScreens.make(.bundled(id: "stars.gift.transfer", bundle: .module), environment: environment, account: context,
                                             state: ["destination": state], images: avatars) as? LoomScreenModal else { return }
    let screen = controller.screen
    screen.onPublish = { [weak window, weak screen] value in
        guard let screen else { return }
        if value == .string("blockchain") {
            if let canExportDate, Date().timeIntervalSince1970 >= Double(canExportDate) { destination?.action() }
            return
        }
        guard let id = Int64(value.text).map(EnginePeer.Id.init),
              FeatureHiddenChatsHooks.context(for: context.account).current.isVisible(id),
              let stored = avatars.peer(id), id != context.peerId, !EnginePeer(stored).isDeleted else {
            _ = screen.handle("recipientUnavailable")
            return
        }
        let peer = EnginePeer(stored)
        switch peer {
        case let .user(user) where user.botInfo == nil: break
        case let .channel(channel):
            guard case .broadcast = channel.info else {
                _ = screen.handle("recipientUnavailable")
                return
            }
        default:
            _ = screen.handle("recipientUnavailable")
            return
        }
        let transferContext = analyticsContext.restricting(peerId: id)
        let lifetime = transferContext.beginPresentation()
        guard let page = giftTransferConfirmController(context: context, analyticsContext: transferContext, gift: gift, peer: peer, transferStars: transferStars, transfer: { [weak screen, weak window] needsTopUp in
            guard let window else { return }
            let presentation = transferContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            if needsTopUp, let transferStars, transferStars > 0 {
                AppActions.perform(.featureShowStarsPurchase, context, (window, .stars, nil, transferStars, transferContext))
                return
            }
            _ = screen?.handle("transferAccepted")
            if let signal = transfer(starGiftTransferIsPrepaid(transferStars), peer.id) {
                startStarGiftTransfer(signal, analytics: transferContext, window: { context.window })
            }
            transferred()
        }) else {
            lifetime.end()
            _ = screen.handle("recipientUnavailable")
            return
        }
        page.onDeinit = { lifetime.end() }
        screen.pushPage(page, event: "")
    }
    presentPaymentChild(controller, analyticsContext: analyticsContext, for: window)
}
