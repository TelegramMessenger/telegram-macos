import Cocoa
import Foundation
import QuartzCore
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import TelegramMedia
import LocalAnimations
import CurrencyFormat
import SceneEffects
import InAppPurchaseManager
import PremiumUI
import DateUtils
import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer
import UniqueGiftBackground
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

public enum PreviewStarGiftLoomLibrary {
    public struct Configuration {
        public let initialState: [String: Value]
        public let libraries: LoomLibraries
        public let layers: LoomHostedLayerFactory
        public let images: LoomImageSource
        public let hostTextRegistry: LoomHostText
    }

    public static func make(
        context: any AccountContextProtocol,
        option: PreviewGiftSource,
        peer: EnginePeer,
        disallowedGifts: TelegramDisallowedGifts,
        starGiftsProfile: ProfileGiftsContext? = nil
    ) -> Configuration {
        let profile = starGiftsProfile ?? ProfileGiftsContext(account: context.account, peerId: peer.id)
        let myPeer = context.myPeer.map(EnginePeer.init) ?? peer
        let session = GiftPreviewSession(context: context, option: option, peer: peer, myPeer: myPeer, profile: profile)

        let customImages = PreviewStarGiftImages(context: context, option: option)
        let avatars = LoomPeerAvatars(account: context.account, fallback: PreviewStarGiftFallbackImages(primary: customImages, secondary: (context as? LoomUIContextProviding)?.loomImages))
        avatars.update([myPeer._asPeer()])

        let libraries = LoomLibraries([LoomTelegramLibraries.giftPreview])

        libraries.implement("giftPreview.filterMessage") { args in
            guard args.count >= 2 else { return .record(["text": .string(""), "entities": .list([])]) }
            return filterMessage(text: args[0].text, entities: args[1])
        }

        libraries.implement("giftPreview.appendEmoji") { args in
            guard args.count >= 5 else { return .record(["text": .string(""), "entities": .list([])]) }
            let fileId = args[3].asString
            let limit = args[4].asInt ?? 0
            return appendEmoji(text: args[0].text, entities: args[1], emoji: args[2].text, fileId: fileId, limit: limit)
        }

        libraries.implement("giftPreview.wishPreview") { [weak context] args in
            guard args.count >= 4, let context else {
                return .record(["spans": .list([]), "textWidth": .double(0), "textHeight": .double(0),
                                "bubbleWidth": .double(42), "bubbleHeight": .double(36), "accessibility": .string("")])
            }
            return makeWishPreview(context: context, text: args[0].text, entities: args[1], placeholder: args[2].text,
                                   textColorHex: args[3].text, messageText: session.messageText)
        }

        libraries.implement("giftPreview.premiumDraftSpans") { [weak context] args in
            guard args.count >= 3, let context else { return .list([]) }
            return makePremiumDraftSpans(context: context, text: args[0].text, entities: args[1], textColorHex: args[2].text)
        }

        libraries.implement("giftPreview.upgradeInfoSpans") { args in
            let title = args.first?.text ?? ""
            return makeUpgradeInfoSpans(peerTitle: title)
        }

        libraries.implement("giftPreview.auctionDroppedSpans") { args in
            guard args.count >= 2 else { return .list([]) }
            return makeAuctionDroppedSpans(giftsLeft: args[0].asInt ?? 0, dropSize: args[1].asInt ?? 0)
        }

        libraries.implement("giftPreview.balanceSpans") { args in
            return makeBalanceSpans(balanceText: args.first?.text ?? "")
        }

        libraries.implement("giftPreview.formatTimer") { args in
            let seconds = max(0, args.first?.asInt ?? 0)
            return .string(timerText(seconds))
        }

        let badgeShapeCache = GiftBadgeShapeCache()
        libraries.implement("giftPreview.badgeShape") { args in
            guard args.count >= 2 else { return .null }
            let width = args[0].asDouble ?? 0
            let tail = args[1].asDouble ?? 0
            return badgeShapeCache.value(width: width, tail: tail) {
                badgeShape(width: CGFloat(width), tail: CGFloat(tail))
            }
        }

        libraries.implementSource("giftPreview.state") { [weak context] _, _, update in
            guard let context else { return {} }

            let auctionStatePromise = Promise<GiftAuctionContext.State?>(nil)
            let auctionDisposable = MetaDisposable()
            if case let .starGift(starOption) = option, let gift = starOption.native.generic, gift.isAuction {
                session.auctionContext = GiftAuctionContext(account: context.account, gift: .generic(gift))
                auctionDisposable.set(context.giftAuctionsManager.auctionContext(for: .giftId(gift.id)).startStandalone(next: { [weak session] value in
                    session?.auctionContext = value
                    if let value {
                        auctionStatePromise.set(value.state)
                    }
                }))
            }

            let authorSignal: Signal<EnginePeer?, NoError>
            if case let .starGift(starOption) = option, let authorId = starOption.native.releasedBy {
                authorSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: authorId))
            } else {
                authorSignal = .single(nil)
            }

