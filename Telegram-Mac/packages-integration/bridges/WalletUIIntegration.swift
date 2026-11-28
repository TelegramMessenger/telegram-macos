import WidgetSandbox
import Cocoa
import Localization
import CurrencyFormat
import AppAnalytics
import InputDataUI
import AlertsUI
import WalletUI
import StarsUI
import WalletContext
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramMedia
import GeneralRows
import InAppSettings
import BuildConfig
import PasscodeCore
import LocalAuthentication
import TelegramMediaUtils

@available(macOS 10.15, *)
func showWallet(context: AccountContext, for window: Window, morphSource: (() -> NSView?)? = nil, opensCollectibles: Bool = false) {
    WalletUI.showWallet(context: context, environment: AppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, morphSource: morphSource, opensCollectibles: opensCollectibles)
}

@available(macOS 10.15, *)
func walletMoveGiftToProfile(context: AccountContext, walletContext: WalletContext, gift: StarGift.UniqueGift, window: Window) {
    WalletUI.walletMoveCollectibleToGifts(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, collectible: nil, slug: gift.slug, name: "\(gift.title) #\(gift.number)", window: window)
}

@available(macOS 10.15, *)
func showWallet(context: AccountContext, for window: Window, analyticsContext: AnalyticsContext, opensCollectibles: Bool = false) {
    WalletUI.showWallet(context: context, environment: AppWalletUIEnvironment(context), walletContext: context.walletContext, for: window, analyticsContext: analyticsContext, opensCollectibles: opensCollectibles)
}

@available(macOS 10.15, *)
func walletProcessTonConnectUrl(_ url: String, context: AccountContext, walletContext: WalletContext, window: Window) {
    WalletUI.walletEnsureSigningAccess(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, window: window, next: {
        walletContext.processTonConnectUrl(url)
    })
}

func walletCopyAddress(_ address: String, context: AccountContext, window: Window) {
    WalletUI.walletCopyAddress(address, environment: AppWalletUIEnvironment(context), window: window)
}

@available(macOS 10.15, *)
func walletTonAddressActions(context: AccountContext, walletContext: WalletContext, address: String) -> Signal<WalletTonAddressActions?, NoError> {
    WalletUI.walletTonAddressActions(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, address: address)
}

@available(macOS 10.15, *)
func WalletController(context: AccountContext, walletContext: WalletContext) -> InputDataModalController {
    WalletUI.WalletController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext)
}

@available(macOS 10.15, *)
func WalletSendController(context: AccountContext, walletContext: WalletContext, initialAddress: String? = nil, initialAmount: Int64? = nil) -> InputDataModalController {
    WalletUI.WalletSendController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, initialAddress: initialAddress, initialAmount: initialAmount)
}

@available(macOS 10.15, *)
func WalletSendController(context: AccountContext, walletContext: WalletContext, peer: Peer, initialAmount: Int64? = nil, transferAnimation: WalletSendTransferAnimation? = nil, transferAnimationWillStart: ((String) -> Void)? = nil, completed: (() -> Void)? = nil) -> InputDataModalController {
    WalletUI.WalletSendController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, initialAmount: initialAmount, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed)
}

@available(macOS 10.15, *)
func WalletSendController(context: AccountContext, walletContext: WalletContext, peer: Peer, address: String, publicKey: Data? = nil, initialAmount: Int64? = nil) -> InputDataModalController {
    WalletUI.WalletSendController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, address: address, publicKey: publicKey, initialAmount: initialAmount)
}

@available(macOS 10.15, *)
func showWalletSendMoney(context: AccountContext, walletContext: WalletContext, peer: Peer) {
    WalletUI.showWalletSendMoney(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer)
}

@available(macOS 10.15, *)
func showWalletSendMoney(context: AccountContext, walletContext: WalletContext, peer: Peer, analyticsContext: AnalyticsContext) {
    WalletUI.showWalletSendMoney(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, analyticsContext: analyticsContext)
}

@available(macOS 10.15, *)
func showWalletPeerBalance(context: AccountContext, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil) {
    WalletUI.showWalletPeerBalance(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, morphSource: morphSource)
}

@available(macOS 10.15, *)
func showWalletPeerBalance(context: AccountContext, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext) {
    WalletUI.showWalletPeerBalance(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, peer: peer, morphSource: morphSource, analyticsContext: analyticsContext)
}


func walletLogoutConfirmationText(context: AccountContext) -> Signal<String, NoError> {
    guard #available(macOS 10.15, *) else {
        return .single(strings().accountConfirmLogoutText)
    }
    return WalletUI.walletLogoutConfirmationText(walletContext: context.walletContext, appConfiguration: context.appConfiguration, defaultText: strings().accountConfirmLogoutText)
}

@available(macOS 10.15, *)
func WalletTransactionController(context: AccountContext, walletContext: WalletContext, subject: WalletTransactionSubject, origin: WalletTransactionOrigin = .wallet, decryptCommentOnOpen: Bool = false, onSuccess: (() -> Void)? = nil) -> InputDataModalController {
    WalletUI.WalletTransactionController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, subject: subject, origin: origin, decryptCommentOnOpen: decryptCommentOnOpen, onSuccess: onSuccess)
}

@available(macOS 10.15, *)
func WalletInfoController(context: AccountContext, walletContext: WalletContext, mode: WalletInfoMode, completion: (() -> Void)? = nil) -> InputDataModalController {
    WalletUI.WalletInfoController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, mode: mode, completion: completion)
}

@available(macOS 10.15, *)
func WalletTonConnectController(context: AccountContext, walletContext: WalletContext, subject: WalletTonConnectSubject, showConnectionSuccess: Bool, approve: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void, cancelled: @escaping () -> Void, closed: @escaping () -> Void) -> (InputDataModalController, () -> Void) {
    WalletUI.WalletTonConnectController(context: context, environment: AppWalletUIEnvironment(context), walletContext: walletContext, subject: subject, showConnectionSuccess: showConnectionSuccess, approve: approve, cancelled: cancelled, closed: closed)
}

private final class AppWalletUIEnvironment: WalletUIEnvironment {
    private let context: AccountContext

    init(_ context: AccountContext) {
        self.context = context
    }

    var restrictsCollectibleTrading: Bool {
        StarsHooks.shared.restrictGiftResaleToStars
    }

    func shortTimestamp(hours: Int32, minutes: Int32) -> String {
        stringForShortTimestamp(hours: hours, minutes: minutes)
    }

    func peerTitle(_ peer: Peer, compact: Bool) -> String {
        compact ? peer.compactDisplayTitle : peer.displayTitle
    }

