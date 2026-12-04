import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import StarsUI
import GiftCraftingUI
import TelegramMedia
import InputView
import InputDataUI
import InputTextView
import LoomCore
import AppAnalytics
import WalletUI
import WalletContext
import TelegramMediaUtils
import TelegramContext
import AlertsUI
import ChatUI
import Reactions
import SelectPeersUI

private func giftsContext(_ context: any AccountContextProtocol) -> AccountContext? {
    return context as? AccountContext
}

func installStarsUIHooks() {
    var hooks = StarsHooks(makeCraftingArea: { context, backdrops in
        return GiftCraftingAreaController(context: context, backdrops: backdrops)
    })
    hooks.onchainGiftOwnerAddressLayout = { address in
        guard #available(macOS 10.15, *), let formattedAddress = WalletContext.transferAddress(from: address) else {
            return nil
        }
        return walletAddressGrid(formattedAddress, font: .code(.text))
    }
    hooks.selectGiftPeers = { window, context, title, limit, blocks, additionTopItem, defaultSelected, savedStatus, morphSource, confirmation in
        let mappedBlocks = blocks.map { SelectPeersBlock(separator: $0.separator, peerIds: $0.peerIds) }
        let mappedTopItem = additionTopItem.map { SelectPeers_AdditionTopItem(title: $0.title, color: $0.color, icon: $0.icon, callback: $0.callback) }
        let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [], limit: limit, blocks: mappedBlocks, additionTopItem: mappedTopItem, defaultSelected: defaultSelected, isLookSavedMessage: false, savedStatus: savedStatus)
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior, confirmation: confirmation, selectedPeerIds: Set(behavior.defaultSelected), morphSource: morphSource)
    }
    hooks.setReactionStatus = { context, file, peer, timestamp, starGift in
        context.reactions.setStatus(file, peer: peer, timestamp: timestamp, timeout: nil, fromRect: nil, starGift: starGift)
    }
    hooks.sendStarsReaction = { context, messageId, count, privacy, fromRect in
        context.reactions.sendStarsReaction(messageId, count: count, privacy: privacy, fromRect: fromRect)
    }
    hooks.forceSendStarReactions = { context in
        context.reactions.forceSendStarReactions?()
    }
    #if APP_STORE
    hooks.restrictGiftResaleToStars = true
    #endif
    installStarsHooks(hooks)
}

extension MediaAnimatedStickerView: @retroactive StarsStickerView {
    public var starsStickerReady: Signal<Bool, NoError> {
        return firstFrameReady
    }

    public func updateStarsSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol, colors: [LottieColor], playback: StarsStickerPlayback, animated: Bool) {
        guard let context = context as? AccountContext else { return }
        let parameters: ChatAnimatedStickerMediaLayoutParameters?
        switch playback {
        case .standard:
            parameters = colors.isEmpty ? nil : ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, alwaysAccept: true, media: file, colors: colors, noThumb: true)
        case .lastFrame:
            parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .toEnd(from: .max), alwaysAccept: true, cache: .some(.none), media: file, noThumb: true)
        case .onceEnd:
            parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .onceEnd, media: file)
        case .loopHidden:
            let value = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, hidePlayer: true, media: file)
            value.colors = colors
            parameters = value
        }
        if let parameters = parameters {
            self.update(with: file, size: size, context: context, parameters: parameters, animated: animated)
        } else {
            self.update(with: file, size: size, context: context, animated: animated)
        }
    }
}

@available(macOS 10.15, *)
func giftWalletAddress(_ context: any AccountContextProtocol) -> String? {
    guard let context = giftsContext(context), let walletContext = context.walletContext, case let .wallet(info) = walletContext.stateValue.phase else {
        return nil
    }
    return info.address
}

