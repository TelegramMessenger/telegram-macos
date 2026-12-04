import Cocoa
import InlineStickerLayer
import InputDataUI
import Localization
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum StarAuctionBidLoomLibrary {
    static func make(context: any AccountContextProtocol, environment: LoomUIEnvironment, peerId: EnginePeer.Id, gift: StarGift.Gift, auctionContext: GiftAuctionContext, hideName: Bool, text: String, entities: [MessageTextEntity]) -> (libraries: LoomLibraries, images: LoomPeerAvatars, layers: LoomHostedLayerFactory, hostTextRegistry: LoomHostText) {
        LiveReactionSliderGesture.registerPlugin()
        let images = makeImages(context: context, gift: gift)
        let auction = Auction(context: context, gift: gift, auctionContext: auctionContext, images: images)
        let invoice: (Bool, Int64) -> BotPaymentInvoiceSource = { update, amount in
            .starGiftAuctionBid(update: update, hideName: hideName, peerId: peerId, giftId: gift.id, bidAmount: amount, text: text, entities: entities)
        }
        return (makeLibraries(auction: auction, environment: environment, invoice: invoice), images, StarReactionsLoomLibrary.liveLayers, auction.badgeText.registry)
    }

    private static func makeLibraries(auction: Auction, environment: LoomUIEnvironment, invoice: @escaping (Bool, Int64) -> BotPaymentInvoiceSource) -> LoomLibraries {
        let context = auction.context
        let libraries = LoomLibraries([LoomTelegramLibraries.auctionBid])
        let payment = MetaDisposable()
        let acquired = MetaDisposable()
        libraries.implementSource("auctionBid.state") { args, _, update in
            let watching = args.first?.isTruthy == true ? nil : auction.watch()
            let subscription = auction.state.get().start(next: update)
            return {
                subscription.dispose()
                watching?.dispose()
                payment.set(nil)
                acquired.set(nil)
            }
        }
        libraries.implement("auctionBid.estimate") { args in
            guard let amount = args.first?.asInt, let myPeer = context.myPeer,
                  let place = auction.latest?.getPlace(myBid: Int64(amount), myBidDate: context.timestamp)?.place else { return .null }
            return bidder(.init(myPeer), amount: Int64(amount), place: place, outbid: place > auction.gift.auctionGiftsPerRound ?? 0)
        }
        libraries.implement("auctionBid.color") { args in
            .string(String(format: "#%06x", getStarAmountColorMapping(value: Int64(args.first?.asInt ?? 0)).rgb))
        }
        libraries.implement("auctionBid.badgeLayout") { args in
            auction.badgeText.record(args[0].text)
        }
        libraries.implement("auctionBid.countdown") { args in .string(timerText(args.first?.asInt ?? 0)) }
        libraries.implement("auctionBid.starsLabel") { args in
            guard let amount = args.first?.asInt else { return .null }
            let label = L.star.listItemCount(amount)
            return .string(args.last?.isTruthy == true ? label.replacingOccurrences(of: String(amount), with: amount.formattedWithSeparator) : label)
        }
        libraries.implementAction("auctionBid.balanceHaptic") { _, _ in
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        }
        libraries.implementAction("auctionBid.openCustom") { args, call in
            guard args.count == 4, let amount = args[0].asInt, let maximum = args[1].asInt, let dropSize = args[2].asInt else { return }
            let state: [String: Value] = ["custom": .bool(true), "customText": .string(String(amount)), "customMaximum": .int(maximum), "customDropSize": .int(dropSize)]
            let event = args[3].text
            let customLibraries = makeLibraries(auction: auction, environment: environment, invoice: invoice)
            let meta: [String: Value] = ["width": .int(300), "analytics": .string("gifts.auction.custom_bid"), "modalBackground": .null, "background": .null, "buttonState": .null, "closeButton": .bool(true), "headerEdge": .null]
            guard let modal = LoomScreens.make(.bundled(id: "stars.auctionbid", bundle: .module), environment: environment, account: context, title: L.star.auctionBidPlaceCustomBid, state: state, libraries: customLibraries, images: auction.images, meta: meta, onResult: { result in
                if result == .bool(true) { call.send(event, []) }
            }) as? ModalViewController else { return }
            showModal(with: modal, for: window(call, context))
        }
        libraries.implementAction("auctionBid.submit") { args, call in
            guard args.count == 3, let amount = args[0].asInt, amount > 0 else { return }
            let event = args[2].text
            guard let current = auction.latest, case .ongoing = current.auctionState else {
                call.send(event, [.string("UnknownError"), .null])
                return
            }
            let source = invoice(current.myState.bidAmount != nil, Int64(amount))
            guard let signal = starGiftPurchaseSignal(count: 1, session: auction.purchaseSession, closesSessionOnCompletion: false, make: { paymentSignal(context: context, source: source) }) else {
                call.send(event, [.null, .null, .bool(true)])
                return
            }
            let isCustom = args[1].isTruthy
            var replied = false
            let cancellable = signal |> afterDisposed {
                if isCustom {
                    DispatchQueue.main.async {
                        if !replied { call.send(event, [.null, .null, .bool(true)]) }
                    }
                }
            }
            let request = isCustom ? showModalProgress(signal: cancellable, for: window(call, context)) : cancellable
            payment.set(request.start(next: { _ in
                replied = true
                context.starsContext.load(force: true)
                call.send(event, [.null, .null])
            }, error: { error in
                replied = true
                call.send(event, paymentError(error))
            }, completed: {
                if !replied {
                    replied = true
                    call.send(event, [.string("UnknownError"), .null])
                }
            }))
        }
        libraries.implementAction("auctionBid.topUp") { args, call in
            guard let amount = args.first?.asInt else { return }
            if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: Int64(amount))) {
                showModal(with: controller, for: window(call, context))
            }
        }
        libraries.implementAction("auctionBid.openAcquired") { _, call in
            let target = window(call, context)
            let signal = context.engine.payments.getGiftAuctionAcquiredGifts(giftId: auction.gift.id) |> deliverOnMainQueue
            acquired.set(showModalProgress(signal: signal, for: target).start(next: { gifts in
                if let modal = Star_AuctionAcquiredController(context: context, gift: auction.gift, gifts: gifts) { showModal(with: modal, for: target) }
            }))
        }
        libraries.implementAction("auctionBid.placedNotice") { args, call in
            guard args.count == 2 else { return }
            showModalText(for: window(call, context), text: args[1].text, title: args[0].text)
        }
        return libraries
    }

    private static func window(_ call: LoomCall, _ context: any AccountContextProtocol) -> Window {
        ((call.origin as? NSView)?.window as? Window) ?? context.window
    }

    private static func paymentSignal(context: any AccountContextProtocol, source: BotPaymentInvoiceSource) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> {
        context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil)
        |> `catch` { error -> Signal<BotPaymentForm, SendBotPaymentFormError> in
            switch error {
            case .disallowedStarGift: return .fail(.disallowedStarGift)
            case .starGiftUserLimit: return .fail(.starGiftUserLimit)
            default: return .fail(.generic)
            }
        }
        |> mapToSignal { form in context.engine.payments.sendStarsPaymentForm(formId: form.id, source: source) }
        |> deliverOnMainQueue
    }

    private static func paymentError(_ error: SendBotPaymentFormError) -> [Value] {
        switch error {
        case .alreadyPaid: return [.string("Checkout.ErrorInvoiceAlreadyPaid"), .null]
        case .generic: return [.string("UnknownError"), .null]
        case .paymentFailed: return [.string("Checkout.ErrorPaymentFailed"), .null]
        case .precheckoutFailed: return [.string("Checkout.ErrorPrecheckoutFailed"), .null]
        case .starGiftOutOfStock: return [.string("Gift.SoldOut.Error"), .null]
        case .disallowedStarGift: return [.string("Gift.Send.Disallow.Error"), .null]
        case .starGiftUserLimit: return [.string("Gift.Options.Gift.BuyLimitReached"), .null]
        case let .serverProvided(text): return [.null, .string(text)]
        }
    }

    static func bidder(_ peer: EnginePeer, amount: Int64, place: Int32, outbid: Bool) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "name": .string(peer._asPeer().displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "amount": .int(Int(amount)),
            "place": .int(Int(place)),
            "outbid": .bool(outbid),
            "rankWidth": .double(Double(rankLayout(Int(place), color: .white).0.size.width + 7)),
        ])
    }

    private final class Auction {
        let context: any AccountContextProtocol
        let gift: StarGift.Gift
        let auctionContext: GiftAuctionContext
        let images: LoomPeerAvatars
        let state = ValuePromise<Value>(ignoreRepeated: true)
        let badgeText = StarsAmountBadgeText()
        let purchaseSession = StarPurchaseSession()
        var latest: GiftAuctionContext.State?
        var balance: Int64 = 0

        init(context: any AccountContextProtocol, gift: StarGift.Gift, auctionContext: GiftAuctionContext, images: LoomPeerAvatars) {
            self.context = context
            self.gift = gift
            self.auctionContext = auctionContext
            self.images = images
        }

        func watch() -> Disposable {
            publish()
            context.starsContext.load(force: true)
            var round: Int32?
            let disposable = (combineLatest(context.starsContext.state, auctionContext.state, appearanceSignal) |> deliverOnMainQueue).startStrict(next: { [weak self] stars, latest, _ in
                guard let self else { return }
                balance = stars?.balance.value ?? 0
                self.latest = latest
                if case let .ongoing(_, _, _, _, _, _, _, _, currentRound, _, _, _) = latest?.auctionState, round != currentRound {
                    round = currentRound
                    context.starsContext.load(force: true)
                }
                publish()
            })
            return disposable
        }

        private static func palette() -> Value {
            let colors = theme.colors
            let hex = { (color: NSColor) in String(format: "%06x", color.rgb) }
            return .record(["plus": .string(hex(colors.grayIcon)), "key": .string([colors.greenUI, colors.redUI, colors.darkGrayText].map(hex).joined())])
        }

        private func publish() {
            var data: [String: Value] = ["ready": .bool(true), "finished": .bool(false), "balance": .int(Int(balance)), "giftTitle": .string(gift.title ?? ""), "palette": Self.palette()]
            defer { state.set(.record(data)) }
            guard let latest else { return }
            guard case let .ongoing(_, start, _, minimum, levels, bidders, nextDrop, _, round, rounds, _, lastGift) = latest.auctionState else {
                data["finished"] = .bool(true)
                return
            }
            let my = latest.myState
            let dropSize = gift.auctionGiftsPerRound ?? 0
            let myPeer = context.myPeer.map(EnginePeer.init)
            let myRank = latest.getPlace(myBid: my.bidAmount, myBidDate: my.bidDate)?.place
            let leaders = Array(bidders.prefix(3))
            images.update(leaders.map { $0._asPeer() } + (myPeer.map { [$0._asPeer()] } ?? []))
            var top = leaders.enumerated().map { index, peer in
                let place = Int32(index + 1)
                let level = levels.first(where: { $0.position == place })?.amount ?? 0
                return bidder(peer, amount: peer.id == context.peerId ? max(my.bidAmount ?? 0, level) : level, place: place, outbid: false)
            }
            if let myPeer, let myBid = my.bidAmount, my.bidDate != nil, let myRank {
                let mine = bidder(myPeer, amount: myBid, place: myRank, outbid: myRank > dropSize)
                data["mine"] = mine
                if top.count < 3, !leaders.contains(where: { $0.id == myPeer.id }) { top.append(mine) }
            }
            let maxAmount: Int
            if case let .record(first)? = top.first, let amount = first["amount"]?.asInt {
                maxAmount = max(50_000, Int(Double(amount) * 1.5))
            } else {
                maxAmount = 10_000
            }
            let giftStart = gift.auctionStartDate ?? 0
            data.merge([
                "round": .int(Int(round)), "dropSize": .int(Int(dropSize)), "start": .int(Int(start)),
                "giftStart": .int(Int(giftStart)), "nextDrop": .int(Int(nextDrop)), "timeDifference": .double(context.timeDifference),
                "giftsLeft": .int(Int(dropSize) * Int(rounds - round + 1)), "lastGift": .int(Int(lastGift)),
                "minimum": .int(Int(minimum)), "myMinimum": .int(Int(my.minBidAmount ?? minimum)),
                "myBid": .int(Int(my.bidAmount ?? 0)), "bidDate": my.bidDate.map { .int(Int($0)) } ?? .null,
                "maximum": .int(maxAmount), "top": .list(top), "acquired": .int(Int(my.acquiredCount)),
                "winningMinimum": levels.first(where: { $0.position == dropSize }).map { .int(Int($0.amount)) } ?? .null,
            ]) { _, new in new }
        }
    }

    static func makeImages(context: any AccountContextProtocol, gift: StarGift.Gift) -> LoomPeerAvatars {
        let artwork = LoomImagePipeline()
        let account = context.account
        for (name, file, once) in [
            ("emoji:auctionBidStars", LocalAnimatedSticker.star_currency_new.file, false),
            ("emoji:auctionBidBalance", LocalAnimatedSticker.star_currency_new.file, true),
            ("emoji:auctionBidGift", gift.file, false),
        ] {
            artwork.register(name) { _, size, _, update in
                let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: once ? .onceEnd : .loop, contentDidUpdate: { update($0, false) })
                sticker.isPlayable = true
                return { sticker.isPlayable = false }
            }
        }
        artwork.register("auctionBidRank:") { name, _, scale, update in
            let parts = name.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 4, let place = Int(parts[1]) else { return nil }
            update(rankImage(place, style: parts[2], scale: scale), true)
            return nil
        }
        artwork.register("auctionBidPlus:") { name, _, _, update in
            guard let rgb = UInt32(name.dropFirst("auctionBidPlus:".count), radix: 16) else { return nil }
            update(TelegramThemeHooks.shared.image(.iconPremiumPlus).precomposed(NSColor(rgb: rgb)), true)
            return nil
        }
        artwork.register("auctionBidInputStar") { _, _, _, update in
            update(TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), true)
            return nil
        }
        return LoomPeerAvatars(account: account, fallback: artwork, placeholderFont: { _ in .avatar(13) })
    }

    private static func rankLayout(_ place: Int, color: NSColor) -> (TextNodeLayout, TextNode) {
        TextNode.layoutText(.initialize(string: String(place), color: color, font: .avatar(13)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .center)
    }

    private static func rankImage(_ place: Int, style: Substring, scale: CGFloat) -> CGImage? {
        let color: NSColor
        switch style {
        case "top": color = .white
        case "winning": color = theme.colors.greenUI
        case "outbid": color = theme.colors.redUI
        default: color = theme.colors.darkGrayText
        }
        let (layout, node) = rankLayout(place, color: color)
        let palette: [NSColor]
        switch (style, place) {
        case ("top", 1): palette = [NSColor(0xFFAC04), NSColor(0xFFCA35)]
        case ("top", 2): palette = [NSColor(0xABABAB), NSColor(0xAFAFAF)]
        case ("top", 3): palette = [NSColor(0xD17C3F), NSColor(0xD88E4F)]
        default: palette = [.clear, .clear]
        }
        return generateImage(NSMakeSize(max(layout.size.width + 7, 24), 24), scale: scale, rotatedContext: { size, graphics in
            graphics.clear(size.bounds)
            graphics.round(size, size.height / 2)
            if let gradient = CGGradient.evenlySpaced(palette.map(\.cgColor), colorSpace: DeviceGraphicsContextSettings.shared.colorSpace) {
                graphics.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            node.draw(size.bounds.focus(layout.size), in: graphics, backingScaleFactor: scale, backgroundColor: .clear)
        })
    }
}