    func openChat(_ peerId: PeerId) {
        confirmLockdownChatNavigation(context: context, peerId: peerId) { [context] in
            context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId)))
        }
    }

    func openAccountProtection() {
        closeAllModals(window: context.window)
        context.bindings.rootNavigation().push(twoStepVerificationUnlockController(context: context, mode: .access(nil), presentController: { [context] controller, _, animated in
            let navigation = context.bindings.rootNavigation()
            if !animated {
                navigation.stackInsert(controller, at: navigation.stackCount)
            } else {
                navigation.push(controller)
            }
        }))
    }

    func openPasscodeSettings() {
        closeAllModals(window: context.window)
        let controller = PasscodeSettingsViewController(context)
        controller.installsForWallet = true
        context.bindings.rootNavigation().push(controller)
    }

    func rarityBadge(_ rarity: StarGift.UniqueGift.Attribute.Rarity) -> (text: String, color: NSColor?) {
        (text: rarity.badgeText, color: rarity.badgeColor)
    }

    func openGiftValue(_ gift: StarGift.UniqueGift) {
        let gifts = context.engine.payments.cachedStarGifts() |> take(1)
        let value = context.engine.payments.getUniqueStarGiftValueInfo(slug: gift.slug)
        _ = showModalProgress(signal: combineLatest(queue: .mainQueue(), gifts, value), for: context.window).start(next: { [context] gifts, value in
            if let generic = gifts?.first(where: { $0.generic?.id == gift.giftId })?.generic, let value {
                showModal(with: StarGift_NftValue_Controller(context: context, gift: generic, uniqueGift: gift, valueInfo: value), for: context.window)
            }
        })
    }

    func openGiftStore(_ gift: StarGift.Gift) {
        showModal(with: StarGift_MarketplaceController(context: context, peerId: context.peerId, gift: gift), for: context.window)
    }

    func openGift(_ gift: StarGift.UniqueGift) {
        showModal(with: StarGift_Nft_Controller(context: context, gift: .unique(gift), source: .previewWear(.init(context.myPeer!), gift)), for: context.window)
    }

    func openGiftListing(_ gift: StarGift.UniqueGift) {
        showModal(with: StarGift_Nft_Controller(context: context, gift: .unique(gift), source: .quickLook(nil, gift)), for: context.window)
    }

    func openExternalURL(_ url: String) {
        execute(inapp: .external(link: url, false))
    }

    func prepareOnrampNavigation(_ url: String) -> (() -> Void)? {
        let link = inApp(for: url.nsstring, context: context, openInfo: { [context] peerId, _, messageId, initialAction in
            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction))
            }
        })
        guard case .followResolvedName = link else { return nil }
        return { [context] in execute(inapp: link, window: context.window) }
    }

    func presentAlert(window: Window, header: String?, text: String?, ok: String, onClose: (() -> Void)?) {
        alert(for: window, header: header, info: text, ok: ok, onDeinit: onClose, presentation: walletAlertPresentation)
    }

    func presentAlert(window: Window, header: String?, ok: String, content: @escaping (NSSize, AnyHashable) -> TableRowItem) {
        showModalAlert(for: window, data: ModalAlertData(title: header, info: "", ok: ok, footer: .init(id: "content", value: { initialSize, stableId, _, _ in
            content(initialSize, stableId)
        })), completion: { _ in }, presentation: walletAlertPresentation)
    }

    func presentDismissableAlert(window: Window, header: String?, text: String?, ok: String) -> () -> Void {
        showDismissableModalAlert(for: window, data: ModalAlertData(title: header, info: text ?? "", ok: ok), presentation: walletAlertPresentation)
    }

    func presentConfirmation(window: Window, header: String, ok: String, cancel: String, content: @escaping (NSSize, AnyHashable, @escaping () -> Void) -> TableRowItem, confirmed: @escaping () -> Void) {
        let data = ModalAlertData(title: header, info: "", ok: ok, mode: .confirm(text: cancel, isThird: false), footer: .init(id: "content", value: { initialSize, stableId, _, updateSize in
            content(initialSize, stableId, updateSize)
        }))
        showModalAlert(for: window, data: data, completion: { _ in confirmed() }, presentation: walletAlertPresentation)
    }

    func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, buttonStyle: Bool, confirmed: @escaping () -> Void, cancelled: @escaping () -> Void) {
        if buttonStyle {
            verifyAlert_button(for: window, header: header, information: text, ok: ok, cancel: cancel, successHandler: { _ in confirmed() }, cancelHandler: cancelled, presentation: walletAlertPresentation)
        } else {
            verifyAlert(for: window, header: header, information: text, ok: ok, cancel: cancel, successHandler: { _ in confirmed() }, cancelHandler: cancelled, presentation: walletAlertPresentation)
        }
    }

    func presentConfirmation(window: Window, header: String, text: String?, ok: String, cancel: String, option: String, optionIsSelected: Bool, confirmed: @escaping (Bool) -> Void, cancelled: @escaping () -> Void) {
        verifyAlert(for: window, header: header, information: text, ok: ok, cancel: cancel, option: option, optionIsSelected: optionIsSelected, successHandler: { result in
            confirmed(result == .thrid)
        }, cancelHandler: cancelled, presentation: walletAlertPresentation)
    }

    func presentText(window: Window, text: String, title: String?, button: String?, callback: ((String) -> Void)?) {
        showModalText(for: window, text: text, title: title, button: button, callback: callback)
    }

    func clipboardString() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func copyToClipboard(_ text: String) {
        walletUICopyToClipboard(text)
    }

    func menuImage(_ image: WalletUIMenuImage) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? {
        switch image {
        case .menu_folder_coin: return MenuAnimation.menu_folder_coin.value
        case .menu_folder_lock: return MenuAnimation.menu_folder_lock.value
        case .menu_apps: return MenuAnimation.menu_apps.value
        case .menu_show_info: return MenuAnimation.menu_show_info.value
        case .menu_open_with: return MenuAnimation.menu_open_with.value
        case .menu_plus: return MenuAnimation.menu_plus.value
        case .menu_message: return MenuAnimation.menu_message.value
        case .menu_lock: return MenuAnimation.menu_lock.value
        case .menu_cloud: return MenuAnimation.menu_cloud.value
        case .menu_gram: return MenuAnimation.menu_gram.value
        case .menu_globe: return MenuAnimation.menu_globe.value
        case .menu_change_colors: return MenuAnimation.menu_change_colors.value
        case .menu_add: return MenuAnimation.menu_add.value
        case .menu_hide: return MenuAnimation.menu_hide.value
        }
    }

    func makeLoadingRow(_ size: NSSize, stableId: AnyHashable, height: CGFloat, viewType: GeneralViewType) -> TableRowItem {
        LoadingTableItem(size, height: height, stableId: stableId, viewType: viewType)
    }

    func makePeerRow(_ size: NSSize, stableId: AnyHashable, peer: Peer, status: String?, isResolving: Bool, viewType: GeneralViewType, action: @escaping () -> Void, deselect: (() -> Void)?) -> TableRowItem {
        ShortPeerRowItem(size, peer: peer, account: context.account, context: context, stableId: stableId, height: 44, photoSize: NSMakeSize(30, 30), status: status, inset: NSEdgeInsets(left: 20, right: 20), generalType: isResolving ? .loading : .none, viewType: viewType, action: action, rightActions: deselect.map { callback in
            ShortPeerRowItem.RightActions(actions: [.init(icon: theme.icons.recentDismiss, index: 0)], callback: { _, _ in callback() })
        } ?? .init(actions: [], callback: { _, _ in }))
    }

    func makeAnimatedHeader(_ size: NSSize, stableId: AnyHashable, sticker: WalletUIAnimation?, text: NSAttributedString, infoText: NSAttributedString, stickerSize: NSSize, image: CGImage?, infoLinkHandler: ((String) -> Void)?, viewType: GeneralViewType) -> TableRowItem {
        let animation: LocalAnimatedSticker?
        switch sticker {
        case .wallet_word_list: animation = .wallet_word_list
        case .wallet_word_check: animation = .wallet_word_check
        case nil: animation = nil
        }
        let interactions: TextViewInteractions
        if let infoLinkHandler {
            interactions = TextViewInteractions(processURL: { value in
                if let value = value as? String {
                    infoLinkHandler(value)
                }
            })
        } else {
            interactions = globalLinkExecutor
        }
        return AnimatedStickerHeaderItem(size, stableId: stableId, context: context, sticker: animation, text: text, infoText: infoText, stickerSize: stickerSize, image: image, viewType: viewType, interactions: interactions)
    }

    func webFilePhoto(photo: TelegramMediaWebFile, scale: CGFloat, useActualDimensions: Bool) -> Signal<ImageDataTransformation, NoError> {
        chatMessageWebFilePhoto(account: context.account, photo: photo, scale: scale, useActualDimensions: useActualDimensions)
    }

    func ownerAvatar(_ peer: Peer, size: NSSize, font: NSFont) -> Signal<CGImage?, NoError> {
        peerAvatarImage(account: context.account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, peer.displayLetters, nil, nil), displayDimensions: size, font: font, genCap: true, synchronousLoad: false) |> map { $0.0 }
    }

    func makeAvatar(font: NSFont) -> WalletUIAvatarView {
        AppWalletUIAvatarView(account: context.account, font: font)
    }

    func setCollectibleAnimation(in view: Control, contents: Data?, key: String, size: NSSize) {
        let player: LottiePlayerView
        if let existing = view.subviews.first as? LottiePlayerView {
            player = existing
        } else {
            view.autoresizesSubviews = true
            player = LottiePlayerView(frame: view.bounds)
            player.autoresizingMask = [.width, .height]
            player.isEventLess = true
            view.addSubview(player)
            view.set(handler: { [weak player] _ in
                guard let player, let animation = player.animation else {
                    return
                }
                player.set(animation, reset: true, saveContext: false, animated: false)
            }, for: .Click)
        }
        guard let contents else {
            player.set(nil, animated: false)
            return
        }
        let animation = LottieAnimation(compressed: contents, key: LottieAnimationEntryKey(key: .bundle(key), size: size), type: .lottie, cachePurpose: .none, playPolicy: .onceEnd, maximumFps: 60, colors: [], metalSupport: false)
        player.set(animation, reset: true, saveContext: false, animated: false)
    }
}

@available(macOS 10.15, *)
private func makeWalletPasscodePrompt(rootPath: String, namespace: String, lifetime: PasscodeSession.Lifetime, biometrics: Bool, session: Atomic<PasscodeSession?>) -> WalletUIAuthorizationPrompt {
    let verify: (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void = { code, completion in
        Queue.concurrentDefaultQueue().async {
            let result: WalletUIPasscodeVerification
            do {
                syncPasscodeCredential(code: code, rootPath: rootPath)
                let value = try PasscodeCredentialStore.shared.verify(code, scope: .resource(namespace: namespace), lifetime: lifetime)
                session.swap(value)?.invalidate()
                result = .authorized
            } catch PasscodeError.invalidCode {
                result = .invalidCode
            } catch let PasscodeError.cooldown(seconds) {
                result = .cooldown(seconds)
            } catch {
                result = .unavailable
            }
            Queue.mainQueue().async {
                completion(result)
            }
        }
    }
    let authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?
    if biometrics {
        authenticateBiometrics = { completion in
            let laContext = LAContext()
            laContext.localizedReason = strings().walletBiometricsConfirmAccess
            laContext.localizedFallbackTitle = ""
            laContext.touchIDAuthenticationAllowableReuseDuration = 0
            laContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: strings().walletBiometricsConfirmAccess) { success, _ in
                Queue.concurrentDefaultQueue().async {
                    let result: WalletUIPasscodeVerification
                    if success {
                        do {
                            let value = try authenticateWalletBiometrics(namespace: namespace, lifetime: lifetime, context: laContext)
                            session.swap(value)?.invalidate()
                            result = .authorized
                        } catch {
                            result = .cancelled
                        }
                    } else {
                        result = .cancelled
                    }
                    laContext.invalidate()
                    Queue.mainQueue().async {
                        completion(result)
                    }
                }
            }
        }
    } else {
        authenticateBiometrics = nil
    }
    return WalletUIAuthorizationPrompt(verify: verify, authenticateBiometrics: authenticateBiometrics)
}

