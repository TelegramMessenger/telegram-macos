import PlatformServices
import AppAnalytics
import Foundation
import LoomCore
import TelegramUtils
import FeatureNavigation
import HiddenChats
import InputDataUI
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramCore

func presentGiftTransfer(
    context: any AccountContextProtocol,
    window: PlatformWindow,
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
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: analyticsPeerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
    let destination = (StarGift.UniqueGift.resaleOnlyForStars ? nil : canExportDate).flatMap { _ in
        AppActions.perform(.starsGiftTransferBlockchainOption, context, (window, gift, reference, giftsContext, analyticsContext)) ?? nil
    }
    guard let controller = LoomScreens.modal("stars.gift.transfer", context: context, state: [
        "destinationTitle": destination.map { .string($0.title) } ?? .null, "destinationIcon": destination.map { .string($0.icon) } ?? .null,
        "exportDate": canExportDate.map { .int(Int($0)) } ?? .null,
        "timeOffset": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970))
    ], native: ["images": avatars]) else { return }
    let screen = controller.screen
    screen.onPublish = { [weak window, weak screen] value in
        guard let screen else { return }
        if value == .string("blockchain") {
            if let canExportDate, starGiftBlockchainTransferIsOpen(exportDate: canExportDate, now: context.timestamp) { destination?.action() }
            return
        }
        guard let id = Int64(value.text).map(EnginePeer.Id.init),
              HiddenChatsContext.context(for: context.account).current.isVisible(id),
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
        guard let page = LoomScreens.controller("stars.gift.transfer.confirm", context: context,
            state: ["giftRecord": gift.loomRecord, "peerId": .string(String(peer.id.toInt64())), "stars": transferStars.map { .int(Int($0)) } ?? .null],
            native: ["stickers": gift.file.map { [$0] } ?? []]) as? LoomScreenController else {
            lifetime.end()
            _ = screen.handle("recipientUnavailable")
            return
        }
        page.analyticsContext = transferContext
        page.onPublish = { [weak screen, weak window] value in
            guard let window, value == true || value == "topup" else { return }
            let presentation = transferContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            if value == "topup", let transferStars, transferStars > 0 {
                context.showStars(.buy(amount: transferStars), in: window, analyticsContext: transferContext)
                return
            }
            _ = screen?.handle("transferAccepted")
            if let signal = transfer(starGiftTransferIsPrepaid(transferStars), peer.id) {
                startStarGiftTransfer(signal, analytics: transferContext, window: { context.hostWindow })
            }
            transferred()
        }
        page.onDeinit = { lifetime.end() }
        screen.pushPage(page, event: "")
    }
    controller.adoptAnalyticsPresentation(analyticsContext)
    LoomScreens.present(controller, for: window)
}