@available(macOS 10.15, *)
private func confirmMoveGiftToWallet(context: AccountContext, window: Window, reference: StarGiftReference, giftsContext: ProfileGiftsContext, address: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    guard giftWalletAddress(context) == address else {
        alert(for: window, header: L.wallet.settingsControllerWalletChanged, info: L.wallet.settingsControllerWalletChangedInfo, onDeinit: { presentation.end() })
        return
    }
    let withdraw: (String?) -> Signal<Never, WithdrawStarGiftError> = { password in
        return context.engine.wallet.getState()
        |> mapError { _ -> WithdrawStarGiftError in .generic }
        |> deliverOnMainQueue
        |> mapToSignal { state -> Signal<Never, WithdrawStarGiftError> in
            guard case let .ready(_, _, _, currentAddress, _, _) = state,
                  currentAddress == address,
                  giftWalletAddress(context) == address else {
                return .fail(.serverProvided(text: L.wallet.settingsControllerWalletChangedInfo))
            }
            return giftsContext.withdrawStarGift(reference: reference, keepOnProfile: false, password: password)
        }
        |> deliverOnMainQueue
    }
    let errorValue: (WithdrawStarGiftError) -> InputPasswordValueError = { error in
        switch error {
        case .invalidPassword:
            return .wrong
        case .limitExceeded:
            return .custom(L.twoStepAuth.floodError)
        case let .serverProvided(text):
            return .custom(text)
        default:
            return .custom(L.unscoped.unknownError)
        }
    }
    let moved = {
        let feedbackPresentation = analyticsContext.beginPresentation()
        closeAllModals(window: window)
        showModalText(for: window, text: L.gift.moveToWalletSuccess, button: L.alert.view, callback: { _ in
            withExtendedLifetime(feedbackPresentation) {
                showWallet(context: context, for: window, analyticsContext: analyticsContext, opensCollectibles: true)
            }
        })
    }
    let requestPassword = {
        let passwordPresentation = analyticsContext.beginPresentation()
        guard let controller = InputPasswordController(context: context, title: L.monetization.withdrawEnterPasswordTitle, desc: L.monetization.withdrawEnterPasswordText, checker: { value in
            return analyticsContext.preservingPresentation(withdraw(value)
            |> mapError(errorValue)
            |> afterCompleted(moved))
        }) else {
            passwordPresentation.end()
            return
        }
        controller.analyticsContext = analyticsContext
        controller.screen.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            passwordPresentation.end()
        }
        showModal(with: controller, for: window)
    }
    guard let controller = walletMoveGiftToWalletController(address: address, copyAddress: {
        walletCopyAddress(address, context: context, window: window)
    }, confirmed: {
        _ = analyticsContext.preservingPresentation(withdraw(nil)).start(error: { error in
            let mapped: RequestStarGiftWithdrawalError
            switch error {
            case .generic:
                mapped = .generic
            case .twoStepAuthMissing:
                mapped = .twoStepAuthMissing
            case let .twoStepAuthTooFresh(value):
                mapped = .twoStepAuthTooFresh(value)
            case let .authSessionTooFresh(value):
                mapped = .authSessionTooFresh(value)
            case .limitExceeded:
                mapped = .limitExceeded
            case .requestPassword:
                mapped = .requestPassword
            case .invalidPassword:
                mapped = .invalidPassword
            case let .serverProvided(text):
                mapped = .serverProvided(text: text)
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
    }, closed: {
        presentation.end()
    }) else {
        alert(for: window, header: L.gift.moveToWalletTitle, info: L.gift.moveToWalletText + "\n" + address, onDeinit: { presentation.end() })
        return
    }
    showModal(with: controller, for: window, animationType: .scaleCenter)
}

func makeGiftTransferBlockchainOption(context: AccountContext, window: Window, gift: StarGift.UniqueGift, reference: StarGiftReference, profileGiftsContext: ProfileGiftsContext, analyticsContext: AnalyticsContext) -> (title: String, icon: NSImage, action: () -> Void)? {
    if #available(macOS 10.15, *), let walletAddress = giftWalletAddress(context) {
        let icon = WalletUI.walletMoveActionIcon("Icon_MoveToWallet").map { NSImage(cgImage: $0, size: NSMakeSize(40, 40)) } ?? NSImage(resource: .iconMoveToWallet)
        return (title: L.gift.transferMoveToWallet, icon: icon, action: {
            confirmMoveGiftToWallet(context: context, window: window, reference: reference, giftsContext: profileGiftsContext, address: walletAddress, analyticsContext: analyticsContext)
        })
    }
    return (title: L.gift.transferSendViaBlockchain, icon: NSImage(resource: .iconSendViaTon), action: {
        let presentation = analyticsContext.beginPresentation()
        let data = ModalAlertData(title: nil, info: L.gift.withdrawText(gift.title + " #\(gift.number)"), description: nil, ok: L.gift.withdrawProceed, options: [], header: TransferUniqueGiftHeader.header(gift: gift, toPeer: .init(context.myPeer!), context: context), footer: makeStarGiftAttributesFooter(gift: gift), width: 340, showCloseButton: true)
        showModalAlert(for: window, data: data, completion: { _ in
            let requestPassword = {
                let passwordPresentation = analyticsContext.beginPresentation()
                guard let controller = InputPasswordController(context: context, title: L.gift.withdrawTitle, desc: L.monetization.withdrawEnterPasswordText, checker: { value in
                    return analyticsContext.preservingPresentation(context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: value)
                    |> deliverOnMainQueue
                    |> afterNext { url in
                        execute(inapp: .external(link: url, false))
                    }
                    |> ignoreValues
                    |> mapError { error in
                        switch error {
                        case .invalidPassword:
                            return .wrong
                        case .limitExceeded:
                            return .custom(L.login.floodWait)
                        case .generic:
                            return .generic
                        default:
                            return .custom(L.monetization.withdrawErrorText)
                        }
                    })
                }) else {
                    passwordPresentation.end()
                    return
                }
                controller.analyticsContext = analyticsContext
                controller.screen.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    passwordPresentation.end()
                }
                showModal(with: controller, for: context.window)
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
    alert(for: window, info: info, onDeinit: { presentation.end() })
}

private func presentGiftWithdrawalError(context: AccountContext, window: Window, error: RequestStarGiftWithdrawalError, requestPassword: @escaping () -> Void, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    switch error {
    case .requestPassword:
        requestPassword()
    case let .serverProvided(text):
        alert(for: window, info: text, onDeinit: { presentation.end() })
    case .limitExceeded:
        alert(for: window, info: L.twoStepAuth.floodError, onDeinit: { presentation.end() })
    case .twoStepAuthTooFresh, .authSessionTooFresh:
        alert(for: window, header: L.gift.withdrawSecurityCheck, info: L.gift.withdrawSecurityRequirements + L.gift.withdrawComeBackLater, onDeinit: { presentation.end() })
    case .twoStepAuthMissing:
        verifyAlert(for: window, header: L.gift.withdrawSecurityCheck, information: L.gift.withdrawSecurityRequirements, ok: L.gift.withdrawSetupTwoStepAuth, cancel: L.modal.cancel, successHandler: { _ in
            let actionPresentation = analyticsContext.beginPresentation()
            defer { actionPresentation.end() }
            closeAllModals(window: window)
            let presentController: (ViewController, Bool, Bool) -> Void = { controller, _, animated in
                controller.analyticsContext = analyticsContext
                let navigation = context.bindings.rootNavigation()
                if !animated {
                    navigation.stackInsert(controller, at: navigation.stackCount)
                } else {
                    navigation.push(controller)
                }
            }
            if let controller = LoomScreens.controller("settings.twostep", context: context, native: ["presentController": presentController]) {
                controller.analyticsContext = analyticsContext
                context.bindings.rootNavigation().push(controller)
            }
        }, onDeinit: { presentation.end() })
    case .generic, .invalidPassword:
        alert(for: window, info: L.unscoped.unknownError, onDeinit: { presentation.end() })
    }
}