@available(macOS 10.15, *)
func requestWalletPasscodeAuthorization(context: AccountContext?, request: WalletAuthorizationRequest) async throws -> PasscodeSession {
    guard let context else {
        throw PasscodeError.cancelled
    }
    if request.reason == "TON Connect", !WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable {
        throw PasscodeError.cancelled
    }
    let settings = try walletProtectionSettings()
    guard settings.passcode != nil else {
        throw PasscodeError.authenticationRequired
    }
    let rootPath = context.sharedContext.accountManager.basePath.nsstring.deletingLastPathComponent
    let window = context.window
    let session = Atomic<PasscodeSession?>(value: nil)
    let prompt = makeWalletPasscodePrompt(rootPath: rootPath, namespace: request.namespace, lifetime: request.lifetime, biometrics: settings.enabled && settings.biometricsEnabled, session: session)
    let presentation = Atomic<(cancelled: Bool, dismiss: (() -> Void)?)>(value: (false, nil))
    return try await withTaskCancellationHandler(operation: {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PasscodeSession, Error>) in
            Queue.mainQueue().async {
                if presentation.with({ $0.cancelled }) {
                    continuation.resume(throwing: PasscodeError.cancelled)
                    return
                }
                let dismiss = presentWalletAuthorization(prompt, window: window, completion: { authorized in
                    _ = presentation.modify { ($0.cancelled, nil) }
                    if authorized, let value = session.swap(nil) {
                        continuation.resume(returning: value)
                    } else {
                        session.swap(nil)?.invalidate()
                        continuation.resume(throwing: PasscodeError.cancelled)
                    }
                })
                _ = presentation.modify { ($0.cancelled, dismiss) }
            }
        }
    }, onCancel: {
        let dismiss = presentation.modify { (true, $0.dismiss) }.dismiss
        Queue.mainQueue().async {
            dismiss?()
        }
    })
}

private final class AppWalletUIAvatarView: WalletUIAvatarView {
    private let avatar: AvatarControl
    private let account: Account

    init(account: Account, font: NSFont) {
        self.account = account
        self.avatar = AvatarControl(font: font)
        super.init(frame: .zero)
        autoresizesSubviews = true
        avatar.autoresizingMask = [.width, .height]
        avatar.userInteractionEnabled = false
        addSubview(avatar)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        avatar.frame = bounds
    }

    override func update(peer: Peer?, synchronousLoad: Bool) {
        avatar.attemptLoadNextSynchronous = synchronousLoad
        avatar.setPeer(account: account, peer: peer)
    }
}

private func onchainGiftSaleErrorText(_ error: StarGiftOnchainSaleError) -> String {
    switch error {
    case .saleDisabled: return strings().walletUIIntegrationListingsUnavailable
    case .notForSale: return strings().walletUIIntegrationNotForSale
    case .priceChanged: return strings().walletUIIntegrationPriceChanged
    case .priceInvalid: return strings().walletUIIntegrationPriceInvalid
    case .notMinted: return strings().walletUIIntegrationNotMinted
    case .saleActive: return strings().walletUIIntegrationSaleActive
    case .saleInactive: return strings().walletUIIntegrationSaleInactive
    case .notOwner: return strings().walletUIIntegrationNotOwner
    case .itemNotFound: return strings().walletUIIntegrationGiftNotFound
    case .selfPurchase: return strings().walletUIIntegrationSelfPurchase
    case .walletUnavailable: return strings().walletUIIntegrationOpenWalletToContinue
    case .walletCreating: return strings().walletUIIntegrationWalletCreating
    case .transactionCreationFailed: return strings().walletUIIntegrationTransactionCreationFailed
    case .disallowedStarGift: return strings().giftSendDisallowError
    case .paidMessageRequired: return "This recipient requires payment for messages. Try sending the gift without a message." //TODOLANG
    case let .serverProvided(text): return text
    case .generic: return strings().unknownError
    }
}

@available(macOS 10.15, *)
private enum OnchainGiftWalletError: Error {
    case sale(StarGiftOnchainSaleError)
    case wallet(WalletContext.WalletError)
}

@available(macOS 10.15, *)
func canManageOnchainGift(context: AccountContext, gift: StarGift.UniqueGift, walletAddress: String?) -> Bool {
    if gift.isMySale || (gift.usesOnchainSale && gift.owner?.peerId == context.peerId) {
        return true
    }
    guard !gift.flags.contains(.isFixedSale), case let .address(owner) = gift.owner, let walletAddress else { return false }
    return WalletContext.isSelfTransfer(recipient: owner, walletAddress: walletAddress)
}

@available(macOS 10.15, *)
func performOnchainGiftWalletAction(
    context: AccountContext,
    window: Window,
    gift: StarGift.UniqueGift,
    action: StarGiftOnchainSaleAction,
    submitted: @escaping (@escaping () -> Void) -> Void,
    failed: @escaping (StarGiftOnchainSaleError) -> Void
) {
    let showSaleError: (StarGiftOnchainSaleError) -> Void = { error in
        failed(error)
        alert(for: window, info: onchainGiftSaleErrorText(error))
    }
    guard gift.usesOnchainSale else {
        showSaleError(.saleInactive)
        return
    }
    guard let wallet = context.walletContext, WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable else {
        showSaleError(.walletUnavailable)
        return
    }
    if case .creating = wallet.stateValue.phase {
        showSaleError(.walletCreating)
        return
    }
    guard case let .wallet(info) = wallet.stateValue.phase else {
        showSaleError(.walletUnavailable)
        return
    }

    if case .changePrice = action, !gift.canChangeOnchainSalePrice {
        showSaleError(.saleInactive)
        return
    }
    let ownsGift = canManageOnchainGift(context: context, gift: gift, walletAddress: info.address)
    if case .buy = action {
        guard !ownsGift else { showSaleError(.selfPurchase); return }
    } else {
        guard ownsGift else { showSaleError(.notOwner); return }
    }
    guard let operation = GiftOfferOperation(context: context, scope: "sale:\(gift.slug)") else {
        showModalText(for: window, text: strings().walletUIIntegrationListingTransactionInProgress)
        return
    }
    let environment = AppWalletUIEnvironment(context)
    WalletUI.walletEnsureSigningAccess(context: context, environment: environment, walletContext: wallet, window: window, next: {
        let preparation = context.engine.payments.requestStarGiftOnchainSalePayload(slug: gift.slug, action: action)
        |> mapError { OnchainGiftWalletError.sale($0) }
        |> mapToSignal { payload -> Signal<(WalletContext.PreparedTransfer, StarGiftOnchainSalePayload), OnchainGiftWalletError> in
            if !gift.isMySale, gift.isListedOnchain, case let .fixedSale(sale) = payload, case let .address(owner) = gift.owner,
               !WalletContext.isSelfTransfer(recipient: owner, walletAddress: info.address),
               !WalletContext.isSelfTransfer(recipient: sale.saleAddress, walletAddress: owner) {
                return .fail(.sale(.saleInactive))
            }
            let prepare: Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>
            switch payload {
            case let .telemint(sale):
                prepare = wallet.prepareStarGiftOnchainSaleTransfer(sale, walletAddress: info.address)
            case let .fixedSale(sale):
                prepare = wallet.prepareGiftOnchainFixedSaleTransfer(sale)
            }
            return prepare
            |> map { ($0, payload) }
            |> mapError { OnchainGiftWalletError.wallet($0) }
        }
        |> deliverOnMainQueue

        _ = showModalProgress(signal: preparation, for: window, timeout: 0).startStandalone(next: { prepared, payload in
            let saleAddress: String?
            let gaslessAvailable: Bool
            switch payload {
            case let .telemint(sale):
                saleAddress = nil
                gaslessAvailable = sale.gaslessAvailable
            case let .fixedSale(sale):
                saleAddress = sale.saleAddress
                gaslessAvailable = sale.gaslessMessages != nil
            }
            var confirmed = false
            let approve = {
                guard !confirmed else { return }
                confirmed = true
                operation.hold(until: prepared.expiresAt)
                WalletUI.submitWalletTransferDetached(context: context, environment: environment, walletContext: wallet, prepared: prepared, window: window, recipientName: nil, showTransferSuccess: false, submitted: {
                    submitted {
                        wallet.refreshCollectibles()
                        operation.finish()
                    }
                }, failed: {
                    operation.finish()
                    _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                })
            }
            let dismiss = {
                if !confirmed {
                    _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                }
            }

            presentOnchainGiftConfirmation(
                context: context, window: window, gift: gift, action: action,
                prepared: prepared, saleAddress: saleAddress, gaslessAvailable: gaslessAvailable,
                approved: approve, dismissed: dismiss
            )
        }, error: { error in
            switch error {
            case let .sale(error):
                if case .cancel = action, error == .saleInactive || error == .notForSale {
                    let lookup = context.engine.payments.getUniqueStarGift(slug: gift.slug)
                    |> map { gift -> StarGift.UniqueGift? in gift }
                    |> `catch` { _ in Signal<StarGift.UniqueGift?, NoError>.single(nil) }
                    |> deliverOnMainQueue
                    _ = lookup.startStandalone(next: { updated in
                        guard let updated, updated.id == gift.id, updated.slug == gift.slug,
                              !updated.isListedOnchain, !updated.isMySale, wallet.stateValue.walletAddress == info.address,
                              updated.owner?.peerId == context.peerId || canManageOnchainGift(context: context, gift: updated, walletAddress: info.address) else {
                            operation.finish()
                            showSaleError(error)
                            return
                        }
                        submitted {
                            wallet.refreshCollectibles()
                            operation.finish()
                        }
                    })
                } else {
                    showSaleError(error)
                }
            case .wallet(.authorizationCancelled):
                break
            case .wallet(.unavailable):
                showSaleError(.walletUnavailable)
            case let .wallet(.insufficientBalance(required)):
                if case .buy = action {
                    depositForOnchainGiftOffer(context: context, window: window, required: required, retry: {
                        performOnchainGiftWalletAction(context: context, window: window, gift: gift, action: action, submitted: submitted, failed: failed)
                    })
                } else {
                    showGiftOfferWalletError(.insufficientBalance(required: required), window: window)
                }
            case .wallet:
                alert(for: window, header: strings().walletSendControllerTransferFailedTitle, info: strings().walletSendControllerTransferFailedDetailedInfo)
            }
        })
    })
}

