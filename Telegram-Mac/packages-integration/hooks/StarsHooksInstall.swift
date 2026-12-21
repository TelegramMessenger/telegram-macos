import LoomAppKit; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import StarsUI
import InputDataUI
import AppAnalytics
import WalletUI
import WalletContext
import TelegramContext
import TelegramTheme
import PremiumUI
import TelegramCoreBackend

func installStarsUIHooks() {
    var hooks = StarsHooks()
    hooks.onchainGiftTransferAddress = { address in
        guard #available(macOS 10.15, *) else { return nil }
        return WalletContext.transferAddress(from: address)
    }
    hooks.selectGiftPeers = { window, context, title, limit, blocks, additionTopItem, defaultSelected, savedStatus, morphSource, confirmation in
        let mappedBlocks = blocks.map { PeerPickerBlock(separator: $0.separator, peerIds: $0.peerIds) }
        let mappedTopItem = additionTopItem.map { PeerPickerTopAction(title: $0.title, color: $0.color, icon: $0.icon, callback: $0.callback) }
        return LoomPeerPicker.present(window: window, context: context, title: title, source: .contacts(settings: [.contacts, .remote, .excludeBots], blocks: mappedBlocks, defaultSelected: defaultSelected, topAction: mappedTopItem, isLookSavedMessage: false, savedStatus: savedStatus), limit: limit, confirmation: confirmation, selectedPeerIds: Set(defaultSelected), morphSource: morphSource.map { get in .region { get().map { ModalMorphRegion(view: $0, rect: $0.bounds) } } } ?? .automatic)
    }
    hooks.openPremiumLimitedGift = { context, gift, window in prem(with: PremiumBoardingController(context: context, source: .limitedGift(gift)), for: window) }
    hooks.makePremiumBoardingFeaturesController = { context, value, configuration, frame, back in
        PremiumBoardingFeaturesController(context, presentation: theme, value: value, stickers: [], configuration: configuration, frame: frame, back: back, makeAcceptView: { nil })
    }
    hooks.premiumValueIsBusiness = { perk in perk.isBusiness }
    #if APP_STORE
    hooks.restrictGiftResaleToStars = true
    #endif
    installStarsHooks(hooks)
}

@available(macOS 10.15, *)
func giftWalletAddress(_ context: any AccountContextProtocol) -> String? {
    guard let wallet = (context as? AccountContext)?.walletContext, case let .wallet(info) = wallet.stateValue.phase else { return nil }
    return info.address
}

private func requestGiftPassword(context: AccountContext, window: Window, title: String, analyticsContext: AnalyticsContext, checker: @escaping (String) -> Signal<Never, String>) {
    let controller = analyticsNavigationChild(analyticsContext: analyticsContext) {
        let modal = LoomScreens.modal("input.password", context: context, state: ["promptTitle": .record(["text": .string(title)]), "description": .string(L.monetization.withdrawEnterPasswordText)], native: ["check": { analyticsContext.preservingPresentation(checker($0)) } as (String) -> Signal<Never, String>])
        modal?.screen.analyticsContext = analyticsContext
        return modal
    }
    LoomScreens.present(controller, for: window)
}

@available(macOS 10.15, *)
private func confirmMoveGiftToWallet(context: AccountContext, window: Window, reference: StarGiftReference, giftsContext: ProfileGiftsContext, address: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    guard giftWalletAddress(context) == address else {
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
                  giftWalletAddress(context) == address else { return .fail(.serverProvided(text: L.wallet.settingsControllerWalletChangedInfo)) }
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
            withExtendedLifetime(feedbackPresentation) {
                WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, analyticsContext: analyticsContext, opensCollectibles: true)
            }
        })
    }
    let requestPassword = {
        requestGiftPassword(context: context, window: window, title: L.monetization.withdrawEnterPasswordTitle, analyticsContext: analyticsContext) { value in
            withdraw(value) |> mapError(errorValue) |> afterCompleted(moved)
        }
    }
    guard LoomScreens.present("wallet.moveGiftToWallet", context: context, state: ["address": .string(address)], style: .alert, window: window, onResult: { result in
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
    }, onClose: { presentation.end() }) != nil else {
        LoomAppUI.info(L.gift.moveToWalletText + "\n" + address, title: L.gift.moveToWalletTitle, for: window) { _ in presentation.end() }
        return
    }
}

func makeGiftTransferBlockchainOption(context: AccountContext, window: Window, gift: StarGift.UniqueGift, reference: StarGiftReference, profileGiftsContext: ProfileGiftsContext, analyticsContext: AnalyticsContext) -> (title: String, icon: String, action: () -> Void)? {
    if #available(macOS 10.15, *), let walletAddress = giftWalletAddress(context) {
        return (title: L.gift.transferMoveToWallet, icon: "wallet", action: {
            confirmMoveGiftToWallet(context: context, window: window, reference: reference, giftsContext: profileGiftsContext, address: walletAddress, analyticsContext: analyticsContext)
        })
    }
    return (title: L.gift.transferSendViaBlockchain, icon: "ton", action: {
        let presentation = analyticsContext.beginPresentation()
        let data = ModalAlertData(title: nil, info: L.gift.withdrawText(gift.title + " #\(gift.number)"), description: nil, ok: L.gift.withdrawProceed, options: [], header: TransferUniqueGiftHeader.header(gift: gift, toPeer: .init(context.myPeer!), context: context), footer: makeStarGiftAttributesFooter(gift: gift), width: 340, showCloseButton: true)
        showModalAlert(for: window, data: data, completion: { _ in
            let requestPassword = {
                requestGiftPassword(context: context, window: context.window, title: L.gift.withdrawTitle, analyticsContext: analyticsContext) { value in
                    context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: value)
                    |> deliverOnMainQueue
                    |> afterNext { url in execute(inapp: .external(link: url, false)) }
                    |> ignoreValues
                    |> mapError { error in
                        switch error {
                        case .invalidPassword: return "wrong"
                        case .limitExceeded: return L.login.floodWait
                        case .generic: return ""
                        default: return L.monetization.withdrawErrorText
                        }
                    }
                }
            }
            _ = analyticsContext.preservingPresentation(context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)
            |> deliverOnMainQueue).start(next: { url in
                execute(inapp: .external(link: url, false))
            }, error: { error in
                switch error {
                case .limitExceeded:
                    showGiftTransferError(window: window, info: L.login.floodWait, analyticsContext: analyticsContext)
                case let .serverProvided(text):
                    showGiftTransferError(window: window, info: text, analyticsContext: analyticsContext)
                default:
                    requestPassword()
                }
            })
        }, onDeinit: { presentation.end() })
    })
}

private func showGiftTransferError(window: Window, info: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    LoomAppUI.info(info, for: window) { _ in presentation.end() }
}

private func presentGiftWithdrawalError(context: AccountContext, window: Window, error: RequestStarGiftWithdrawalError, requestPassword: @escaping () -> Void, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    switch error {
    case .requestPassword:
        requestPassword()
    case let .serverProvided(text):
        LoomAppUI.info(text, for: window) { _ in presentation.end() }
    case .limitExceeded:
        LoomAppUI.info(L.twoStepAuth.floodError, for: window) { _ in presentation.end() }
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
                controller.analyticsContext = analyticsContext
                context.bindings.rootNavigation().push(controller)
            }
        }
    case .generic, .invalidPassword:
        LoomAppUI.info(L.unscoped.unknownError, for: window) { _ in presentation.end() }
    }
}