            let sendPaidSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.SendPaidMessageStars(id: peer.id))

            let appearanceRev = Atomic<Int>(value: 0)
            let appearanceRevSignal: Signal<Int, NoError> = appearanceSignal |> map { _ in
                appearanceRev.modify { $0 + 1 }
            }

            let combined = combineLatest(
                queue: .mainQueue(),
                context.starsContext.state,
                sendPaidSignal,
                authorSignal,
                auctionStatePromise.get(),
                appearanceRevSignal
            )

            let emitCurrent: (StarsContext.State?, StarsAmount?, EnginePeer?, GiftAuctionContext.State?, Int) -> Void = { [weak context, weak session] starsState, sendMessagePaid, authorPeer, auctionState, rev in
                guard let context, let session else { return }
                session.authorPeer = authorPeer?._asPeer()
                update(buildStateRecord(
                    context: context,
                    option: option,
                    peer: peer,
                    myPeer: myPeer,
                    disallowedGifts: disallowedGifts,
                    starsState: starsState,
                    sendMessagePaid: sendMessagePaid,
                    authorPeer: authorPeer,
                    auctionState: auctionState,
                    appearanceRev: rev,
                    previewText: session.previewText
                ))
            }

            emitCurrent(nil, nil, nil, nil, 0)

            let stateDisposable = combined.start(next: { starsState, sendMessagePaid, authorPeer, auctionState, rev in
                emitCurrent(starsState, sendMessagePaid, authorPeer, auctionState, rev)
            })

            return {
                stateDisposable.dispose()
                auctionDisposable.dispose()
            }
        }

        libraries.implementAction("giftPreview.openMarketplace") { [weak context] _, call in
            guard let context, case let .starGift(starOption) = option, case let .generic(gift) = starOption.native else { return }
            let window = resolveWindow(call, fallback: context.window)
            if let marketplace = StarGift_MarketplaceController(context: context, peerId: peer.id, gift: gift) {
                showModal(with: marketplace, for: window)
            }
        }

        libraries.implementAction("giftPreview.previewUpgrade") { [weak context, weak session] _, call in
            guard let context, let session, case let .starGift(starOption) = option, let giftId = starOption.native.generic?.id else { return }
            let window = resolveWindow(call, fallback: context.window)
            session.upgradePreviewDisposable.set(showModalProgress(signal: context.engine.payments.starGiftUpgradePreview(giftId: giftId), for: window).startStandalone(next: { [weak context] attributes in
                guard let context, let attributes else { return }
                if let modal = StarGift_Nft_Controller(context: context, gift: starOption.native, source: .preview(peer, attributes)) { showModal(with: modal, for: window) }
            }))
        }

        libraries.implementAction("giftPreview.showAuctionInfo") { [weak context] _, call in
            guard let context, case let .starGift(starOption) = option, let gift = starOption.native.generic else { return }
            let window = resolveWindow(call, fallback: context.window)
            if let modal = Star_AuctionInfoController(context: context, gift: gift) {
                showModal(with: modal, for: window)
            }
        }

        libraries.implementAction("giftPreview.buyStars") { [weak context] args, call in
            guard let context else { return }
            let window = resolveWindow(call, fallback: context.window)
            let amount = args.first?.asInt.map(Int64.init)
            if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: amount)) {
                showModal(with: controller, for: window)
            }
        }

        libraries.implementAction("giftPreview.openAuthorMenu") { [weak context, weak session] args, call in
            guard let context, let session, let author = session.authorPeer,
                  let view = call.origin as? LoomView,
                  let id = args.first?.text,
                  let element = view.element(id: id),
                  let event = Control.currentInteractionEvent ?? NSApp.currentEvent else { return }
            let window = resolveWindow(call, fallback: context.window)
            let anchor = session.authorAnchor(in: view)
            anchor.frame = view.rect(of: element)
            let data = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.Peer(id: author.id),
                TelegramEngine.EngineData.Item.Peer.AboutText(id: author.id)
            ) |> take(1) |> deliverOnMainQueue
            session.authorMenuDisposable.set(data.start(next: { [weak context, weak anchor] data in
                guard let context, let peer = data.0, let anchor else { return }
                let openPeer: () -> Void = { [weak context] in
                    guard let context else { return }
                    closeAllModals(window: window)
                    AppActions.perform(.starsOpenChat, context, (peer.id, nil))
                }
                var items: [ContextMenuItem] = []
                if let avatarItem = AppActions.perform(.starsMakeAvatarMenuItem, context, peer._asPeer()) ?? nil {
                    items.append(avatarItem)
                }
                items.append(ContextMenuItem(peer._asPeer().displayTitle, handler: openPeer, itemImage: MenuAnimation.menu_open_profile.value))
                if let username = peer.addressName {
                    items.append(ContextMenuItem("\(username)", handler: openPeer, itemImage: MenuAnimation.menu_atsign.value))
                }
                if case let .known(about) = data.1, let about, !about.isEmpty {
                    items.append(ContextMenuItem(about, handler: openPeer, itemImage: MenuAnimation.menu_bio.value, removeTail: false, overrideWidth: 200))
                }
                let menu = ContextMenu()
                for item in items {
                    menu.addItem(item)
                }
                AppMenu.show(menu: menu, event: event, for: anchor)
            }))
        }

        libraries.implementAction("giftPreview.pickEmoji") { [weak context, weak session] args, call in
            guard args.count >= 2, let context, let session,
                  let view = call.origin as? LoomView,
                  let element = view.element(id: args[1].text) else { return }
            let event = args[0].text
            let anchor = session.emojiAnchor(in: view)
            anchor.frame = view.rect(of: element)
            AppActions.perform(.starsShowEmojiPicker, context, (anchor, { file, text in
                call.send(event, [.string(text), .string(String(file.fileId.id))])
            }, { emoji in
                call.send(event, [.string(emoji), .null])
            }))
        }

        libraries.implementAction("giftPreview.openAuctionBid") { [weak context, weak session] args, call in
            guard args.count >= 4, let context, let session,
                  case let .starGift(starOption) = option,
                  let gift = starOption.native.generic, gift.isAuction else {
                if let event = args.first?.text, !event.isEmpty {
                    call.send(event, [.bool(false)])
                }
                return
            }
            let event = args[0].text
            guard let auctionContext = session.auctionContext else {
                call.send(event, [.bool(false)])
                return
            }
            let hideName = args[1].isTruthy
            let text = args[2].text
            let entities = messageEntities(text: text, entities: args[3])
            let window = resolveWindow(call, fallback: context.window)
            guard let modal = Star_AuctionBidController(context: context, peerId: peer.id, gift: gift, auctionContext: auctionContext, hideName: hideName, text: text, entities: entities) else {
                call.send(event, [.bool(false)])
                return
            }
            showModal(with: modal, for: window)
            call.send(event, [.bool(true)])
        }

        libraries.implementAction("giftPreview.sendStarGift") { [weak context, weak session] args, call in
            guard args.count >= 6, let context, let session,
                  case let .starGift(starOption) = option,
                  let gift = starOption.native.generic else { return }
            let event = args[0].text
            let hideName = args[1].isTruthy
            let includeUpgrade = args[2].isTruthy
            let count = max(1, args[3].asInt ?? 1)
            let text = args[4].text
            let entities = messageEntities(text: text, entities: args[5])
            let window = resolveWindow(call, fallback: context.window)

            let source: BotPaymentInvoiceSource = .starGift(hideName: hideName, includeUpgrade: includeUpgrade, peerId: peer.id, giftId: gift.id, text: text, entities: entities)
            let make: () -> Signal<SendBotPaymentResult, BotPaymentFormRequestError> = { [weak context] in
                guard let context else { return .fail(.generic) }
                return context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil) |> mapToSignal { [weak context] form in
                    guard let context else { return .fail(.generic) }
                    return context.engine.payments.sendStarsPaymentForm(formId: form.id, source: source) |> mapError { _ in .generic }
                }
            }

            guard let purchase = starGiftPurchaseSignal(count: count, session: session.giftPurchase, make: make) else {
                return
            }

            session.paymentDisposable.set(showModalProgress(signal: purchase, for: context.window).start(error: { [weak session] _ in
                session?.profile.reload()
                call.send(event, [.string("error")])
            }, completed: { [weak context, weak session] in
                guard let context, let session else { return }
                PlayConfetti(for: window, stars: true)
                call.send(event, [.string("done")])
                session.profile.reload()
                if peer._asPeer().isChannel {
                    AppActions.perform(.starsOpenGiftsProfile, context, (peer.id, session.profile))
                } else {
                    AppActions.perform(.starsOpenChatIfNotCurrent, context, peer.id)
                }
            }))
        }

        libraries.implementAction("giftPreview.buyPremiumWithStars") { [weak context, weak session] args, call in
            guard args.count >= 3, let context, let session,
                  case let .premium(_, starProduct) = option, let starProduct else { return }
            let event = args[0].text
            let text = args[1].text
            let entities = messageEntities(text: text, entities: args[2])
            let window = resolveWindow(call, fallback: context.window)

            let source = BotPaymentInvoiceSource.premiumGift(
                peerId: peer.id,
                option: CachedPremiumGiftOption(
                    months: starProduct.months,
                    currency: starProduct.giftOption.currency,
                    amount: starProduct.giftOption.amount,
                    botUrl: nil,
                    storeProductId: starProduct.giftOption.storeProductId
                ),
                text: text,
                entities: entities
            )

            let formSignal = showModalProgress(signal: context.engine.payments.fetchBotPaymentForm(source: source, themeParams: [:]), for: context.window)
            session.paymentDisposable.set(formSignal.start(next: { [weak context, weak session] form in
                guard let context, let session else { return }
                let sendSignal = showModalProgress(signal: context.engine.payments.sendStarsPaymentForm(formId: form.id, source: source), for: window)
                session.paymentDisposable.set(sendSignal.startStandalone(next: { [weak context] result in
                    guard let context else { return }
                    if case .done = result {
                        PlayConfetti(for: window, stars: true)
                        context.starsContext.load(force: true)
                        context.starsSubscriptionsContext.load(force: true)
                        call.send(event, [.string("done"), .string("")])
                    }
                }, error: { error in
                    switch error {
                    case .alreadyPaid:
                        call.send(event, [.string("alreadyPaid"), .string("")])
                    case .generic:
                        call.send(event, [.string("generic"), .string("")])
                    case .paymentFailed:
                        call.send(event, [.string("paymentFailed"), .string("")])
                    case .precheckoutFailed:
                        call.send(event, [.string("precheckoutFailed"), .string("")])
                    case .starGiftOutOfStock:
                        call.send(event, [.string("starGiftOutOfStock"), .string("")])
                    case .disallowedStarGift:
                        call.send(event, [.string("disallowedStarGift"), .string("")])
                    case .starGiftUserLimit:
                        call.send(event, [.string("starGiftUserLimit"), .string("")])
                    case let .serverProvided(value):
                        call.send(event, [.string("serverProvided"), .string(value)])
                    }
                }))
            }, error: { _ in
                call.send(event, [.string("invoiceNotExists"), .string("")])
            }))
        }

        libraries.implementAction("giftPreview.buyPremium") { [weak context, weak session] args, call in
            guard args.count >= 3, let context, let session,
                  case let .premium(premiumProduct, _) = option else { return }
            let event = args[0].text
            let text = args[1].text
            let entities = messageEntities(text: text, entities: args[2])

            let runNonStore: () -> Void = { [weak context, weak session] in
                guard let context, let session else { return }
                let source = BotPaymentInvoiceSource.giftCode(
                    users: [peer.id],
                    currency: premiumProduct.priceCurrencyAndAmount.currency,
                    amount: premiumProduct.priceCurrencyAndAmount.amount,
                    option: .init(users: 1, months: premiumProduct.months, storeProductId: nil, storeQuantity: 0, currency: premiumProduct.priceCurrencyAndAmount.currency, amount: premiumProduct.priceCurrencyAndAmount.amount),
                    text: text,
                    entities: entities
                )
                let invoice = showModalProgress(signal: context.engine.payments.fetchBotPaymentInvoice(source: source), for: context.window)
                session.paymentDisposable.set(invoice.start(next: { [weak context] invoice in
                    guard let context else { return }
                    if let controller = AppActions.perform(.featureMakePaymentsCheckoutController, context, (source, invoice, nil, { [weak context] status in
                        guard let context else { return }
                        if case .paid = status {
                            PlayConfetti(for: context.window)
                            call.send(event, [.string("done"), .string("")])
                        }
                    })) ?? nil {
                        showModal(with: controller, for: context.window)
                    }
                }, error: { _ in
                    call.send(event, [.string("invoiceNotExists"), .string("")])
                }))
            }

            #if APP_STORE
            if let storeProduct = premiumProduct.storeProduct {
                let inAppPurchaseManager = context.inAppPurchaseManager
                let lockModal = LoomScreens.modal("premium.lock", context: context)
                var needToShow = true
                delay(0.2, closure: { [weak context] in
                    if needToShow, let context, let lockModal {
                        showModal(with: lockModal, for: context.window)
                    }
                })
                let purpose: AppStoreTransactionPurpose = .giftCode(
                    peerIds: [peer.id],
                    boostPeer: nil,
                    currency: premiumProduct.priceCurrencyAndAmount.currency,
                    amount: premiumProduct.priceCurrencyAndAmount.amount,
                    text: text,
                    entities: entities
                )
                session.paymentDisposable.set((context.engine.payments.canPurchasePremium(purpose: purpose) |> deliverOnMainQueue).start(next: { [weak context, weak session] available in
                    guard let context, let session else {
                        lockModal?.close()
                        needToShow = false
                        return
                    }
                    if available {
                        session.paymentDisposable.set((inAppPurchaseManager.buyProduct(storeProduct, quantity: premiumProduct.giftOption.storeQuantity, purpose: purpose) |> deliverOnMainQueue).start(next: { [weak context] _ in
                            lockModal?.close()
                            needToShow = false
                            inAppPurchaseManager.finishAllTransactions()
                            if let context {
                                PlayConfetti(for: context.window)
                            }
                            call.send(event, [.string("done"), .string("")])
                        }, error: { error in
                            lockModal?.close()
                            needToShow = false
                            inAppPurchaseManager.finishAllTransactions()
                            let code: String
                            switch error {
                            case .generic, .assignFailed: code = "generic"
                            case .network: code = "network"
                            case .notAllowed: code = "notAllowed"
                            case .cantMakePayments: code = "cantMakePayments"
                            case .cancelled: code = "cancelled"
                            }
                            call.send(event, [.string(code), .string("")])
                        }))
                    } else {
                        lockModal?.close()
                        needToShow = false
                    }
                }))
                return
            }
            #endif

            runNonStore()
        }

        let stickerFile: TelegramMediaFile
        switch option {
        case let .starGift(starOption):
            stickerFile = starOption.media
        case let .premium(premiumOption, _):
            switch premiumOption.months {
            case 3: stickerFile = LocalAnimatedSticker.premium_gift_3.file
            case 6: stickerFile = LocalAnimatedSticker.premium_gift_6.file
            default: stickerFile = LocalAnimatedSticker.premium_gift_12.file
            }
        }

        let layers: LoomHostedLayerFactory = { [weak context] element in
            switch element.style.image {
            case "giftPreview:wallpaper":
                return ChatWallpaperLayerHost()
            case "giftPreview:sticker":
                guard let context else { return nil }
                return GiftStickerHost(account: context.account, file: stickerFile, playPolicy: .onceEnd)
            case "giftPreview:buttonStars":
                return GiftButtonTwinkleLayer()
            default:
                return nil
            }
        }

        return Configuration(
            initialState: ["anonymous": .bool(peer.id == context.peerId)],
            libraries: libraries,
            layers: layers,
            images: GiftLoomImages(owner: session, fallback: avatars, handles: { _, _ in false }, load: { _, _, _, _ in nil },
                                   inlineMedia: { owner, id, size in
                                       guard let context = owner.context else { return nil }
                                       return owner.messageText.makeInlineMedia(id, size: size, context: context)
                                   }),
            hostTextRegistry: session.previewText.registry
        )
    }

    static func badgeShape(width: CGFloat, tail: CGFloat) -> Value {
        let height: CGFloat = 30
        let tailPosition = max(0, min(1, tail))
        let source = generateRoundedRectWithTailPath(rectSize: CGSize(width: max(0, width), height: height), tailPosition: tailPosition)
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        guard let flipped = source.copy(using: &flip) else { return .null }
        let box = flipped.boundingBoxOfPath
        guard !box.isNull, box.width > 0, box.height > 0 else { return .null }
        var data = ""
        func point(_ p: CGPoint) -> String {
            String(format: "%.4f %.4f", Double(p.x - box.minX), Double(p.y - box.minY))
        }
        flipped.applyWithBlock { pointer in
            let element = pointer.pointee
            switch element.type {
            case .moveToPoint:
                data += "M\(point(element.points[0])) "
            case .addLineToPoint:
                data += "L\(point(element.points[0])) "
            case .addQuadCurveToPoint:
                data += "Q\(point(element.points[0])) \(point(element.points[1])) "
            case .addCurveToPoint:
                data += "C\(point(element.points[0])) \(point(element.points[1])) \(point(element.points[2])) "
            case .closeSubpath:
                data += "Z "
            @unknown default:
                break
            }
        }
        return .record([
            "d": .string(data),
            "x": .double(Double(box.minX)),
            "y": .double(Double(box.minY)),
            "width": .double(Double(box.width)),
            "height": .double(Double(box.height)),
        ])
    }

    private static func resolveWindow(_ call: LoomCall, fallback: Window) -> Window {
        ((call.origin as? NSView)?.window as? Window) ?? fallback
    }

    private static func buildStateRecord(
        context: any AccountContextProtocol,
        option: PreviewGiftSource,
        peer: EnginePeer,
        myPeer: EnginePeer,
        disallowedGifts: TelegramDisallowedGifts,
        starsState: StarsContext.State?,
        sendMessagePaid: StarsAmount?,
        authorPeer: EnginePeer?,
        auctionState: GiftAuctionContext.State?,
        appearanceRev: Int,
        previewText: GiftPreviewText
    ) -> Value {
        let presentation = theme.withUpdatedChatMode(true)
        let isSelf = peer.id == myPeer.id
        let isChannel = peer._asPeer().isChannel
        let isDark = presentation.colors.isDark
        let showButtonStars = !context.isLite(.animations) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        var fields: [String: Value] = [
            "isSelf": .bool(isSelf),
            "isChannel": .bool(isChannel),
            "peerTitle": .string(peer._asPeer().displayTitle),
            "peerCompactTitle": .string(peer._asPeer().compactDisplayTitle),
            "myName": .string(myPeer._asPeer().compactDisplayTitle),
            "myAvatar": .string(LoomPeerAvatars.name(myPeer.id)),
            "hasBalance": .bool(starsState != nil),
            "starsBalance": .int(Int(starsState?.balance.value ?? 0)),
            "starsBalanceText": .string(starsState?.balance.stringValue ?? ""),
            "showButtonStars": .bool(showButtonStars),
            "viewButton": previewText.record(L.chat.serviceGiftView, color: presentation.chatServiceItemTextColor, id: "view"),
            "upgradeButton": previewText.record(L.gift.upgradeUpgrade, color: presentation.chatServiceItemTextColor, id: "upgrade"),
            "reduceMotion": .bool(reduceMotion),
            "isDark": .bool(isDark),
            "serviceTextColor": .string(hex(presentation.chatServiceItemTextColor)),
            "serviceBlurTint": .string(hex(presentation.blurServiceColor)),
            "barTrackColor": .string(hex(theme.colors.grayForeground)),
            "appearanceRev": .int(appearanceRev),
            "emojiIcon": .string("giftPreviewEmojiIcon:\(appearanceRev)"),
            "timeDifference": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970)),
        ]

        switch option {
        case let .starGift(starOption):
            let generic = starOption.native.generic
            let availability = generic?.availability
            let isAuction = generic?.isAuction == true
            let limited = availability != nil && !isAuction
            let remains = Int(availability?.remains ?? 0)
            let total = Int(availability?.total ?? 0)
            let totalText = availability.map { $0.total.formattedWithSeparator } ?? ""
            let remainingBadge = limited
                ? previewText.record(remains.formattedWithSeparator, color: theme.colors.underSelectedColor,
                                     id: "remaining", font: .medium(16), alignment: .leading, padding: 32)
                : Value.null
            let upgradeStars: Value = {
                if let upgraded = generic?.upgradeStars, !isSelf, !disallowedGifts.contains(.unique) {
                    return .int(Int(upgraded))
                }
                return .null
            }()
            let hasRibbon = availability != nil
            let ribbonSpoken = availability.map { L.star.transactionAvailabilityOf(1, Int($0.total).prettyNumber) } ?? ""
            let canMultiBuy = availability != nil && generic?.flags.contains(.requiresPremium) != true && !isAuction

            var auctionFinished = false
            var auctionOngoing = false
            var auctionGiftsLeft = 0
            var auctionTotalGifts = 0
            let auctionDropSize = Int(generic?.auctionGiftsPerRound ?? 0)
            var auctionDropsLeft = 0
            var auctionNextDropDate = 0
            if let auctionState {
                switch auctionState.auctionState {
                case .finished:
                    auctionFinished = true
                case let .ongoing(_, _, _, _, _, _, nextDropDate, giftsLeft, currentRound, dropsTotal, _, _):
                    auctionOngoing = true
                    auctionGiftsLeft = Int(giftsLeft)
                    auctionTotalGifts = auctionDropSize * Int(dropsTotal)
                    auctionDropsLeft = Int(dropsTotal - currentRound)
                    auctionNextDropDate = Int(nextDropDate)
                }
            }

            fields["kind"] = .string("starGift")
            fields["giftStars"] = .int(Int(starOption.stars))
            fields["convertStars"] = .int(Int(generic?.convertStars ?? 0))
            fields["upgradeStars"] = upgradeStars
            fields["limited"] = .bool(limited)
            fields["remains"] = .int(remains)
            fields["total"] = .int(total)
            fields["availabilityValue"] = .string(L.star.transactionAvailabilityOf(remains, total.prettyNumber))
            fields["remainingBadge"] = remainingBadge
            fields["limitedLabels"] = limited ? .record([
                "left": previewText.record(L.gifting.starGiftLimited, color: .white, id: "limitedLabel", alignment: .natural, padding: 0, lineLimit: nil),
                "right": previewText.record(totalText, color: .white, id: "availabilityTotal", alignment: .natural, padding: 0, lineLimit: nil)
            ]) : .null
            fields["hasResale"] = .bool(limited && availability?.minResaleStars != nil)
            fields["resaleCount"] = .int(Int(availability?.resale ?? 0))
            fields["canMultiBuy"] = .bool(canMultiBuy)
            fields["perUserRemains"] = generic?.perUserLimit.map { .int(Int($0.remains)) } ?? .null
            fields["hasRibbon"] = .bool(hasRibbon)
            fields["ribbonArt"] = .string(hasRibbon ? "giftPreviewRibbon:\(isDark ? "dark" : "light"):\(System.liquidGlass ? "1" : "0")" : "")
            fields["ribbonText"] = .string(hasRibbon ? "giftPreviewLettering:\(total)" : "")
            fields["ribbonGlass"] = .bool(System.liquidGlass)
            fields["ribbonSpoken"] = .string(ribbonSpoken)
            fields["canComment"] = .bool(sendMessagePaid == nil)
            fields["maxTextLength"] = .int(Int(context.appConfiguration.getGeneralValue("stargifts_message_length_max", orElse: 200)))
            fields["hasAuthor"] = .bool(authorPeer != nil)
            fields["authorUsername"] = .string(authorPeer?.addressName ?? "")
            fields["isAuction"] = .bool(isAuction)
            fields["auctionFinished"] = .bool(auctionFinished)
            fields["auctionOngoing"] = .bool(auctionOngoing)
            fields["auctionGiftsLeft"] = .int(auctionGiftsLeft)
            fields["auctionTotalGifts"] = .int(auctionTotalGifts)
            fields["auctionDropSize"] = .int(auctionDropSize)
            fields["auctionDropsLeft"] = .int(auctionDropsLeft)
            fields["auctionNextDropDate"] = .int(auctionNextDropDate)
            fields["premiumPeriod"] = .string("")
            fields["premiumPrice"] = .string("")
            fields["premiumStarAmount"] = .null
            fields["premiumStarOptionAmount"] = .null
        case let .premium(premiumOption, starOption):
            fields["kind"] = .string("premium")
            fields["giftStars"] = .int(0)
            fields["convertStars"] = .int(0)
            fields["upgradeStars"] = .null
            fields["limited"] = .bool(false)
            fields["remains"] = .int(0)
            fields["total"] = .int(0)
            fields["availabilityValue"] = .string("")
            fields["remainingBadge"] = .null
            fields["limitedLabels"] = .null
            fields["hasResale"] = .bool(false)
            fields["resaleCount"] = .int(0)
            fields["canMultiBuy"] = .bool(false)
            fields["perUserRemains"] = .null
            fields["hasRibbon"] = .bool(false)
            fields["ribbonArt"] = .string("")
            fields["ribbonText"] = .string("")
            fields["ribbonGlass"] = .bool(false)
            fields["ribbonSpoken"] = .string("")
            fields["canComment"] = .bool(true)
            fields["maxTextLength"] = .int(Int(context.appConfiguration.getGeneralValue("stargifts_message_length_max", orElse: 256)))
            fields["hasAuthor"] = .bool(false)
            fields["authorUsername"] = .string("")
            fields["isAuction"] = .bool(false)
            fields["auctionFinished"] = .bool(false)
            fields["auctionOngoing"] = .bool(false)
            fields["auctionGiftsLeft"] = .int(0)
            fields["auctionTotalGifts"] = .int(0)
            fields["auctionDropSize"] = .int(0)
            fields["auctionDropsLeft"] = .int(0)
            fields["auctionNextDropDate"] = .int(0)
            fields["premiumPeriod"] = .string(timeIntervalString(Int(premiumOption.months) * 30 * 60 * 60 * 24))
            fields["premiumPrice"] = .string(premiumOption.price)
            fields["premiumStarAmount"] = starOption.map { .int(Int($0.priceCurrencyAndAmount.amount)) } ?? .null
            fields["premiumStarOptionAmount"] = starOption.map { .int(Int($0.giftOption.amount)) } ?? .null
        }

        return .record(fields)
    }

    static func filterMessage(text: String, entities: Value) -> Value {
        let units = Array(text.utf16)
        guard !units.isEmpty else {
            return .record(["text": .string(""), "entities": .list([])])
        }
        let newline: UInt16 = 0x000A
        var kept: [UInt16] = []
        kept.reserveCapacity(units.count)
        var posMap = Array(repeating: 0, count: units.count + 1)
        var started = false
        var consecutiveNewlines = 0
        var changed = false

        for i in 0 ..< units.count {
            posMap[i] = kept.count
            let u = units[i]
            if !started {
                if u == newline {
                    changed = true
                    continue
                }
                started = true
            }
            if u == newline {
                consecutiveNewlines += 1
                if consecutiveNewlines > 2 {
                    changed = true
                    continue
                }
            } else {
                consecutiveNewlines = 0
            }
            kept.append(u)
        }
        posMap[units.count] = kept.count

        if !changed {
            return .record(["text": .string(text), "entities": entities])
        }

        let filteredText = String(utf16CodeUnits: kept, count: kept.count)
        var updatedEntities: [Value] = []
        if case let .list(items) = entities {
            for item in items {
                guard case var .record(fields) = item,
                      let offset = fields["offset"]?.asInt,
                      let length = fields["length"]?.asInt,
                      offset >= 0, length > 0, offset + length <= units.count else { continue }
                let newStart = posMap[offset]
                let newEnd = posMap[offset + length]
                if newEnd > newStart {
                    fields["offset"] = .int(newStart)
                    fields["length"] = .int(newEnd - newStart)
                    updatedEntities.append(.record(fields))
                }
            }
        }
        return .record(["text": .string(filteredText), "entities": .list(updatedEntities)])
    }

    static func appendEmoji(text: String, entities: Value, emoji: String, fileId: String?, limit: Int) -> Value {
        guard !emoji.isEmpty else {
            return .record(["text": .string(text), "entities": entities])
        }
        let currentLen = text.utf16.count
        let insertLen = emoji.utf16.count
        if limit > 0, currentLen + insertLen > limit {
            return .record(["text": .string(text), "entities": entities])
        }
        var list: [Value] = []
        if case let .list(existing) = entities {
            list = existing
        }
        if let fileId, !fileId.isEmpty, Int64(fileId) != nil {
            list.append(.record([
                "type": .string("customEmoji"),
                "offset": .int(currentLen),
                "length": .int(insertLen),
                "text": .string(emoji),
                "fileId": .string(fileId),
            ]))
        }
        return .record(["text": .string(text + emoji), "entities": .list(list)])
    }

    private static func inputAttributes(from value: Value, maxLength: Int) -> [ChatTextInputAttribute] {
        guard case let .list(items) = value else { return [] }
        return items.compactMap { item -> ChatTextInputAttribute? in
            guard case let .record(fields) = item,
                  let type = fields["type"]?.asString,
                  let offset = fields["offset"]?.asInt,
                  let length = fields["length"]?.asInt,
                  offset >= 0, length > 0, offset + length <= maxLength else { return nil }
            let range = offset ..< (offset + length)
            switch type {
            case "bold": return .bold(range)
            case "italic": return .italic(range)
            case "strikethrough": return .strikethrough(range)
            case "underline": return .underline(range)
            case "spoiler": return .spoiler(range)
            case "code", "monospace": return .code(range)
            case "pre": return .pre(range, fields["language"]?.asString)
            case "mention": return fields["peer"]?.asString.flatMap(Int64.init).map { .uid(range, $0) }
            case "url": return fields["url"]?.asString.map { .url(range, $0) }
            case "customEmoji":
                guard let fileId = fields["fileId"]?.asString.flatMap(Int64.init) else { return nil }
                return .animated(range, fields["text"]?.asString ?? "", fileId, nil, nil)
            case "quote": return .quote(range, fields["collapsed"]?.isTruthy ?? false)
            case "date": return fields["date"]?.asInt.flatMap(Int32.init(exactly:)).map { .date(range, $0) }
            default: return nil
            }
        }
    }

    private static func messageEntities(text: String, entities: Value) -> [MessageTextEntity] {
        let len = text.utf16.count
        let attrs = inputAttributes(from: entities, maxLength: len)
        return ChatTextInputState(inputText: text, selectionRange: len ..< len, attributes: attrs).messageTextEntities()
    }

    private static func formattedDraftAttributedString(context: any AccountContextProtocol, text: String, entities: Value, textColor: NSColor) -> NSMutableAttributedString {
        let len = text.utf16.count
        let attrs = inputAttributes(from: entities, maxLength: len)
        let inputState = ChatTextInputState(inputText: text, selectionRange: len ..< len, attributes: attrs)
        let msgEntities = inputState.messageTextEntities()
        let attr = (AppActions.perform(.starsApplyMessageEntities, context, (msgEntities, text, 13, { _, _, _, _ in }, textColor, theme.colors.isDark, true)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
        InlineStickerItem.apply(to: attr, associatedMedia: inputState.inlineMedia, entities: msgEntities, isPremium: context.isPremium)
        return attr
    }

    private static func makeWishPreview(context: any AccountContextProtocol, text: String, entities: Value,
                                        placeholder: String, textColorHex: String, messageText: GiftMessageLoomText) -> Value {
        let presentation = theme.withUpdatedChatMode(true)
        let baseColor = parseHex(textColorHex) ?? presentation.chatServiceItemTextColor
        let attributed: NSAttributedString
        if text.isEmpty {
            attributed = NSAttributedString.initialize(string: placeholder, color: baseColor.withAlphaComponent(0.6), font: .normal(.text))
        } else {
            attributed = formattedDraftAttributedString(context: context, text: text, entities: entities, textColor: baseColor)
        }
        let layout = messageText.layout(attributed, width: 180 - GiftMessageLoomText.widthInsets,
                                        minimumHeight: 36, minimumFont: .normal(.text))
        return .record(layout.fields)
    }

    private static func makePremiumDraftSpans(context: any AccountContextProtocol, text: String, entities: Value, textColorHex: String) -> Value {
        let presentation = theme.withUpdatedChatMode(true)
        let baseColor = parseHex(textColorHex) ?? presentation.chatServiceItemTextColor
        let attr = formattedDraftAttributedString(context: context, text: text, entities: entities, textColor: baseColor)
        return spans(from: attr, defaultColor: baseColor)
    }

    private static func makeUpgradeInfoSpans(peerTitle: String) -> Value {
        let values = MarkdownTemplateValues()
        let attr = values.render(
            L.gift.sendUpgradeInfo(values.insert(peerTitle)),
            attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.listGrayText),
                bold: MarkdownAttributeSet(font: .bold(11.5), textColor: theme.colors.listGrayText),
                link: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.link),
                linkAttribute: { _ in (NSAttributedString.Key.link.rawValue, "previewUpgrade") }
            ),
            transform: { $0.detectBold(with: .bold(11.5)) }
        )
        return spans(from: attr, defaultColor: theme.colors.listGrayText)
    }

    private static func makeAuctionDroppedSpans(giftsLeft: Int, dropSize: Int) -> Value {
        let text = L.star.auctionPreviewGiftsDroppedInfo(
            giftsLeft,
            L.star.auctionPreviewTopBiddersOther(dropSize)
        ) + " [\(L.star.auctionPreviewSendLearnMore)]()"
        let attr = parseMarkdownIntoAttributedString(
            text,
            attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.listGrayText),
                bold: MarkdownAttributeSet(font: .bold(11.5), textColor: theme.colors.listGrayText),
                link: MarkdownAttributeSet(font: .normal(11.5), textColor: theme.colors.link),
                linkAttribute: { _ in (NSAttributedString.Key.link.rawValue, "auctionInfo") }
            )
        ).mutableCopy() as! NSMutableAttributedString
        return spans(from: attr, defaultColor: theme.colors.listGrayText, replaceChevronColor: theme.colors.link)
    }

    private static func makeBalanceSpans(balanceText: String) -> Value {
        let text = L.gift.premiumYourBalance(clown + " " + balanceText)
        let attr = parseMarkdownIntoAttributedString(
            text,
            attributes: MarkdownAttributes(
                body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.listGrayText),
                bold: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.listGrayText),
                link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.link),
                linkAttribute: { _ in (NSAttributedString.Key.link.rawValue, "buyStars") }
            )
        ).mutableCopy() as! NSMutableAttributedString
        return spans(from: attr, defaultColor: theme.colors.listGrayText, replaceStarClown: true)
    }

    private static func spans(from text: NSAttributedString, defaultColor: NSColor, replaceChevronColor: NSColor? = nil, replaceStarClown: Bool = false) -> Value {
        var out: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? .normal(.text)
            let color = attrs[.foregroundColor] as? NSColor ?? defaultColor
            let raw = text.attributedSubstring(from: range).string
            let link = attrs[.link] as? String
            let underline = (attrs[.underlineStyle] as? Int).map { $0 != 0 } ?? false
            let strikethrough = (attrs[.strikethroughStyle] as? Int).map { $0 != 0 } ?? false
            let spoiler = attrs[TextInputAttributes.spoiler] != nil
            let traits = font.fontDescriptor.symbolicTraits
            let italic = traits.contains(.italic)
            let monospaced = traits.contains(.monoSpace)

            func makeSpan(_ chunk: String, emoji: String? = nil) -> Value {
                var r: [String: Value] = [
                    "text": .string(chunk),
                    "size": .double(Double(font.pointSize)),
                    "weight": .string(fontWeight(font)),
                    "color": .string(hex(color)),
                ]
                if italic { r["italic"] = .bool(true) }
                if monospaced { r["mono"] = .bool(true) }
                if underline { r["underline"] = .bool(true) }
                if strikethrough { r["strike"] = .bool(true) }
                if spoiler { r["spoiler"] = .bool(true) }
                if let link, !link.isEmpty { r["link"] = .string(link) }
                if let emoji { r["emoji"] = .string(emoji) }
                return .record(r)
            }

            if let embedded = attrs[TextInputAttributes.embedded] as? InlineStickerItem {
                switch embedded.source {
                case let .attribute(emoji):
                    out.append(makeSpan(raw, emoji: String(emoji.fileId)))
                    return
                default:
                    break
                }
            }

            if let chevronColor = replaceChevronColor, raw.contains(">") {
                let parts = raw.components(separatedBy: ">")
                let key = "giftPreviewChevron." + String(hex(chevronColor).dropFirst())
                for (index, part) in parts.enumerated() {
                    if !part.isEmpty { out.append(makeSpan(part)) }
                    if index < parts.count - 1 { out.append(makeSpan(">", emoji: key)) }
                }
                return
            }

            if replaceStarClown, raw.contains(clown) {
                let parts = raw.components(separatedBy: clown)
                for (index, part) in parts.enumerated() {
                    if !part.isEmpty { out.append(makeSpan(part)) }
                    if index < parts.count - 1 { out.append(makeSpan(clown, emoji: "giftPreviewStar")) }
                }
                return
            }

            out.append(makeSpan(raw))
        }
        return .list(out)
    }

    private static func fontWeight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    fileprivate static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        let v = b(c.redComponent) << 24 | b(c.greenComponent) << 16 | b(c.blueComponent) << 8 | b(c.alphaComponent)
        return "#" + String(format: "%08x", v)
    }

    fileprivate static func parseHex(_ string: String) -> NSColor? {
        let trimmed = string.hasPrefix("#") ? String(string.dropFirst()) : string
        guard trimmed.count == 8, let rgba = UInt32(trimmed, radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat((rgba >> 24) & 0xff) / 255,
            green: CGFloat((rgba >> 16) & 0xff) / 255,
            blue: CGFloat((rgba >> 8) & 0xff) / 255,
            alpha: CGFloat(rgba & 0xff) / 255
        )
    }
}