private let onchainGiftContractFeeLabel = "Contract fee" //TODOLANG

private func onchainGiftPlatformFee(_ amount: Int64, basisPoints: Int32) -> (amount: Int64, rate: String) {
    let rate = Int64(min(10_000, max(0, basisPoints)))
    let fee = starGiftOnchainPlatformFee(amount, basisPoints: basisPoints)
    let formatter = NumberFormatter()
    formatter.numberStyle = .percent
    formatter.maximumFractionDigits = 2
    let percentage = formatter.string(from: NSNumber(value: Double(rate) / 10_000)) ?? "\(Double(rate) / 100)%"
    return (fee, " (\(percentage))")
}

@available(macOS 10.15, *)
private func presentOnchainGiftConfirmation(
    context: AccountContext, window: Window, gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction,
    prepared: WalletContext.PreparedTransfer, saleAddress: String?, gaslessAvailable: Bool,
    approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let diamond = NSImage(named: "Wallet_TransactionGram")?.precomposed()
    func amountRow(_ label: String, _ amount: Int64, detail: String = "") -> InputDataTableBasedItem.Row {
        let formattedAmount = formatTonAmountText(amount, maxDecimalPositions: nil)
        let amountWithUnit = walletGramsUnitText(formattedAmount)
        let value = diamond == nil ? amountWithUnit : formattedAmount
        let text = NSMutableAttributedString()
        text.append(string: value, color: theme.colors.text, font: .normal(.text))
        text.append(string: detail, color: theme.colors.grayText, font: .normal(.text))
        return .init(
            left: .init(.initialize(string: label, color: theme.colors.text, font: .normal(.text))),
            right: .init(
                name: .init(text),
                leftView: diamond.map { diamond in
                    { previous in
                        let view = previous as? ImageView ?? ImageView()
                        view.image = diamond
                        view.setFrameSize(WalletDetailsTableRowItem.iconSize, WalletDetailsTableRowItem.iconSize)
                        view.contentGravity = .resizeAspect
                        view.isAccessibilityDecorative = true
                        return view
                    }
                },
                accessibilityValue: amountWithUnit + detail
            )
        )
    }

    let giftName = "\(gift.title) #\(gift.number)"
    let title: String
    let summary: String
    var rows: [InputDataTableBasedItem.Row] = []
    var paymentLabel = strings().walletUIIntegrationWalletTransfer
    var explanation: String?
    var fixedListingPrice: Int64?
    let showsNetworkFee = prepared.fee > 0 || prepared.gaslessAmount == nil
    let networkFee = showsNetworkFee ? strings().walletUIIntegrationNetworkFee(walletGramsUnitText(formatTonAmountText(prepared.fee, maxDecimalPositions: nil))) : nil
    if saleAddress == nil && gaslessAvailable {
        explanation = strings().walletUIIntegrationWalletMayCoverFee
    }
    switch action {
    case let .list(amount):
        title = saleAddress == nil ? strings().walletUIIntegrationListOnFragment : strings().walletUIIntegrationConfirmSale
        summary = strings().walletUIIntegrationListGiftConfirmation(giftName, fragmentGiftDisplayPrice(amount))
        rows.append(amountRow(strings().walletUIIntegrationListingPrice, amount))
        fixedListingPrice = saleAddress != nil ? amount : nil
    case let .changePrice(amount):
        title = strings().walletUIIntegrationChangePrice
        summary = strings().walletUIIntegrationChangePriceConfirmation(giftName, fragmentGiftDisplayPrice(amount))
        rows.append(amountRow(strings().walletUIIntegrationNewListingPrice, amount))
        fixedListingPrice = saleAddress != nil ? amount : nil
    case .cancel:
        let unlistTitle = "Unlist \(gift.title) #\(gift.number.formattedWithSeparator)" //TODOLANG
        let unlistSummary = "The gift will be removed from sale and stay in your wallet." //TODOLANG
        rows.append(amountRow(onchainGiftContractFeeLabel, prepared.amount))
        if let gaslessAmount = prepared.gaslessAmount {
            rows.append(amountRow(strings().walletUIIntegrationGaslessAlternative, gaslessAmount))
        }
        let note = networkFee.map { NSAttributedString.initialize(string: $0, color: theme.colors.grayText, font: .normal(.short)) }
        presentGiftWalletReview(
            context: context, window: window, gift: gift, title: unlistTitle, summary: unlistSummary,
            confirmationTitle: strings().giftUnlistConfirmOk, rows: rows, note: note,
            showsCloseButton: true, approved: approved, dismissed: dismissed
        )
        return
    case let .buy(amount, recipientId, _, _, _):
        title = saleAddress == nil ? strings().walletUIIntegrationBuyFromFragment : strings().walletUIIntegrationBuyOnBlockchain
        if let recipientId, recipientId != context.peerId {
            summary = strings().walletUIIntegrationBuyGiftForRecipient(giftName)
        } else {
            summary = strings().walletUIIntegrationBuyGift(giftName)
        }
        rows.append(amountRow(strings().walletUIIntegrationListingPrice, amount))
        paymentLabel = saleAddress == nil ? strings().walletUIIntegrationWalletPayment : strings().walletUIIntegrationContractPayment
        if saleAddress != nil {
            explanation = strings().walletUIIntegrationContractPaymentIncludesFees
        }
    }
    if let fixedListingPrice {
        let platformFee = onchainGiftPlatformFee(fixedListingPrice, basisPoints: gift.feeBps ?? 200)
        rows.append(amountRow(strings().walletTransactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate))
        rows.append(amountRow(strings().walletUIIntegrationYouReceive, fixedListingPrice - platformFee.amount))
        paymentLabel = onchainGiftContractFeeLabel
        explanation = networkFee
    }
    rows.append(amountRow(paymentLabel, prepared.amount))
    if fixedListingPrice == nil, showsNetworkFee {
        rows.append(amountRow(strings().walletUIIntegrationEstimatedNetworkFee, prepared.fee))
    }
    if let gaslessAmount = prepared.gaslessAmount {
        rows.append(amountRow(strings().walletUIIntegrationGaslessAlternative, gaslessAmount))
    }
    let addressLabel = saleAddress == nil ? strings().walletUIIntegrationRecipient : strings().walletUIIntegrationSaleContract
    let address = saleAddress ?? prepared.recipient
    rows.append(.init(
        left: .init(.initialize(string: addressLabel, color: theme.colors.text, font: .normal(.text))),
        right: .init(name: .init(walletAddressGrid(WalletContext.transferAddress(from: address, preserveBounce: true) ?? address, font: .code(.text), columnCount: 3)))
    ))
    let note = explanation.map { NSAttributedString.initialize(string: $0, color: theme.colors.grayText, font: .normal(.short)) }
    presentGiftWalletReview(
        context: context, window: window, gift: gift, title: title, summary: summary,
        confirmationTitle: strings().walletControllerConfirm, rows: rows, note: note,
        showsCloseButton: true, approved: approved, dismissed: dismissed
    )
}

@available(macOS 10.15, *)
func depositForOnchainGiftOffer(context: AccountContext, window: Window, required: Int64, retry: (() -> Void)? = nil) {
    fundOnchainGiftPurchase(context: context, window: window, required: required, retry: retry)
}

private func availableGramEarnings(context: AccountContext) -> Signal<Int64?, NoError> {
    let revenue = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: true)
    return revenue.state
    |> filter { $0.stats != nil }
    |> map { state -> Int64? in
        withExtendedLifetime(revenue) {
            guard let balances = state.stats?.balances, balances.withdrawEnabled else { return nil }
            return balances.availableBalance.amount.value
        }
    }
    |> take(1)
    |> timeout(4, queue: .mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue
}

