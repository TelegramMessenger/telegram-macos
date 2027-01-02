import PlatformServices
import AppAnalytics
import Foundation
import TelegramUtils
import HiddenChats
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramCore

func presentGiftTransfer(
    context: any AccountContextProtocol, window: PlatformWindow, analyticsPeerId: EnginePeer.Id, inherited: AnalyticsContext?,
    gift: StarGift.UniqueGift, reference: StarGiftReference, giftsContext: ProfileGiftsContext, canExportDate: Int32?, transferStars: Int64?,
    transfer: @escaping (Bool, EnginePeer.Id) -> Signal<Never, TransferStarGiftError>?, transferred: @escaping () -> Void
) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: analyticsPeerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
    let request = MetaDisposable()
    let destination = (StarGift.UniqueGift.resaleOnlyForStars ? nil : canExportDate).flatMap { _ in
        AppActions.perform(.starsGiftTransferBlockchainOption, context, (window, gift, reference, giftsContext, analyticsContext, request)) ?? nil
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
              stored.isChannel || (stored.isUser && !stored.isBot) else {
            _ = screen.handle("recipientUnavailable")
            return
        }
        let peer = EnginePeer(stored)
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
            let key = PendingPurchases.Key(context.account, .slug("transfer/\(gift.id)"))
            if PendingPurchases.shared.waits(key) { _ = screen?.handle("transferPending"); return }
            _ = screen?.handle("transferAccepted")
            if let signal = transfer(starGiftTransferIsPrepaid(transferStars), peer.id) { startStarGiftTransfer(PendingPurchases.shared.payment(key, blocked: .fail(.generic)) { signal }, analytics: transferContext, window: { context.hostWindow }) }
            transferred()
        }
        page.onDeinit = { lifetime.end() }
        screen.pushPage(page, event: "")
    }
    controller.adoptAnalyticsPresentation(analyticsContext)
    LoomScreens.present(controller, for: window)
}