private final class GiftPreviewSession {
    let previewText = GiftPreviewText()
    lazy var messageText = GiftMessageLoomText(registry: previewText.registry)
    weak var context: (any AccountContextProtocol)?
    let option: PreviewGiftSource
    let peer: EnginePeer
    let myPeer: EnginePeer
    let profile: ProfileGiftsContext
    let paymentDisposable = MetaDisposable()
    let authorMenuDisposable = MetaDisposable()
    let upgradePreviewDisposable = MetaDisposable()
    let giftPurchase = StarPurchaseSession()
    var auctionContext: GiftAuctionContext?
    var authorPeer: Peer?
    private var emojiAnchorControl: Control?
    private var authorAnchorControl: Control?

    init(context: any AccountContextProtocol, option: PreviewGiftSource, peer: EnginePeer, myPeer: EnginePeer, profile: ProfileGiftsContext) {
        self.context = context
        self.option = option
        self.peer = peer
        self.myPeer = myPeer
        self.profile = profile
    }

    func emojiAnchor(in view: NSView) -> Control {
        if let control = emojiAnchorControl, control.superview === view { return control }
        emojiAnchorControl?.removeFromSuperview()
        let control = Control(frame: .zero)
        control.userInteractionEnabled = false
        view.addSubview(control)
        emojiAnchorControl = control
        return control
    }