@available(macOS 10.15, *)
private func fundOnchainGiftPurchase(context: AccountContext, window: Window, required: Int64, retry: (() -> Void)?,
                                    form: StarGiftOnchainOfferFundingForm? = nil) {
    guard form?.isCurrent() != false else {
        form?.finishPreparation()
        return
    }
    guard let wallet = context.walletContext, let address = wallet.stateValue.walletAddress else {
        form?.finishPreparation()
        form?.reopen()
        showWallet(context: context, for: window)
        return
    }
    let deposit = {
        form?.close()
        showModal(with: WalletUI.WalletReceiveController(context: context, environment: AppWalletUIEnvironment(context),
                                                         walletContext: wallet, address: address, closed: form?.reopen), for: window)
    }
    guard required > 0, let balance = wallet.stateValue.balance.currentValue, required > balance else {
        deposit()
        return
    }

    let earnings = availableGramEarnings(context: context)
    let funding = form == nil ? showModalProgress(signal: earnings, for: window) : earnings
    _ = funding.startStandalone(next: { earnings in
        guard form?.isCurrent() != false, wallet.stateValue.walletAddress == address,
              let latestBalance = wallet.stateValue.balance.currentValue else {
            form?.finishPreparation()
            return
        }
        if latestBalance >= required, let retry {
            retry()
            return
        }
        guard let amount = earnings, required > latestBalance, amount >= required - max(0, latestBalance) else {
            deposit()
            return
        }
        let title = strings().walletUIIntegrationUseGramEarnings
        let price = walletGramsUnitText(formatTonAmountText(amount, maxDecimalPositions: nil))
        let summary = strings().walletUIIntegrationMoveGramEarnings(price)
        let data = ModalAlertData(title: title, info: summary, ok: strings().walletTransactionControllerProceed,
                                  mode: .confirm(text: strings().modalCancel, isThird: false), showCloseButton: true)
        var proceeded = false
        form?.close()
        showModalAlert(for: window, data: data, completion: { _ in
            proceeded = true
            var withdrawalPending = false
            var passwordClosed = false
            let password = InputPasswordController(context: context, title: title,
                desc: strings().walletUIIntegrationMoveEarningsPassword(price),
                checker: { password in
                    Signal { subscriber in
                        guard wallet.stateValue.walletAddress == address,
                              let operation = GiftOfferOperation(context: context, scope: "earnings-withdrawal") else {
                            subscriber.putError(.generic)
                            return EmptyDisposable
                        }
                        withdrawalPending = true
                        let request = context.engine.payments.withdrawTonRevenueToWallet(password: password, amount: amount)
                        |> timeout(60, queue: .mainQueue(), alternate: .fail(.outcomeUnknown))
                        |> deliverOnMainQueue
                        _ = request.startStandalone(error: { error in
                            withExtendedLifetime(operation) {
                                if error == .outcomeUnknown {
                                    operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                                    subscriber.putCompletion()
                                    form?.reopen()
                                    showModalText(for: window, text: strings().walletUIIntegrationCheckWithdrawalStatus, title: strings().walletUIIntegrationWithdrawalStatusUnknown, forceDark: true)
                                } else {
                                    withdrawalPending = false
                                    if passwordClosed {
                                        form?.reopen()
                                    }
                                    subscriber.putError(tonWalletWithdrawalPasswordError(error))
                                }
                            }
                        }, completed: {
                            operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                            subscriber.putCompletion()
                            let refresh = wallet.refreshBalance()
                            let confirmed = wallet.state
                            |> filter { $0.walletAddress == address && ($0.balance.currentValue ?? 0) >= required }
                            |> map { _ in true }
                            |> take(1)
                            |> timeout(30, queue: .mainQueue(), alternate: .single(false))
                            _ = confirmed.startStandalone(next: { funded in
                                refresh.dispose()
                                if funded, let retry {
                                    retry()
                                } else {
                                    let title = funded ? strings().walletUIIntegrationWalletBalanceUpdated : strings().walletUIIntegrationWithdrawalSubmitted
                                    let text = funded ? strings().walletUIIntegrationEarningsInWallet : strings().walletUIIntegrationAwaitWalletFunds
                                    form?.reopen()
                                    showModalText(for: window, text: text, title: title, forceDark: true)
                                }
                            })
                        })
                        return EmptyDisposable
                    }
                })
            password.current.onDeinit = {
                passwordClosed = true
                if !withdrawalPending {
                    form?.reopen()
                }
            }
            showModal(with: password, for: window)
        }, onDeinit: {
            if !proceeded {
                form?.reopen()
            }
        })
    })
}

@available(macOS 10.15, *)
func canMakeStarGiftOnchainOffer(context: AccountContext, gift: StarGift.UniqueGift) -> Bool {
    guard context.walletContext != nil, WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable,
          gift.giftAddress != nil, !gift.slug.isEmpty, gift.hostPeerId != context.peerId,
          !gift.flags.contains(.isBurned), !gift.isMySale, !gift.isListedOnchain, gift.resellAmounts?.isEmpty != false,
          case let .address(owner) = gift.owner else {
        return false
    }
    return !WalletContext.isSelfTransfer(recipient: owner, walletAddress: giftWalletAddress(context))
}

private final class GiftOfferOperation {
    private static let active = Atomic(value: Set<String>())
    private static let defaultsKey = "onchainGiftOfferSubmissions"
    private let key: String
    private var isActive = true

    init?(context: AccountContext, scope: String) {
        let key = "\(context.account.id.int64):\(scope)"
        let stored = Self.holds.filter { $0.value > Int(context.timestamp) }
        UserDefaults.standard.set(stored, forKey: Self.defaultsKey)
        guard stored[key] == nil else { return nil }
        var acquired = false
        _ = Self.active.modify { keys in
            var keys = keys
            acquired = keys.insert(key).inserted
            return keys
        }
        guard acquired else { return nil }
        self.key = key
    }

    private static var holds: [String: Int] {
        return UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]
    }

    func hold(until timestamp: Int32?) {
        var stored = Self.holds
        stored[key] = timestamp.map(Int.init)
        UserDefaults.standard.set(stored, forKey: Self.defaultsKey)
    }

    func finish() {
        self.hold(until: nil)
        self.release()
    }

    private func release() {
        guard self.isActive else { return }
        self.isActive = false
        _ = Self.active.modify { keys in
            var keys = keys
            keys.remove(key)
            return keys
        }
    }

    deinit {
        self.release()
    }
}

private struct GiftOfferIntent: Hashable {
    private static let ids = Atomic(value: [GiftOfferIntent: (id: Int64, date: Date)]())

    let account: Int64
    let slug: String
    let amount: Int64
    let duration: Int32

    var randomId: Int64 {
        let date = Date()
        return Self.ids.modify { current in
            var ids = current
            if ids[self] == nil {
                if ids.count >= 128, let oldest = ids.min(by: { $0.value.date < $1.value.date })?.key {
                    ids.removeValue(forKey: oldest)
                }
                ids[self] = (Int64.random(in: 1...Int64.max), date)
            }
            return ids
        }[self]!.id
    }

    func forget() {
        _ = Self.ids.modify { current in
            var ids = current
            ids.removeValue(forKey: self)
            return ids
        }
    }
}

@available(macOS 10.15, *)
func sendStarGiftOnchainOffer(context: AccountContext, window: Window, gift: StarGift.UniqueGift, amount grossAmount: Int64, duration: Int32, fundingForm: StarGiftOnchainOfferFundingForm?, checkEarnings: Bool = true) {
    guard fundingForm?.isCurrent() != false else {
        fundingForm?.finishPreparation()
        return
    }
    guard canMakeStarGiftOnchainOffer(context: context, gift: gift) else {
        fundingForm?.finishPreparation()
        fundingForm?.reopen()
        alert(for: window, info: strings().walletUIIntegrationGiftOfferIneligible)
        return
    }
    if let fundingForm, checkEarnings, let wallet = context.walletContext,
       let balance = wallet.stateValue.balance.currentValue, grossAmount > balance {
        let address = wallet.stateValue.walletAddress
        _ = availableGramEarnings(context: context).startStandalone(next: { earnings in
            guard fundingForm.isCurrent(), wallet.stateValue.walletAddress == address,
                  let latestBalance = wallet.stateValue.balance.currentValue else {
                fundingForm.finishPreparation()
                return
            }
            guard latestBalance >= grossAmount || (earnings ?? 0) >= grossAmount - max(0, latestBalance) else {
                fundOnchainGiftPurchase(context: context, window: window, required: 0, retry: nil, form: fundingForm)
                return
            }
            sendStarGiftOnchainOffer(context: context, window: window, gift: gift, amount: grossAmount, duration: duration,
                                     fundingForm: fundingForm, checkEarnings: false)
        })
        return
    }
    let intent = GiftOfferIntent(account: context.account.id.int64, slug: gift.slug, amount: grossAmount, duration: duration)
    func requestOffer(retryExpired: Bool) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
        return context.engine.payments.sendStarGiftOnchainOffer(slug: gift.slug, amount: grossAmount, duration: duration, randomId: intent.randomId)
        |> deliverOnMainQueue
        |> `catch` { error -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> in
            if error.description.contains("INTENT_EXPIRED") {
                intent.forget()
                if retryExpired, fundingForm?.isCurrent() != false {
                    return requestOffer(retryExpired: false)
                }
            }
            return .fail(error)
        }
    }
    performGiftOfferTransfer(context: context, window: window, scope: "gift:\(gift.slug)", gift: gift, amount: grossAmount, decision: nil, fundingForm: fundingForm, forgetIntent: intent.forget, retry: {
        sendStarGiftOnchainOffer(context: context, window: window, gift: gift, amount: grossAmount, duration: duration,
                                 fundingForm: fundingForm, checkEarnings: false)
    }, request: {
        requestOffer(retryExpired: true)
    })
}