private func requestGiftPassword(context: any AccountContextProtocol, window: PlatformWindow, title: String, analyticsContext: AnalyticsContext, checker: @escaping (String) -> Signal<Never, String>) {
    let modal = LoomScreens.modal("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(L.monetization.withdrawEnterPasswordText)], native: ["check": { analyticsContext.preservingPresentation(checker($0)) } as (String) -> Signal<Never, String>])
    modal?.adoptAnalyticsPresentation(analyticsContext)
    LoomScreens.present(modal, for: window)
}

@available(macOS 10.15, *)
private func confirmMoveGiftToWallet(context: any AccountContextProtocol, window: PlatformWindow, reference: StarGiftReference, giftsContext: ProfileGiftsContext, address: String, analyticsContext: AnalyticsContext, readWalletAddress: @escaping () -> String?, openWallet: @escaping () -> Void) {
    let presentation = analyticsContext.beginPresentation()
    guard readWalletAddress() == address else {
        LoomAppUI.info(L.wallet.settingsControllerWalletChangedInfo, title: L.wallet.settingsControllerWalletChanged, for: window) { _ in presentation.end() }
        return
    }
    let withdraw: (String?) -> Signal<Never, WithdrawStarGiftError> = { password in
        return context.engine.wallet.getState()
        |> mapError { _ -> WithdrawStarGiftError in .generic }
        |> deliverOnMainQueue
        |> mapToSignal { state -> Signal<Never, WithdrawStarGiftError> in
            guard case let .ready(_, _, _, currentAddress, _, _) = state,
                  currentAddress == address,
                  readWalletAddress() == address else { return .fail(.serverProvided(text: L.wallet.settingsControllerWalletChangedInfo)) }
            return giftsContext.withdrawStarGift(reference: reference, keepOnProfile: false, password: password)
        }
        |> deliverOnMainQueue
    }
    let errorValue: (WithdrawStarGiftError) -> String = { error in
        switch error {
        case .invalidPassword: return "wrong"
        case .limitExceeded: return L.twoStepAuth.floodError
        case let .serverProvided(text): return text
        default: return L.unscoped.unknownError
        }
    }
    let moved = {
        let feedbackPresentation = analyticsContext.beginPresentation()
        LoomModals.closeAll(in: window)
        LoomAppUI.toast(L.gift.moveToWalletSuccess, button: L.alert.view, for: window, callback: { _ in
            withExtendedLifetime(feedbackPresentation, openWallet)
        })
    }
    let requestPassword = {
        requestGiftPassword(context: context, window: window, title: L.monetization.withdrawEnterPasswordTitle, analyticsContext: analyticsContext) { value in
            withdraw(value) |> mapError(errorValue) |> afterCompleted(moved)
        }
    }
    if LoomScreens.present("wallet.moveGiftToWallet", context: context, state: ["address": .string(address)], style: .alert, window: window, onResult: { result in
        guard result.isTruthy else { return }
        _ = analyticsContext.preservingPresentation(withdraw(nil)).start(error: { error in
            let mapped: RequestStarGiftWithdrawalError
            switch error {
            case .generic: mapped = .generic
            case .twoStepAuthMissing: mapped = .twoStepAuthMissing
            case let .twoStepAuthTooFresh(value): mapped = .twoStepAuthTooFresh(value)
            case let .authSessionTooFresh(value): mapped = .authSessionTooFresh(value)
            case .limitExceeded: mapped = .limitExceeded
            case .requestPassword: mapped = .requestPassword
            case .invalidPassword: mapped = .invalidPassword
            case let .serverProvided(text): mapped = .serverProvided(text: text)
            }
            guard case .requestPassword = mapped else {
                presentGiftWithdrawalError(context: context, window: window, error: mapped, requestPassword: requestPassword, analyticsContext: analyticsContext)
                return
            }
            _ = analyticsContext.preservingPresentation(context.engine.payments.checkStarGiftWithdrawalAvailability(reference: reference)
            |> deliverOnMainQueue).start(error: { error in
                presentGiftWithdrawalError(context: context, window: window, error: error, requestPassword: requestPassword, analyticsContext: analyticsContext)
            })
        }, completed: moved)
    }, onClose: { presentation.end() }) == nil {
        LoomAppUI.info(L.gift.moveToWalletText + "\n" + address, title: L.gift.moveToWalletTitle, for: window) { _ in presentation.end() }
    }
}

public func giftTransferBlockchainOption(context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, reference: StarGiftReference, profileGiftsContext: ProfileGiftsContext, analyticsContext: AnalyticsContext, request: MetaDisposable, walletAddress: @escaping () -> String?, openWallet: @escaping () -> Void) -> (title: String, icon: String, action: () -> Void)? {
    if #available(macOS 10.15, *), let address = walletAddress() {
        return (title: L.gift.transferMoveToWallet, icon: "wallet", action: {
            confirmMoveGiftToWallet(context: context, window: window, reference: reference, giftsContext: profileGiftsContext, address: address, analyticsContext: analyticsContext, readWalletAddress: walletAddress, openWallet: openWallet)
        })
    }
    return (title: L.gift.transferSendViaBlockchain, icon: "ton", action: {
        let presentation = analyticsContext.beginPresentation()
        let spec: Value = ["text": .string(L.gift.withdrawText(gift.title + " #\(gift.number)")), "ok": .string(L.gift.withdrawProceed), "single": true, "table": giftAttributeRows(gift), "width": 340, "closeButton": true]
        let question = LoomQuestion(header: TransferUniqueGiftHeader.region(gift: gift, toPeer: context.myPeer.map(EnginePeer.init), context: context))
        LoomAppUI.ask(spec: spec, question: question, for: window, closed: { presentation.end() }) { choice in
            guard choice.ok else { return }
            let withdrawal = { (password: String?) in
                context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: password)
                |> mapToSignal { URL(string: $0)?.scheme?.lowercased() == "https" ? .single($0) : .fail(.generic) }
                |> deliverOnMainQueue
                |> afterNext { LinkHooks.openExternalLink($0, false) }
            }
            let untilLocked = { (request: Signal<String, RequestStarGiftWithdrawalError>, whenLocked: Signal<String, RequestStarGiftWithdrawalError>) in
                context.sharedContext.isPasscodeLocked |> castError(RequestStarGiftWithdrawalError.self)
                |> mapToSignal { $0 ? whenLocked : request }
                |> take(1)
            }
            let needsPassword: Signal<String, RequestStarGiftWithdrawalError> = .fail(.requestPassword)
            let availability = context.engine.payments.checkStarGiftWithdrawalAvailability(reference: reference)
                |> map { _ in "" }
                |> then(needsPassword)
                |> `catch` { $0 == .generic ? needsPassword : .fail($0) }
            let answer = withdrawal(nil)
                |> `catch` { $0 == .requestPassword ? availability : .fail($0) }
                |> timeout(5, queue: .mainQueue(), alternate: needsPassword)
            request.set(analyticsContext.preservingPresentation(pendingToast(untilLocked(answer, .single("")), for: window)).start(error: { error in
                presentGiftWithdrawalError(context: context, window: window, error: error, requestPassword: {
                    requestGiftPassword(context: context, window: window, title: L.gift.withdrawTitle, analyticsContext: analyticsContext) { password in
                        untilLocked(withdrawal(password), .fail(.generic)) |> ignoreValues |> mapError(\.passwordPageText)
                    }
                }, analyticsContext: analyticsContext, floodText: L.login.floodWait)
            }))
        }
    })
}