    func authorAnchor(in view: NSView) -> Control {
        if let control = authorAnchorControl, control.superview === view { return control }
        authorAnchorControl?.removeFromSuperview()
        let control = Control(frame: .zero)
        control.userInteractionEnabled = false
        view.addSubview(control)
        authorAnchorControl = control
        return control
    }

    deinit {
        paymentDisposable.dispose()
        authorMenuDisposable.dispose()
        upgradePreviewDisposable.dispose()
        emojiAnchorControl?.removeFromSuperview()
        authorAnchorControl?.removeFromSuperview()
    }
}

private final class PreviewStarGiftFallbackImages: LoomImageSource {
    private let primary: LoomImageSource
    private let secondary: LoomImageSource?

    init(primary: LoomImageSource, secondary: LoomImageSource?) {
        self.primary = primary
        self.secondary = secondary
    }

    func handles(_ name: String) -> Bool {
        primary.handles(name) || secondary?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        if primary.handles(name) { return primary.appliesTransforms(name) }
        return secondary?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if primary.handles(name) { return primary.loadImage(name, size: size, scale: scale, update: update) }
        return secondary?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if primary.handles(name) { return primary.loadImage(name, size: size, scale: scale, options: options, update: update) }
        guard let secondary else { return nil }
        return secondary.appliesTransforms(name) ? secondary.loadImage(name, size: size, scale: scale, options: options, update: update) : secondary.loadImage(name, size: size, scale: scale, update: update)
    }
}