@available(macOS 10.15, *)
func resolveStarGiftOnchainOffer(context: AccountContext, messageId: MessageId, decision: StarGiftOnchainOfferDecision) {
    let window = context.window
    let loadCard = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
    |> map { $0.flatMap { StarGiftOnchainOfferCard(message: $0._asMessage()) } }
    |> deliverOnMainQueue
    _ = loadCard.startStandalone(next: { card in
        guard let card, card.allows(decision, at: context.timestamp), let gift = card.offer.gift.unique else {
            alert(for: window, info: strings().walletUIIntegrationOfferUnavailable)
            return
        }
        let scope = "card:\(card.messageId.id)"
        let isStillAvailable = loadCard |> map { current in
            return current?.offer.offerId == card.offer.offerId && current?.allows(decision, at: context.timestamp) == true
        }
        switch decision {
        case .accept:
            performGiftOfferTransfer(context: context, window: window, scope: scope, gift: gift, amount: card.offer.amount, decision: .accept,
                                     feeBasisPoints: card.offer.feeBps, offerId: card.offer.offerId, messageId: card.messageId,
                                     isStillAvailable: isStillAvailable, request: {
                return context.engine.payments.acceptStarGiftOnchainOffer(offerMessageId: card.messageId.id)
            })
        case .cancel:
            performGiftOfferTransfer(context: context, window: window, scope: scope, gift: gift, amount: card.offer.amount, decision: .cancel, offerId: card.offer.offerId, messageId: card.messageId, isStillAvailable: isStillAvailable, request: {
                return context.engine.payments.cancelStarGiftOnchainOffer(offerMessageId: card.messageId.id)
            })
        case .decline:
            guard let operation = GiftOfferOperation(context: context, scope: scope) else {
                showGiftOfferInProgress(window)
                return
            }
            verifyAlert(for: window, information: strings().chatServiceOfferRejectConfirm, ok: strings().chatServiceOfferReject, successHandler: { _ in
                _ = isStillAvailable.startStandalone(next: { available in
                    guard available else {
                        alert(for: window, info: strings().walletUIIntegrationOfferUnavailable)
                        return
                    }
                    let request = context.engine.payments.declineStarGiftOnchainOffer(offerMessageId: card.messageId.id)
                    _ = (request |> deliverOnMainQueue).startStandalone(error: { error in
                        withExtendedLifetime(operation) {
                            showGiftOfferRequestError(error, context: context, window: window)
                        }
                    }, completed: {
                        operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                        _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: card.messageId, offerId: card.offer.offerId, flags: .declined).startStandalone()
                        showModalText(for: window, text: strings().walletUIIntegrationAwaitOnchainConfirmation, title: strings().walletUIIntegrationDeclineRequested, forceDark: true)
                    })
                })
            })
        }
    })
}

private func showGiftOfferInProgress(_ window: Window) {
    showModalText(for: window, text: strings().walletUIIntegrationCheckServiceChat, title: strings().walletUIIntegrationOfferActionInProgress, forceDark: true)
}

@available(macOS 10.15, *)
private func showGiftOfferRequestError(_ error: TonApiRequestError, context: AccountContext, window: Window) {
    let description = error.description
    let text: String
    if error.code == 420 {
        text = strings().walletUIIntegrationTooManyAttempts
    } else if description.hasPrefix("WALLET_") || description.contains("WALLET_REQUIRED") || description.contains("WALLET_NOT_FOUND") {
        verifyAlert(for: window, information: strings().walletUIIntegrationSetUpWalletForOffer, ok: strings().walletUIIntegrationOpenWallet, successHandler: { _ in
            showWallet(context: context, for: window)
        })
        return
    } else if description.contains("OFFER_ALREADY_ACTIVE") {
        text = "You already have an active offer for this gift. Withdraw it in your chat with Telegram to make a new one." //TODOLANG
    } else if description.contains("OFFER_INTENT_CONFLICT") {
        text = "Your previous offer for this gift is still being processed. Please try again in a minute." //TODOLANG
    } else if description.contains("NOT_MINTED") {
        text = "This gift isn't on the blockchain yet." //TODOLANG
    } else if description.contains("SELF") {
        text = strings().walletUIIntegrationSelfPurchase
    } else if description.contains("ON_SALE") || description.contains("SALE_ACTIVE") || description.contains("RESALE") {
        text = "This gift is listed for sale. Remove it from sale first to accept the offer." //TODOLANG
    } else if description.contains("NOT_OWNER") || description.contains("OWNER_INVALID") {
        text = "This gift is no longer in your wallet." //TODOLANG
    } else if description.contains("AMOUNT") || description.contains("PRICE") {
        text = "This price is outside the allowed range." //TODOLANG
    } else {
        text = strings().walletUIIntegrationOfferActionUnavailable
    }
    alert(for: window, info: text)
}

@available(macOS 10.15, *)
private enum GiftOfferPreparationError: Error {
    case request(TonApiRequestError)
    case staleOffer
    case wallet(WalletContext.WalletError)
}

@available(macOS 10.15, *)
private func performGiftOfferTransfer(
    context: AccountContext,
    window: Window,
    scope: String,
    gift: StarGift.UniqueGift,
    amount: Int64,
    decision: StarGiftOnchainOfferDecision?,
    feeBasisPoints: Int32? = nil,
    offerId: Int64? = nil,
    messageId: MessageId? = nil,
    isStillAvailable: Signal<Bool, NoError> = .single(true),
    fundingForm: StarGiftOnchainOfferFundingForm? = nil,
    forgetIntent: (() -> Void)? = nil,
    retry: (() -> Void)? = nil,
    request: @escaping () -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError>
) {
    guard let wallet = context.walletContext, WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable else {
        fundingForm?.finishPreparation()
        alert(for: window, info: strings().walletUIIntegrationWalletUnavailable)
        return
    }
    guard case let .wallet(info) = wallet.stateValue.phase else {
        fundingForm?.finishPreparation()
        verifyAlert(for: window, information: strings().walletUIIntegrationSetUpWalletForOffer, ok: strings().walletUIIntegrationOpenWallet, successHandler: { _ in
            showWallet(context: context, for: window)
        })
        return
    }

    let environment = AppWalletUIEnvironment(context)
    WalletUI.walletEnsureSigningAccess(context: context, environment: environment, walletContext: wallet, window: window, cancelled: fundingForm?.finishPreparation, next: {
        guard fundingForm?.isCurrent() != false else {
            fundingForm?.finishPreparation()
            return
        }
        guard let operation = GiftOfferOperation(context: context, scope: scope) else {
            fundingForm?.finishPreparation()
            showGiftOfferInProgress(window)
            return
        }
        let preparation = isStillAvailable
        |> castError(GiftOfferPreparationError.self)
        |> mapToSignal { available -> Signal<StarGiftOnchainOfferTransaction, GiftOfferPreparationError> in
            guard available else { return .fail(.staleOffer) }
            return request() |> mapError(GiftOfferPreparationError.request)
        }
        |> mapToSignal { transaction -> Signal<(WalletContext.PreparedTransfer, StarGiftOnchainOfferTransaction), GiftOfferPreparationError> in
            guard offerId == nil || offerId == transaction.offerId else { return .fail(.staleOffer) }
            return wallet.prepareStarGiftOnchainOfferTransfer(transaction, walletAddress: info.address)
            |> map { ($0, transaction) }
            |> mapError(GiftOfferPreparationError.wallet)
        }
        let result = fundingForm == nil ? showModalProgress(signal: preparation, for: window, timeout: 0) : (preparation |> deliverOnMainQueue)
        _ = result.startStandalone(next: { prepared, transaction in
            guard fundingForm?.isCurrent() != false else {
                fundingForm?.finishPreparation()
                _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                return
            }
            guard prepared.expiresAt > context.timestamp else {
                if transaction.expiresAt <= context.timestamp {
                    forgetIntent?()
                }
                fundingForm?.finishPreparation()
                fundingForm?.reopen()
                _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                showGiftOfferWalletError(.preparedTransferExpired, window: window)
                return
            }
            fundingForm?.close()
            presentGiftOfferWalletReview(
                context: context, window: window, gift: gift, amount: amount, decision: decision, feeBasisPoints: feeBasisPoints,
                transaction: transaction, prepared: prepared, approved: {
                    _ = isStillAvailable.startStandalone(next: { available in
                        guard available, prepared.expiresAt > context.timestamp else {
                            if transaction.expiresAt <= context.timestamp {
                                forgetIntent?()
                            }
                            fundingForm?.reopen()
                            _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                            alert(for: window, info: strings().walletUIIntegrationOfferActionExpired)
                            return
                        }
                        operation.hold(until: prepared.expiresAt)
                        let didSend = Atomic(value: false)
                        let submission = wallet.submitTransfer(prepared, stageUpdated: { stage in
                            if stage == .submitted {
                                _ = didSend.swap(true)
                            }
                        })
                        _ = (submission |> deliverOnMainQueue).startStandalone(next: { pending in
                            withExtendedLifetime(operation) {
                                if pending.status == .submissionUnknown {
                                    showModalText(for: window, text: strings().walletUIIntegrationCheckServiceChat, title: strings().walletUIIntegrationSubmissionStatusUnknown, forceDark: true)
                                } else if decision == nil {
                                    forgetIntent?()
                                    showModalText(for: window, text: strings().walletUIIntegrationAwaitOnchainConfirmation, title: strings().walletUIIntegrationOfferSubmitted, forceDark: true, onPresented: { notice in
                                        observeFundedGiftOffer(context: context, window: window, offerId: transaction.offerId, submissionNotice: notice)
                                    })
                                } else {
                                    if let messageId, let offerId, didSend.with({ $0 }) {
                                        let flags: StarGiftOnchainOffer.Flags = decision == .accept ? .accepting : .cancelling
                                        _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: messageId, offerId: offerId, flags: flags).startStandalone()
                                    }
                                    showModalText(for: window, text: strings().walletUIIntegrationAwaitOnchainConfirmation, title: strings().walletUIIntegrationSubmittedToWallet, forceDark: true)
                                }
                            }
                        }, error: { error in
                            if !didSend.with({ $0 }) {
                                operation.hold(until: nil)
                                fundingForm?.reopen()
                            }
                            showGiftOfferWalletError(error, window: window)
                        })
                    })
                }, dismissed: {
                    fundingForm?.reopen()
                    withExtendedLifetime(operation) {
                        _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                    }
                }
            )
        }, error: { error in
            withExtendedLifetime(operation) {
                guard fundingForm?.isCurrent() != false else {
                    fundingForm?.finishPreparation()
                    return
                }
                if case let .wallet(.insufficientBalance(required)) = error, decision == nil {
                    operation.finish()
                    fundOnchainGiftPurchase(context: context, window: window, required: required, retry: retry, form: fundingForm)
                    return
                }
                fundingForm?.finishPreparation()
                fundingForm?.reopen()
                switch error {
                case let .request(error):
                    showGiftOfferRequestError(error, context: context, window: window)
                case let .wallet(error):
                    showGiftOfferWalletError(error, window: window)
                case .staleOffer:
                    alert(for: window, info: strings().walletUIIntegrationOfferUnavailable)
                }
            }
        })
    })
}