extension RequestStarGiftWithdrawalError {
    var passwordPageText: String {
        let rules = L.gift.withdrawSecurityRequirements.replacingOccurrences(of: "**", with: "")
        switch self {
        case .invalidPassword: return "wrong"
        case .limitExceeded: return L.login.floodWait
        case let .serverProvided(text): return text
        case .requestPassword, .generic: return ""
        case .twoStepAuthMissing: return rules
        case .twoStepAuthTooFresh, .authSessionTooFresh: return rules + L.gift.withdrawComeBackLater
        }
    }
}

private func presentGiftWithdrawalError(context: any AccountContextProtocol, window: PlatformWindow, error: RequestStarGiftWithdrawalError, requestPassword: @escaping () -> Void, analyticsContext: AnalyticsContext, floodText: String = L.twoStepAuth.floodError) {
    let presentation = analyticsContext.beginPresentation()
    switch error {
    case .requestPassword:
        requestPassword()
    case let .serverProvided(text):
        LoomAppUI.info(text, for: window) { _ in presentation.end() }
    case .limitExceeded:
        LoomAppUI.info(floodText, for: window) { _ in presentation.end() }
    case .twoStepAuthTooFresh, .authSessionTooFresh:
        LoomAppUI.info(L.gift.withdrawSecurityRequirements + L.gift.withdrawComeBackLater, title: L.gift.withdrawSecurityCheck, for: window) { _ in presentation.end() }
    case .twoStepAuthMissing:
        LoomAppUI.ask(L.gift.withdrawSecurityRequirements, title: L.gift.withdrawSecurityCheck, ok: L.gift.withdrawSetupTwoStepAuth, cancel: L.modal.cancel, for: window) { answer in
            defer { presentation.end() }
            guard answer.ok else { return }
            let actionPresentation = analyticsContext.beginPresentation()
            defer { actionPresentation.end() }
            LoomModals.closeAll(in: window)
            let presentController: (LoomScreenHost, Bool, Bool) -> Void = { controller, _, animated in
                controller.analyticsContext = analyticsContext
                let navigation = context.bindings.rootNavigation()
                if !animated {
                    navigation.stackInsert(controller, at: navigation.stack.count)
                } else { navigation.push(controller) }
            }
            if let controller = LoomScreens.controller("settings.twostep", context: context, native: ["presentController": presentController]) as? LoomScreenHost {
                presentController(controller, false, true)
            }
        }
    case .generic, .invalidPassword:
        LoomAppUI.info(L.unscoped.unknownError, for: window) { _ in presentation.end() }
    }
}