private final class PreviewStarGiftImages: LoomImageSource {
    private weak var context: (any AccountContextProtocol)?
    private let option: PreviewGiftSource

    init(context: any AccountContextProtocol, option: PreviewGiftSource) {
        self.context = context
        self.option = option
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("giftPreviewRibbon:")
            || name.hasPrefix("giftPreviewLettering:")
            || name.hasPrefix("giftPreviewEmojiIcon:")
            || name == "emoji:giftPreviewStar"
            || name.hasPrefix("emoji:giftPreviewChevron.")
    }

    func appliesTransforms(_ name: String) -> Bool {
        false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("giftPreviewRibbon:") {
            let parts = name.split(separator: ":")
            let isDark = parts.count > 1 && parts[1] == "dark"
            let glass = parts.count > 2 && parts[2] == "1"
            let image = GiftRibbonView.artwork(colors: GiftRibbonPalette.chatOverlay(isDark: isDark), direction: .mirroredDiagonal, glass: glass)
            update(image, true)
            return nil
        }
        if name.hasPrefix("giftPreviewLettering:") {
            let total = Int(name.dropFirst("giftPreviewLettering:".count)) ?? 0
            let text = L.star.transactionAvailabilityOf(1, total.prettyNumber)
            update(GiftRibbonView.letteringImage(text: text, textColor: .white), true)
            return nil
        }
        if name.hasPrefix("giftPreviewEmojiIcon:") {
            let image = TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(theme.colors.grayIcon)
            update(image, true)
            return nil
        }
        if name == "emoji:giftPreviewStar" {
            guard let context else { update(nil, true); return nil }
            let file = LocalAnimatedSticker.star_currency_new.file
            var holder: InlineStickerItemLayer?
            holder = InlineStickerItemLayer(
                account: context.account,
                inlinePacksContext: nil,
                emoji: .init(fileId: file.fileId.id, file: file, emoji: clown),
                size: size,
                playPolicy: .loop,
                contentDidUpdate: { image in
                    update(image, false)
                }
            )
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        }
        if name.hasPrefix("emoji:giftPreviewChevron.") {
            let hexStr = String(name.dropFirst("emoji:giftPreviewChevron.".count))
            let color = PreviewStarGiftLoomLibrary.parseHex(hexStr) ?? theme.colors.link
            let chevron = NSImage(named: "Icon_GeneralNext")?.precomposed(color)
            guard let chevron else { update(nil, true); return nil }
            let target = size.width > 0 && size.height > 0 ? size : chevron.backingSize
            let image = generateImage(target, contextGenerator: { rectSize, ctx in
                ctx.clear(rectSize.bounds)
                let drawSize = chevron.backingSize
                let x = floor((rectSize.width - drawSize.width) / 2)
                let y = floor((rectSize.height - drawSize.height) / 2)
                ctx.draw(chevron, in: CGRect(x: x, y: y, width: drawSize.width, height: drawSize.height))
            })
            update(image, true)
            return nil
        }
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, update: update)
    }
}