private func giftOfferDeadline(_ timestamp: Int32) -> String {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("MMMMdjm")
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
}

private func observeFundedGiftOffer(context: AccountContext, window: Window, offerId: Int64, submissionNotice: ModalViewController) {
    let telegram = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777000))
    let history = context.account.postbox.aroundMessageHistoryViewForLocation(
        .peer(peerId: telegram, threadId: nil), anchor: .upperBound,
        ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, trackHoles: false, clipHoles: false,
        fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
        namespaces: .just([Namespaces.Message.Cloud]), orderStatistics: []
    )
    let funded = history
    |> map { view, _, _ in
        view.entries.lazy.compactMap { StarGiftOnchainOfferCard(message: $0.message) }.first {
            $0.offer.offerId == offerId && $0.allows(.cancel, at: context.timestamp)
        }?.offer
    }
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(60, queue: .mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue
    _ = funded.startStandalone(next: { [weak window, weak context, weak submissionNotice] offer in
        guard let window, let context, let offer, offer.expiresAt > context.timestamp else { return }
        let amount = formatTonAmountText(offer.amount, maxDecimalPositions: nil)
        submissionNotice?.close()
        showModalText(for: window, text: strings().walletUIIntegrationGramHeldUntil(amount, giftOfferDeadline(offer.expiresAt)), title: strings().walletUIIntegrationOfferSent, forceDark: true)
    })
}

@available(macOS 10.15, *)
private func presentGiftOfferWalletReview(
    context: AccountContext, window: Window, gift: StarGift.UniqueGift, amount: Int64,
    decision: StarGiftOnchainOfferDecision?, feeBasisPoints: Int32?, transaction: StarGiftOnchainOfferTransaction,
    prepared: WalletContext.PreparedTransfer, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    let giftName = "\(gift.title) #\(gift.number)"
    func gramPrice(_ value: Int64) -> String {
        walletGramsUnitText(formatTonAmountText(value, maxDecimalPositions: nil))
    }
    let price = gramPrice(amount)
    let networkFee = strings().walletUIIntegrationNetworkFee(gramPrice(prepared.fee))
    let title: String
    let summary: String
    let confirm: String
    var rows: [InputDataTableBasedItem.Row] = []

    let gramIcon = NSImage(named: "Wallet_TransactionGram")?.precomposed()
    func row(_ label: String, _ value: String, gram: Bool = false, detail: String? = nil) -> InputDataTableBasedItem.Row {
        let text = NSMutableAttributedString(string: value, attributes: [.foregroundColor: theme.colors.text, .font: NSFont.normal(.text)])
        if let detail {
            text.append(string: detail, color: theme.colors.grayText, font: .normal(.text))
        }
        return .init(
            left: .init(.initialize(string: label, color: theme.colors.text, font: .normal(.text))),
            right: .init(name: .init(text), leftView: gram ? { previous in
                let view = previous as? ImageView ?? ImageView()
                view.image = gramIcon
                view.setFrameSize(16, 16)
                view.isAccessibilityDecorative = true
                view.contentGravity = .resizeAspect
                return view
            } : nil, accessibilityValue: gram ? walletGramsUnitText(value) + (detail ?? "") : nil)
        )
    }
    func gramRow(_ label: String, _ amount: Int64, detail: String? = nil) -> InputDataTableBasedItem.Row {
        row(label, formatTonAmountText(amount, maxDecimalPositions: nil), gram: true, detail: detail)
    }
    let platformFee = onchainGiftPlatformFee(amount, basisPoints: feeBasisPoints ?? gift.feeBps ?? 200)
    switch decision {
    case .accept:
        title = strings().walletUIIntegrationConfirmSale
        summary = strings().walletUIIntegrationSellGiftConfirmation(giftName, price)
        confirm = strings().starNftSellButtonSell
        let fiat = starGiftOnchainOfferFiatEstimate(amount, context: context).map { " (\($0))" }
        rows = [
            gramRow(strings().walletUIIntegrationPrice, amount, detail: fiat),
            gramRow(strings().walletTransactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate),
            gramRow(strings().walletUIIntegrationYouReceive, amount - platformFee.amount),
            gramRow(onchainGiftContractFeeLabel, prepared.amount),
        ]
        if let gaslessAmount = prepared.gaslessAmount {
            rows.append(gramRow(strings().walletUIIntegrationGaslessAlternative, gaslessAmount))
        }
        rows += getTransferAttributesRows(gift: gift, includeValue: false, orderForSale: true)
        rows.append(row(strings().giftUniqueAvailability, strings().walletUIIntegrationIssuedAvailabilityOther(Int(gift.availability.issued), gift.availability.issued.formattedWithSeparator, gift.availability.total.formattedWithSeparator)))
    case .cancel:
        title = strings().walletUIIntegrationWithdrawOffer
        if let fine = transaction.fine, fine > 0 {
            let fee = gramPrice(fine)
            summary = strings().walletUIIntegrationEarlyWithdrawalCost(fee, strings().walletUIIntegrationRefundAfterConfirmation)
            confirm = strings().walletUIIntegrationWithdrawForFee(fee)
        } else {
            summary = strings().walletUIIntegrationWithdrawOfferConfirmation(price, giftName)
            confirm = strings().fragmentStarWithdraw
        }
    case .decline:
        dismissed()
        return
    case nil:
        title = strings().starGiftOfferConfirmTitle
        summary = strings().walletUIIntegrationOfferGiftConfirmation(price, giftName)
        confirm = strings().walletUIIntegrationConfirm
        let ownerReceives = "Owner receives" //TODOLANG
        rows = [
            gramRow(strings().walletUIIntegrationYourOffer, amount),
            gramRow(strings().walletTransactionControllerPlatformFee, platformFee.amount, detail: platformFee.rate),
            gramRow(ownerReceives, amount - platformFee.amount),
        ]
        if prepared.amount >= amount {
            rows.append(gramRow(onchainGiftContractFeeLabel, prepared.amount - amount))
        }
        rows.append(gramRow(strings().walletUIIntegrationContractPayment, prepared.amount))
        rows.append(row(strings().walletUIIntegrationYouReceive, giftName))
        rows.append(row(strings().walletUIIntegrationOfferExpires, giftOfferDeadline(transaction.expiresAt)))
    }

    let note = NSMutableAttributedString()
    if decision == nil {
        let refund = "If the seller declines your offer or it expires, any refund amount will be shown in the Telegram service chat.\n" //TODOLANG
        note.append(string: refund, color: theme.colors.text, font: .normal(.text))
    } else if decision == .cancel {
        let contractPayment = "\(strings().walletUIIntegrationContractPayment): \(gramPrice(prepared.amount))\n"
        note.append(string: contractPayment, color: theme.colors.grayText, font: .normal(.short))
    }
    if prepared.fee > 0 || prepared.gaslessAmount == nil {
        note.append(string: networkFee, color: theme.colors.grayText, font: .normal(.short))
    }
    presentGiftWalletReview(
        context: context, window: window, gift: decision == .cancel ? nil : gift, title: title, summary: summary,
        confirmationTitle: confirm, rows: rows, note: note.length > 0 ? note : nil, showsCloseButton: decision == nil || decision == .cancel,
        approved: approved, dismissed: dismissed
    )
}

