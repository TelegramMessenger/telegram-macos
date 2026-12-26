import PlatformServices
import AppAnalytics
import Foundation
import LoomCore
import TelegramUtils
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomUI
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
    let request = MetaDisposable()
    let destination = (StarGift.UniqueGift.resaleOnlyForStars ? nil : canExportDate).flatMap { _ in
        (AppActions.perform(.starsGiftTransferBlockchainOption, context, (window, gift, reference, giftsContext, analyticsContext)) ?? nil)
            ?? blockchainDestination(context: context, window: window, gift: gift, reference: reference, request: request, analyticsContext: analyticsContext)
    }
    guard let controller = LoomScreens.modal("stars.gift.transfer", context: context, state: [
        "destinationTitle": destination.map { .string($0.title) } ?? .null, "destinationIcon": destination.map { .string($0.icon) } ?? .null,
        "exportDate": canExportDate.map { .int(Int($0)) } ?? .null,
        "timeOffset": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970))
    ], native: ["images": avatars], onClose: request.dispose) else { return }
    let screen = controller.screen
    screen.onPublish = { [weak window, weak screen] value in
        guard let screen else { return }
        request.set(nil)
        guard value != "leave" else { return }
        if value == .string("blockchain") {
            if let canExportDate, starGiftBlockchainTransferIsOpen(exportDate: canExportDate, now: context.timestamp) { destination?.action() }
            return
        }
        guard let id = Int64(value.text).map(EnginePeer.Id.init),
              HiddenChatsContext.context(for: context.account).current.isVisible(id),
              let stored = avatars.peer(id), id != context.peerId, !EnginePeer(stored).isDeleted,
              (stored as? TelegramUser).map({ $0.botInfo == nil }) ?? stored.isChannel else {
            _ = screen.handle("recipientUnavailable")
            return
        }
        let transferContext = analyticsContext.restricting(peerId: id)
        let lifetime = transferContext.beginPresentation()
        guard let page = LoomScreens.controller("stars.gift.transfer.confirm", context: context,
            state: ["giftRecord": gift.loomRecord, "peerId": .string(String(id.toInt64())), "stars": transferStars.map { .int(Int($0)) } ?? .null],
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
            if let signal = transfer(starGiftTransferIsPrepaid(transferStars), id) {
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

private func blockchainDestination(context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, reference: StarGiftReference, request: MetaDisposable, analyticsContext: AnalyticsContext) -> (title: String, icon: String, action: () -> Void) {
    (title: L.gift.transferSendViaBlockchain, icon: "ton", action: {
        let presentation = analyticsContext.beginPresentation()
        let data = ModalAlertData(title: nil, info: L.gift.withdrawText(gift.title + " #\(gift.number)"), description: nil, ok: L.gift.withdrawProceed, options: [], header: ModalAlertData.Header(id: "header", loom: TransferUniqueGiftHeader.region(gift: gift, toPeer: context.myPeer.map(EnginePeer.init), context: context)), footer: makeStarGiftAttributesFooter(gift: gift), width: 340, showCloseButton: true)
        showModalAlert(for: window, data: data, completion: { _ in
            let withdrawal = { context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: $0) |> deliverOnMainQueue }
            let open: (String) -> Void = { LinkHooks.openExternalLink($0, false) }
            let needsPassword: Signal<String, RequestStarGiftWithdrawalError> = .fail(.requestPassword)
            let availability = context.engine.payments.checkStarGiftWithdrawalAvailability(reference: reference) |> map { _ in "" } |> then(needsPassword)
            let answer = withdrawal(nil)
                |> `catch` { $0 == .requestPassword ? availability : .fail($0) }
                |> timeout(5, queue: .mainQueue(), alternate: needsPassword)
            request.set(analyticsContext.preservingPresentation(pendingToast(answer, for: window)).start(next: open, error: { error in
                presentGiftWithdrawalError(context: context, window: window, error: error == .generic ? .requestPassword : error, requestPassword: {
                    requestGiftPassword(context: context, window: window, title: L.gift.withdrawTitle, analyticsContext: analyticsContext) { password in
                        withdrawal(password) |> afterNext(open) |> ignoreValues |> mapError(\.passwordPageText)
                    }
                }, analyticsContext: analyticsContext)
            }))
        }, onDeinit: { presentation.end() })
    })
}

extension RequestStarGiftWithdrawalError {
    var passwordPageText: String {
        switch self {
        case .invalidPassword: return "wrong"
        case .limitExceeded: return L.login.floodWait
        case let .serverProvided(text): return text
        case .requestPassword, .generic: return ""
        case .twoStepAuthMissing: return L.gift.withdrawSecurityRequirements.replacingOccurrences(of: "**", with: "")
        case .twoStepAuthTooFresh, .authSessionTooFresh: return Self.twoStepAuthMissing.passwordPageText + L.gift.withdrawComeBackLater
        }
    }
}

public func requestGiftPassword(context: any AccountContextProtocol, window: PlatformWindow, title: String, analyticsContext: AnalyticsContext, checker: @escaping (String) -> Signal<Never, String>) {
    guard let modal = LoomScreens.modal("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(L.monetization.withdrawEnterPasswordText)],
                                        native: ["check": { analyticsContext.preservingPresentation(checker($0)) } as (String) -> Signal<Never, String>]) else { return }
    modal.adoptAnalyticsPresentation(analyticsContext)
    LoomScreens.present(modal, for: window)
}

public func presentGiftWithdrawalError(context: any AccountContextProtocol, window: PlatformWindow, error: RequestStarGiftWithdrawalError, requestPassword: @escaping () -> Void, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    switch error {
    case .requestPassword:
        requestPassword()
    case let .serverProvided(text):
        LoomAppUI.info(text, for: window) { _ in presentation.end() }
    case .limitExceeded:
        LoomAppUI.info(L.login.floodWait, for: window) { _ in presentation.end() }
    case .twoStepAuthTooFresh, .authSessionTooFresh:
        LoomAppUI.info(L.gift.withdrawSecurityRequirements + L.gift.withdrawComeBackLater, title: L.gift.withdrawSecurityCheck, for: window) { _ in presentation.end() }
    case .twoStepAuthMissing:
        LoomAppUI.ask(L.gift.withdrawSecurityRequirements, title: L.gift.withdrawSecurityCheck, ok: L.gift.withdrawSetupTwoStepAuth, cancel: L.modal.cancel, for: window) { answer in
            defer { presentation.end() }
            guard answer.ok else { return }
            LoomModals.closeAll(in: window)
            let present: (LoomScreenHost, Bool, Bool) -> Void = { page, _, animated in
                page.analyticsContext = analyticsContext
                let navigation = context.bindings.rootNavigation()
                if animated { navigation.push(page) } else { navigation.stackInsert(page, at: navigation.stack.count) }
            }
            if let page = LoomScreens.controller("settings.twostep", context: context, native: ["presentController": present]) as? LoomScreenHost { present(page, false, true) }
        }
    case .generic, .invalidPassword:
        LoomAppUI.info(L.unscoped.unknownError, for: window) { _ in presentation.end() }
    }
}