private final class ChatWallpaperLayerHost: LoomHostedLayer {
    let layer = CALayer()
    private var lastMode: TableBackgroundMode?
    private var lastSize: CGSize = .zero
    private var lastIsDark: Bool?
    private var lastRev: Int = -1
    private var gradientLayer: CAGradientLayer?
    private var multiGradientLayer: CALayer?
    private var tileLayers: [CALayer] = []

    init() {
        layer.masksToBounds = true
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme loomTheme: LoomTheme) {
        guard size.width > 0, size.height > 0 else { return }
        let presentation = theme.withUpdatedChatMode(true)
        let mode = presentation.backgroundMode
        let isDark = presentation.colors.isDark
        let rev = Int(element.style.value)
        if mode == lastMode && size == lastSize && isDark == lastIsDark && rev == lastRev {
            return
        }
        lastMode = mode
        lastSize = size
        lastIsDark = isDark
        lastRev = rev

        clearSublayers()

        switch mode {
        case let .color(color):
            layer.backgroundColor = color.withAlphaComponent(1.0).cgColor
        case let .gradient(colors, rotation):
            layer.backgroundColor = NSColor.clear.cgColor
            applyGradient(colors: colors.map { $0.withAlphaComponent(1.0) }, rotation: rotation, size: size)
        case let .background(image, intensity, colors, rotation, _):
            layer.backgroundColor = NSColor.clear.cgColor
            let resolvedColors = colors?.map { $0.withAlphaComponent(1.0) }
            if let resolvedColors, !resolvedColors.isEmpty {
                applyGradient(colors: resolvedColors, rotation: rotation, size: size)
            }
            let shouldTile = (resolvedColors?.count ?? 0) > 1
            let tileHost = CGRect(origin: .zero, size: CGSize(width: size.width, height: max(500, size.height)))
            let imageSize = image.size
            let fitted = imageSize.aspectFitted(tileHost.size)
            var rects: [CGRect] = []
            if shouldTile && fitted.width < tileHost.width && fitted.width > 0 {
                var x: CGFloat = 0
                while x < tileHost.width {
                    rects.append(CGRect(x: x, y: (tileHost.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
                    x += fitted.width
                }
            } else {
                rects.append(tileHost.focus(imageSize.aspectFilled(tileHost.size)))
            }
            let invertPattern = isDark || (resolvedColors?.count ?? 0) == 1
            let intense = Float(abs(intensity ?? 50)) / 100.0
            for rect in rects {
                let tile = CALayer()
                tile.contents = image
                tile.contentsGravity = .resize
                tile.frame = rect
                if let resolvedColors, !resolvedColors.isEmpty, !invertPattern {
                    tile.compositingFilter = "softLightBlendMode"
                    tile.opacity = intense
                } else {
                    tile.compositingFilter = nil
                    tile.opacity = 1.0
                }
                layer.addSublayer(tile)
                tileLayers.append(tile)
            }
        default:
            layer.backgroundColor = presentation.colors.background.cgColor
        }
    }

    private func clearSublayers() {
        gradientLayer?.removeFromSuperlayer()
        gradientLayer = nil
        multiGradientLayer?.removeFromSuperlayer()
        multiGradientLayer = nil
        for tile in tileLayers {
            tile.removeFromSuperlayer()
        }
        tileLayers.removeAll()
    }

    private func applyGradient(colors: [NSColor], rotation: Int32?, size: CGSize) {
        if colors.count > 2 {
            let preview = AnimatedGradientBackgroundView.generatePreview(size: CGSize(width: 200, height: 200), colors: colors)
            let imgLayer = CALayer()
            imgLayer.contents = preview
            imgLayer.contentsGravity = .resize
            imgLayer.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(imgLayer)
            multiGradientLayer = imgLayer
            return
        }
        let grad = CAGradientLayer()
        grad.isGeometryFlipped = false
        grad.frame = CGRect(origin: .zero, size: size)
        let cgColors = [colors.last, colors.first].compactMap { $0?.cgColor }
        if let first = cgColors.first, let last = cgColors.last {
            let rgb = CGColorSpaceCreateDeviceRGB()
            if let from = first.converted(to: rgb, intent: .defaultIntent, options: nil)?.components, from.count == 4,
               let to = last.converted(to: rgb, intent: .defaultIntent, options: nil)?.components, to.count == 4 {
                let count = 9
                var stops: [CGColor] = []
                var locations: [NSNumber] = []
                for index in 0 ..< count {
                    let fraction = CGFloat(index) / CGFloat(count - 1)
                    var components = (0 ..< 4).map { from[$0] + (to[$0] - from[$0]) * fraction }
                    if let c = CGColor(colorSpace: rgb, components: &components) {
                        stops.append(c)
                        locations.append(NSNumber(value: Double(fraction)))
                    }
                }
                grad.colors = stops
                grad.locations = locations
            } else {
                grad.colors = [first, last]
            }
        }
        let angle = CGFloat(rotation ?? 0) * CGFloat.pi / 180.0
        let x = size.width * sin(angle) / size.height
        let y = cos(angle)
        let length = x * x + y * y
        if length > 0 {
            let dx = x / length / 2.0
            let dy = y / length / 2.0
            grad.startPoint = CGPoint(x: 0.5 - dx, y: 0.5 - dy)
            grad.endPoint = CGPoint(x: 0.5 + dx, y: 0.5 + dy)
        }
        layer.addSublayer(grad)
        gradientLayer = grad
    }
}

private final class GiftBadgeShapeCache {
    private let lock = NSLock()
    private var entry: (width: Double, tail: Double, value: Value)?

    func value(width: Double, tail: Double, make: () -> Value) -> Value {
        lock.lock()
        if let entry, entry.width == width, entry.tail == tail {
            lock.unlock()
            return entry.value
        }
        lock.unlock()
        let value = make()
        lock.lock()
        entry = (width, tail, value)
        lock.unlock()
        return value
    }
}

private final class GiftPreviewText {
    let registry = LoomHostText(limit: 6, keepsTextForRegistration: true)
    private var labels: [String: (text: NSAttributedString, value: Value)] = [:]

    func record(_ title: String, color: NSColor, id: String, font: NSFont = .medium(.text),
                alignment: TextSystem.AttributedTextAlignment = .center, padding: CGFloat = 38, lineLimit: Int? = 1) -> Value {
        let text = NSAttributedString.initialize(string: title, color: color, font: font)
        if let label = labels[id], label.text.isEqual(to: text) {
            return label.value
        }
        let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: alignment, lineLimit: lineLimit)
        let spans: [Value]
        if let layout {
            let generation = registry.register(id, layout.withFixedColors())
            spans = [.record(["text": .string(title), "host": .string(id), "gen": .int(Int(generation))])]
        } else {
            registry.unregister(id)
            spans = []
        }
        let value = Value.record([
            "width": .double(Double((layout?.size.width ?? 0) + padding)),
            "height": .double(Double(layout?.size.height ?? 0)),
            "spans": .list(spans)
        ])
        labels[id] = (text, value)
        return value
    }
}