@available(macOS 10.15, *)
private func presentGiftWalletReview(
    context: AccountContext, window: Window, gift: StarGift.UniqueGift?, title: String, summary: String,
    confirmationTitle: String, rows: [InputDataTableBasedItem.Row], note: NSAttributedString?,
    showsCloseButton: Bool, approved: @escaping () -> Void, dismissed: @escaping () -> Void
) {
    var closeReview: () -> Void = {}
    var confirmed = false
    let confirm = {
        guard !confirmed else { return }
        confirmed = true
        closeReview()
        approved()
    }
    let finish = {
        if !confirmed {
            dismissed()
        }
    }
    let makeTable: ((NSSize, AnyHashable) -> TableRowItem)? = rows.isEmpty ? nil : { size, stableId in
        InputDataTableBasedItem(size, stableId: stableId, viewType: .singleItem, rows: rows, context: context)
    }
    let makeNote: ((NSSize, AnyHashable) -> TableRowItem)? = note.map { note in
        return { size, stableId in
            GeneralTextRowItem(size, stableId: stableId, text: note, alignment: .center,
                               inset: NSEdgeInsets(left: 20, right: 20, top: showsCloseButton && gift != nil ? 10 : 5, bottom: 5),
                               centerViewAlignment: true, detectLinks: false, viewType: .plain(.single))
        }
    }
    guard let gift else {
        let table = makeTable.map { make in ModalAlertData.Footer(id: "review", value: { size, stableId, _, _ in make(size, stableId) }) }
        let footerNote = makeNote.map { make in ModalAlertData.Footer(id: "review_note", value: { size, stableId, _, _ in make(size, stableId) }) }
        var data = ModalAlertData(title: title, info: summary, ok: confirmationTitle,
                                  mode: .confirm(text: strings().modalCancel, isThird: false),
                                  footer: table ?? footerNote, footer1: table == nil ? nil : footerNote,
                                  width: 300, showCloseButton: showsCloseButton)
        data.stacksButtons = true
        data.infoEmphasisFont = .bold(.text)
        closeReview = showDismissableModalAlert(for: window, data: data, completion: { _ in confirm() }, onDeinit: finish)
        return
    }

    var entries: [InputDataEntry] = []
    func append(_ id: String, _ item: @escaping (NSSize, AnyHashable) -> TableRowItem) {
        entries.append(.custom(sectionId: 0, index: Int32(entries.count), value: .none, identifier: .init(id), equatable: nil, comparable: nil, item: { item($0, $1) }))
    }
    let summaryText = NSAttributedString.initialize(string: summary, color: theme.colors.darkGrayText, font: .normal(.text)).detectBold(with: .bold(.text))
    append("gift") { size, stableId in
        TransferUniqueGiftHeaderItem(size, stableId: stableId, gift: gift, context: context,
                                     transferType: .onchainConfirmation(title),
                                     close: showsCloseButton ? { closeReview() } : nil)
    }
    append("summary") { size, stableId in
        GeneralTextRowItem(size, stableId: stableId, text: summaryText, alignment: .center,
                           inset: NSEdgeInsets(left: 20, right: 20, top: 0, bottom: 20),
                           centerViewAlignment: true, detectLinks: false, viewType: .plain(.single))
    }
    if let makeTable {
        append("review", makeTable)
    }
    if let makeNote {
        append("review_note", makeNote)
    }
    let controller = InputDataController(dataSignal: .single(InputDataSignalValue(entries: entries)), title: "", hasDone: false)
    controller.analyticsScreen = .appAlert
    controller.validateData = { _ in
        confirm()
        return .none
    }
    controller.onDeinit = finish
    let colors = theme.colors
    let monochrome = colors.parent.isMonochrome
    controller.getBackgroundColor = {
        monochrome ? (colors.isDark ? colors.grayBackground : colors.background) : colors.listBackground
    }
    let interactions = ModalInteractions(acceptTitle: confirmationTitle, accept: confirm, cancelTitle: strings().modalCancel, cancel: {
        closeReview()
    }, height: 80)
    interactions.glassButtons = true
    let modal = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(320, 0))
    modal.horizontalInset = 120
    modal._hasBorder = monochrome
    closeReview = { [weak modal] in
        modal?.close()
    }
    showModal(with: modal, for: window, animationType: .scaleCenter)
}

@available(macOS 10.15, *)
private func showGiftOfferWalletError(_ error: WalletContext.WalletError, window: Window) {
    switch error {
    case .authorizationCancelled:
        break
    case let .insufficientBalance(required):
        alert(for: window, header: strings().walletSendControllerTransferFailedTitle, info: strings().walletUIIntegrationRequiredWalletBalance(fragmentGiftDisplayPrice(required)))
    case .preparedTransferExpired:
        alert(for: window, info: strings().walletUIIntegrationOfferActionExpired)
    default:
        alert(for: window, header: strings().walletSendControllerTransferFailedTitle, info: strings().walletSendControllerTransferFailedDetailedInfo)
    }
}

private func walletUICopyToClipboard(_ text: String) {
    copyToClipboard(text)
}

@available(macOS 10.15, *)
func preloadWalletPeerCard(context: AccountContext, card: WalletCard) {
    WalletUI.preloadWalletPeerCard(context: context, card: card)
}

@available(macOS 10.15, *)
func widgetWalletAvailable(_ context: AccountContext) -> Bool {
    context.walletContext != nil && WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable
}

@available(macOS 10.15, *)
func openWidgetWallet(context: AccountContext, message: Message, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    let bot: TelegramUser?
    if let inline = message.inlineBotAttribute, let id = inline.peerId {
        bot = message.peers[id] as? TelegramUser
    } else if let author = message.forwardInfo?.author as? TelegramUser, author.botInfo != nil {
        bot = author
    } else {
        bot = message.author as? TelegramUser
    }
    guard let bot else { complete(.failure(.notAllowed)); return }
    let messageId = message.id
    openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: { queryType, data in
        context.engine.messages.requestBotWidgetQueryAnswer(messageId: messageId, data: data, queryType: queryType)
    }, complete: complete)
}

@available(macOS 10.15, *)
func openProfileWidgetWallet(context: AccountContext, bot: TelegramUser, call: WidgetSandbox.WalletCall, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    let botId = bot.id
    openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: { queryType, data in
        context.engine.peers.requestBotProfileWidgetQueryAnswer(botId: botId, data: data, queryType: queryType)
    }, complete: complete)
}

@available(macOS 10.15, *)
private func openWidgetWallet(context: AccountContext, bot: TelegramUser, call: WidgetSandbox.WalletCall, queryAnswer: @escaping (BotWidgetQueryType, Data) -> Signal<Data?, BotWidgetQueryError>, complete: @escaping (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void) {
    guard widgetWalletAvailable(context), let wallet = context.walletContext else { complete(.failure(.notAllowed)); return }
    guard bot.botInfo != nil else { complete(.failure(.notAllowed)); return }
    let hasSigningWallet: Bool
    if case let .wallet(info) = wallet.stateValue.phase { hasSigningWallet = info.canSign } else { hasSigningWallet = false }
    if !hasSigningWallet {
        let waiting = MetaDisposable()
        let demand = wallet.beginWalletScreenUpdates()
        var resuming = false
        let setup = WalletUI.WalletController(context: context, environment: AppWalletUIEnvironment(context), walletContext: wallet)
        let closed = setup.onDeinit
        setup.onDeinit = {
            closed?()
            waiting.dispose()
            demand.dispose()
            if !resuming { complete(.failure(.rejected)) }
        }
        waiting.set((wallet.state |> deliverOnMainQueue |> filter { state in
            if case let .wallet(info) = state.phase { return info.canSign }
            return false
        } |> take(1)).start(next: { [weak setup] _ in
            resuming = true
            setup?.close()
            openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: queryAnswer, complete: complete)
        }))
        showModal(with: setup, for: context.window)
        return
    }
    if case .sendTransaction = call, case let .wallet(info) = wallet.stateValue.phase, wallet.stateValue.balance.currentValue == 0 {
        let waiting = MetaDisposable()
        let demand = wallet.beginWalletScreenUpdates()
        var resuming = false
        let receive = WalletUI.WalletReceiveController(context: context, environment: AppWalletUIEnvironment(context), walletContext: wallet, address: info.address, closed: {
            waiting.dispose()
            demand.dispose()
            if !resuming { complete(.failure(.rejected)) }
        })
        waiting.set((wallet.state |> deliverOnMainQueue |> filter { ($0.balance.currentValue ?? 0) > 0 } |> take(1)).start(next: { [weak receive] _ in
            resuming = true
            receive?.close()
            openWidgetWallet(context: context, bot: bot, call: call, queryAnswer: queryAnswer, complete: complete)
        }))
        showModal(with: receive, for: context.window)
        return
    }
    let payload: [String: Any]
    switch call {
    case let .sendTransaction(transaction, _): payload = transaction.json
    case let .signData(signature, _): payload = signature.json
    }
    guard let json = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: json, encoding: .utf8) else { complete(.failure(.badRequest)); return }
    let operations = DisposableSet()
    let demand = wallet.beginWalletScreenUpdates()
    operations.add(demand)
    var finished = false
    var approved = false
    var prepared: WidgetWalletPreparedCall?
    let finish: (Result<WidgetSandbox.WidgetRequestAnswer, WidgetSandbox.WidgetRequestFailure>) -> Void = { result in
        guard !finished else { return }
        finished = true
        if let prepared { wallet.discardWidgetWalletCall(prepared) }
        complete(result)
        operations.dispose()
    }
    let failure: (WalletContext.WalletError) -> WidgetSandbox.WidgetRequestFailure = { error in
        switch error {
        case .authorizationCancelled: return .rejected
        case .network: return .failed
        default: return .badRequest
        }
    }
    operations.add((wallet.prepareWidgetWalletCall(method: call.method, json: json, botId: bot.id.id._internalGetInt64Value(), botName: bot.displayTitle, botUsername: bot.addressName)
    |> deliverOnMainQueue).start(next: { value in
        prepared = value
        let result = WalletUI.WalletTonConnectController(context: context, environment: AppWalletUIEnvironment(context), walletContext: wallet, subject: .operation(value.presentation), requestingBot: bot, inputDelay: 0.75, approve: { approvedUI in
            approved = true
            operations.add((wallet.completeWidgetWalletCall(value) |> deliverOnMainQueue).start(next: { queryType in
                operations.add((queryAnswer(queryType, Data(call.data.utf8)) |> deliverOnMainQueue).start(next: { answer in
                    finish(.success(WidgetSandbox.WidgetRequestAnswer(result: answer.flatMap { String(data: $0, encoding: .utf8) })))
                }, error: { error in
                    switch error {
                    case .timeout: finish(.failure(.timeout))
                    case .rateLimited: finish(.failure(.rateLimited))
                    case .failed: finish(.failure(.failed))
                    }
                }))
                approvedUI(.success(()))
            }, error: { error in
                finish(.failure(failure(error)))
                approvedUI(.success(()))
            }))
        }, cancelled: {
            if !approved { finish(.failure(.rejected)) }
        }, closed: {
            if !approved { finish(.failure(.rejected)) }
        })
        showModal(with: result.0, for: context.window)
    }, error: { error in
        finish(.failure(failure(error)))
    }))
}
