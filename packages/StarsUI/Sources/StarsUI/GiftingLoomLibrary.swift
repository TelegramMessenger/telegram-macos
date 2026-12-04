import AppKit
import AlertsUI
import InAppPurchaseManager
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit


private struct GiftingConfirmationCaption {
    let fitWidth: Value
    let content: Value

    init(_ title: String, color: NSColor, key: String, registry: LoomHostText, paletteIdentity: Int) {
        let text = NSAttributedString.initialize(string: title, color: color, font: .medium(.text))
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .center, lineLimit: 1) else {
            registry.unregister(key)
            fitWidth = .double(0)
            content = .record(["spans": .list([]), "width": .double(0), "height": .double(0)])
            return
        }
        let generation = registry.register(key, layout.withPaletteIdentity(paletteIdentity))
        fitWidth = .double(Double(layout.size.width + 20))
        content = .record([
            "spans": .list([.record(["text": .string(title), "host": .string(key), "gen": .int(Int(generation))])]),
            "width": .double(Double(layout.size.width)),
            "height": .double(Double(layout.size.height)),
        ])
    }
}

private func giftingConfirmationFooter(confirm: String, cancel: String, presentation: TelegramPresentationTheme, registry: LoomHostText, paletteIdentity: Int) -> [String: Value] {
    let colors = presentation.colors
    let confirmColor: NSColor = colors.accent.lightness > 0.8 ? .black : .white
    let primary = GiftingConfirmationCaption(confirm, color: confirmColor, key: "confirm", registry: registry, paletteIdentity: paletteIdentity)
    let secondary = GiftingConfirmationCaption(cancel, color: colors.darkGrayText, key: "cancel", registry: registry, paletteIdentity: paletteIdentity)
    return [
        "confirmFitWidth": primary.fitWidth,
        "cancelFitWidth": secondary.fitWidth,
        "confirmCaption": primary.content,
        "cancelCaption": secondary.content,
        "glassAppearance": .string(presentation.appearance.glassAppearance == .forceDark ? "dark" : "light"),
    ]
}

public enum GiftingLoomLibrary {
    public static func make(context: any AccountContextProtocol, peerId: PeerId, isBirthday: Bool, starGiftsContext: ProfileGiftsContext?) -> (libraries: LoomLibraries, images: LoomImageSource, layers: LoomHostedLayerFactory, media: LoomNativeControlFactory, hostTextRegistry: LoomHostText) {
        let catalog = Catalog(context: context, peerId: peerId, birthday: isBirthday, starGiftsContext: starGiftsContext)
        let libraries = LoomLibraries([LoomTelegramLibraries.gifting])
        libraries.implementSource("gifting.catalog") { _, _, update in
            catalog.subscribe(update)
        }
        libraries.implement("gifting.intro") { args in
            Catalog.intro(args[0].text, name: args[1].text)
        }
        libraries.implementAction("gifting.checkLock") { args, call in
            catalog.checkLock(args[0].text, call: call)
        }
        libraries.implementAction("gifting.lookupAuction") { args, call in
            catalog.lookupAuction(args[0].text, call: call)
        }
        libraries.implementAction("gifting.continueAuction") { args, call in
            catalog.continueAuction(args[0].text, call: call)
        }
        libraries.implementAction("gifting.open") { args, call in
            catalog.open(args[0].text, id: args[1].text, call: call)
        }
        libraries.implementAction("gifting.transfer") { args, _ in
            catalog.transfer(args[0].text)
        }
        libraries.implementAction("gifting.confirmTransfer") { args, call in
            catalog.confirmTransfer(event: args[0].text, id: args[1].text, text: args[2].text, button: args[3].text, call: call)
        }
        libraries.implementAction("gifting.confirmRecipient") { args, call in
            catalog.confirmRecipient(event: args[0].text, id: args[1].text, title: args[2].text, text: args[3].text, button: args[4].text, call: call)
        }
        return (libraries, catalog.cards.images, catalog.cards.layers, media(), catalog.cards.hostTextRegistry)
    }

    private static func media() -> LoomNativeControlFactory {
        return { element, _ in
            guard element.kind == .media, element.style.image == "gifting:scene" else { return nil }
            return StarsSceneView.giftStar(size: element.frame.size)
        }
    }

    private final class Catalog {
        let context: any AccountContextProtocol
        let cards: GiftCardsLoom
        let avatars: LoomPeerAvatars
        private let peerId: PeerId
        private let birthday: Bool
        private let starGiftsContext: ProfileGiftsContext?
        private var ownedGiftsContext: ProfileGiftsContext?
        private(set) var peer: EnginePeer?
        private var disallowed: TelegramDisallowedGifts = []
        private var cachedGifts: [StarGift.Gift] = []
        private var starGifts: [String: PeerStarGift] = [:]
        private var products: [String: PremiumPaymentOption] = [:]
        private var collectibles: [String: ProfileGiftsContext.State.StarGift] = [:]
        private var auction: GiftAuctionContext?
        private var auctionRecipient: EnginePeer?
        private var lockedGiftInfo: (id: String, text: String, entities: [MessageTextEntity])?
        private var cardAssets: [String: (option: GiftOptionsRowItem.Option, badge: String?, revision: Int)] = [:]
        private var assetsRevision = 0
        private var appearance: Appearance?
        private let request = MetaDisposable()
        private let payments: [PremiumPaymentOption]

        init(context: any AccountContextProtocol, peerId: PeerId, birthday: Bool, starGiftsContext: ProfileGiftsContext?) {
            self.context = context
            self.peerId = peerId
            self.birthday = birthday
            self.starGiftsContext = starGiftsContext
            avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { NSFont.avatar($0.width > 80 ? 18 : 13) })
            cards = GiftCardsLoom(context: context, fallback: avatars)
            payments = Self.paymentOptions(context.premiumProductsAndPrice)
        }

        deinit {
            request.dispose()
        }

        func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
            let owned = ProfileGiftsContext(account: context.account, peerId: context.peerId, filter: [.unique, .displayed, .hidden])
            ownedGiftsContext = owned
            let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            let birthdays = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: peerId))
            let peerView = context.account.viewTracker.peerView(peerId, updateData: true)
            let gifts = context.engine.payments.cachedStarGifts()
            let disposables = DisposableSet()
            disposables.add((combineLatest(peer, birthdays, peerView, gifts, owned.state, context.starsContext.state, appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] peer, birthday, peerView, gifts, owned, stars, _ in
                guard let self, let peer else { return }
                let disallowed = self.peerId == self.context.peerId ? [] : (peerView.cachedData as? CachedUserData)?.disallowedGifts ?? []
                if let gifts { self.cachedGifts = gifts.compactMap { $0.generic } }
                update(self.snapshot(peer: peer, birthday: self.birthday || birthday?.isEligble == true, gifts: self.cachedGifts, owned: owned.filteredGifts, disallowed: disallowed, balance: stars?.balance.value))
            }))
            disposables.add(context.engine.payments.keepStarGiftsUpdated().startStrict())
            return { [weak self] in
                disposables.dispose()
                self?.request.set(nil)
                self?.ownedGiftsContext = nil
            }
        }

        func snapshot(peer: EnginePeer, birthday: Bool, gifts: [StarGift.Gift], owned: [ProfileGiftsContext.State.StarGift], disallowed: TelegramDisallowedGifts, balance: Int64?) -> Value {
            self.peer = peer
            self.disallowed = disallowed
            avatars.update([peer._asPeer()])
            if appearance != appAppearance {
                appearance = appAppearance
                cardAssets.removeAll(keepingCapacity: true)
            }
            cards.reset()
            starGifts.removeAll(keepingCapacity: true)
            products.removeAll(keepingCapacity: true)
            collectibles.removeAll(keepingCapacity: true)
            let peerName = peer._asPeer().displayTitle
            let noLimited = disallowed.contains(.limited)
            let noUnlimited = disallowed.contains(.unlimited)
            var birthdayRows: [Value] = []
            var giftRows: [Value] = []
            for gift in gifts {
                let key = "stars.\(gift.id)"
                guard starGifts[key] == nil else { continue }
                let option = PeerStarGift(media: gift.file, stars: gift.price, limited: gift.availability != nil, native: .generic(gift))
                starGifts[key] = option
                let isResale = gift.hasResaleAvailability
                guard isResale || !(option.limited ? noLimited : noUnlimited) else { continue }
                let row = cardRecord(.initialize(option), key: key, fields: [
                    "limited": .bool(option.limited),
                    "resale": .bool(isResale),
                    "unavailable": .bool(gift.availability?.remains == 0),
                    "premiumOnly": .bool(gift.flags.contains(.requiresPremium)),
                    "auction": .bool(gift.isAuction),
                    "limitReached": .bool(gift.perUserLimit?.remains == 0),
                    "limit": .int(Int(gift.perUserLimit?.total ?? 0)),
                ])
                if birthday && gift.flags.contains(.isBirthdayGift) {
                    birthdayRows.append(row)
                } else {
                    giftRows.append(row)
                }
            }
            if !birthdayRows.isEmpty {
                birthdayRows.append(contentsOf: giftRows)
                giftRows = birthdayRows
            }
            let resaleRows = giftRows.filter {
                guard case let .record(row) = $0 else { return false }
                return row["resale"] == .bool(true)
            }
            let ownedRows = owned.compactMap { gift -> Value? in
                guard let unique = gift.gift.unique else { return nil }
                let key = "owned.\(unique.id)"
                guard collectibles[key] == nil else { return nil }
                collectibles[key] = gift
                return cardRecord(.initialize(gift, context: context, transfrarable: true), key: key, fields: [
                    "name": .string(escapedPlaintextForMarkdown("\(unique.title) #\(unique.number)")),
                    "cost": gift.transferStars.map { .int(Int($0)) } ?? .null,
                ])
            }
            let productRows = payments.map { option -> Value in
                let key = "premium.\(option.months)"
                products[key] = option
                return cardRecord(.initialize(option), key: key, fields: [:])
            }
            cardAssets = cardAssets.filter { starGifts[$0.key] != nil || collectibles[$0.key] != nil || products[$0.key] != nil }
            return .record([
                "ready": .bool(true),
                "peerName": .string(peerName),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "markdownName": .string(escapedPlaintextForMarkdown(peerName)),
                "user": .bool(peer._asPeer().isUser),
                "channel": .bool(peerId.namespace == Namespaces.Peer.CloudChannel),
                "rejectsAll": .bool(disallowed == .All),
                "noPremium": .bool(disallowed.contains(.premium)),
                "noUnique": .bool(disallowed.contains(.unique)),
                "balance": balance.map { .int(Int($0)) } ?? .null,
                "gifts": .list(giftRows),
                "resale": .list(resaleRows),
                "collectibles": .list(ownedRows),
                "products": .list(productRows),
                "introMarker": .string(Self.introMarker),
            ])
        }

        private func cardRecord(_ option: GiftOptionsRowItem.Option, key: String, fields: [String: Value]) -> Value {
            let badge = option.badge?.text
            if cardAssets[key]?.option != option || cardAssets[key]?.badge != badge {
                assetsRevision += 1
                cardAssets[key] = (option, badge, assetsRevision)
            }
            let assetKey = "\(key).\(cardAssets[key]?.revision ?? 0)"
            let value = cards.record(option, key: assetKey, catalog: true)
            guard case var .record(record) = value else { return value }
            record["id"] = .string("gift." + key)
            record["key"] = .string(key)
            for (name, field) in fields {
                record[name] = field
            }
            return .record(record)
        }

        static let introMarker = UUID().uuidString.replacingOccurrences(of: "-", with: "")

        static func intro(_ markdown: String, name: String) -> Value {
            let values = MarkdownTemplateValues()
            let body = MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text)
            let bold = MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text)
            let template = markdown.replacingOccurrences(of: introMarker, with: values.insert(name))
            let text = values.render(template, attributes: MarkdownAttributes(body: body, bold: bold, link: body, linkAttribute: { (NSAttributedString.Key.link.rawValue, $0) }))
            var spans: [Value] = []
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
                spans.append(.record([
                    "text": .string(text.attributedSubstring(from: range).string),
                    "weight": .string(attributes[.font] as? NSFont == bold.font ? "bold" : "regular"),
                    "link": (attributes[.link] as? String).map(Value.string) ?? .null,
                ]))
            }
            return .list(spans)
        }

        static func paymentOptions(_ price: ([PremiumGiftProduct], (Int64, NSDecimalNumber))) -> [PremiumPaymentOption] {
            let (products, (monthly, _)) = price
            var seen: Set<Int32> = []
            return products.filter { seen.insert($0.months).inserted }.reversed().map { product in
                let months = product.months
                let title = months == 12 ? L.giveaway.paymentOptionsYear : L.giveaway.paymentOptionsMonths(Int(months))
                let discountRatio = monthly > 0 && months > 0 ? Float(product.priceCurrencyAndAmount.amount) / Float(months) / Float(monthly) : 1
                let percent = (1 - discountRatio) * 100
                let discount = percent >= 1 && percent <= 100 ? "-\(Int(percent))%" : nil
                let stars = products.first { $0.months == months && $0.giftOption.currency == XTR }
                return PremiumPaymentOption(title: title, desc: product.price, total: product.multipliedPrice(count: 1), discount: discount, months: months, product: product, starProduct: stars)
            }
        }

        private func window(_ call: LoomCall) -> Window {
            (call.origin as? NSView)?.window as? Window ?? context.window
        }

        func checkLock(_ id: String, call: LoomCall) {
            guard let gift = starGifts[id]?.native.generic else { return }
            request.set(nil)
            lockedGiftInfo = nil
            func reply(_ status: String) {
                call.send("lockChecked", [.string(id), .string(status)])
            }
            guard let unlock = gift.lockedUntilDate, Double(unlock) > Date().timeIntervalSince1970 else {
                reply("available")
                return
            }
            let signal = context.engine.payments.checkCanSendStarGift(giftId: gift.id) |> deliverOnMainQueue
            request.set(showModalProgress(signal: signal, for: window(call)).start(next: { [weak self] result in
                switch result {
                case .available:
                    reply("available")
                case .failed:
                    reply("failed")
                case let .unavailable(text, entities):
                    self?.lockedGiftInfo = (id, text, entities)
                    reply("locked")
                }
            }))
        }

        func lookupAuction(_ id: String, call: LoomCall) {
            guard let gift = starGifts[id]?.native.generic else { return }
            let window = window(call)
            let signal = context.giftAuctionsManager.auctionContext(for: .giftId(gift.id)) |> take(1) |> deliverOnMainQueue
            request.set((showModalProgress(signal: signal, for: window)
            |> mapToSignal { [weak self] auction -> Signal<(String, String), NoError> in
                guard let self else { return .complete() }
                self.auction = auction
                guard let auction, auction.gift.generic != nil else { return .single(("missing", "")) }
                if auction.isActive, let recipient = auction.currentBidPeerId, recipient != self.peerId {
                    return self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipient))
                    |> map { peer in
                        guard let peer else { return ("missing", "") }
                        self.auctionRecipient = peer
                        return ("changeRecipient", escapedPlaintextForMarkdown(peer._asPeer().displayTitle))
                    }
                }
                return .single((auction.isActive ? "active" : "inactive", ""))
            }
            |> deliverOnMainQueue).start(next: { status, name in
                call.send("auctionLoaded", [.string(id), .string(status), .string(name)])
            }))
        }

        func continueAuction(_ id: String, call: LoomCall) {
            guard let option = starGifts[id], let auction, auction.gift.giftId == option.native.giftId else { return }
            guard peerId == context.peerId, auction.gift.generic?.upgradeVariantsCount != nil else {
                open("preview", id: id, call: call)
                return
            }
            let context = self.context
            let window = window(call)
            let signal = context.engine.payments.getStarGiftUpgradeAttributes(giftId: auction.gift.giftId) |> deliverOnMainQueue
            request.set(showModalProgress(signal: signal, for: window).start(next: { attributes in
                if let attributes {
                    if let modal = StarGift_SelfAuction_Controller(context: context, gift: auction.gift, attributes: attributes, giftAuctionContext: auction) {
                        showModal(with: modal, for: window)
                    }
                }
            }))
        }

        func open(_ destination: String, id: String, call: LoomCall) {
            let window = window(call)
            if destination == "locked", let info = lockedGiftInfo, info.id == id {
                lockedGiftInfo = nil
                let context = self.context
                var data = ModalAlertData(title: L.giftingController.giftLocked, info: "")
                data.attributedInfo = AppActions.perform(.starsApplyMessageEntities, context, (info.entities, info.text, theme.fontSize, { peerId, _, _, _ in
                    AppActions.perform(.starsOpenChatIfNotCurrent, context, peerId)
                }, theme.colors.darkGrayText, theme.colors.isDark, false)) ?? NSAttributedString()
                showModalAlert(for: window, data: data, completion: { _ in })
                return
            }
            if destination == "stars" {
                if let promo = StarUsePromoController(context: context) { showModal(with: promo, for: window) }
                return
            }
            guard let peer else { return }
            if destination == "premiumGift", let option = products[id] {
                if let modal = PreviewStarGiftController(context: context, option: .premium(option: option.product, starOption: option.starProduct), peer: peer, disallowedGifts: disallowed, starGiftsProfile: starGiftsContext) { showModal(with: modal, for: window) }
                return
            }
            if destination == "topUp", let cost = collectibles[id]?.transferStars {
                if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: cost)) {
                    showModal(with: controller, for: window)
                }
                return
            }
            guard let option = starGifts[id], let gift = option.native.generic else { return }
            switch destination {
            case "limitedPremium":
                prem(with: PremiumBoardingController(context: context, source: .limitedGift(gift)), for: window)
            case "marketplace":
                if let marketplace = StarGift_MarketplaceController(context: context, peerId: peerId, gift: gift) { showModal(with: marketplace, for: window) }
            case "unavailable":
                let transaction = StarsContext.State.Transaction(flags: [.isGift], id: "", count: .init(amount: .init(value: 0, nanos: 0), currency: .stars), date: 0, peer: .unsupported, title: "", description: "", photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: option.native, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
                if let modal = Star_TransactionScreen(context: context, fromPeerId: context.peerId, peer: nil, transaction: transaction, purpose: .unavailableGift) { showModal(with: modal, for: window) }
            case "preview":
                if let modal = PreviewStarGiftController(context: context, option: .starGift(option: option), peer: peer, disallowedGifts: disallowed, starGiftsProfile: starGiftsContext) { showModal(with: modal, for: window) }
            case "auctionBid":
                if let auction, let auctionGift = auction.gift.generic, auctionGift.id == gift.id {
                    if let bid = Star_AuctionBidController(context: context, peerId: peerId, gift: auctionGift, auctionContext: auction) { showModal(with: bid, for: window) }
                }
            case "auctionPreview":
                if let auction, auction.gift.giftId == gift.id {
                    if let preview = Star_AuctionPreviewController(context: context, auctionContext: auction, peerId: peerId, callback: {
                        call.send("auctionContinue", [.string(id)])
                    }) {
                        showModal(with: preview, for: window)
                    }
                }
            default:
                break
            }
        }

        func confirmTransfer(event: String, id: String, text: String, button: String, call: LoomCall) {
            guard let peer, let gift = collectibles[id], let unique = gift.gift.unique else { return }
            let width: CGFloat = 340
            let images = GiftTransferConfirmLoomLibrary.artworkImages(context: context, peer: peer)
            let header = GiftTransferConfirmLoomLibrary.header(context: context, gift: unique, peer: peer, images: images)
            let transfer = GiftTransferConfirmLoomLibrary.record(gift: unique, peer: peer, transferStars: gift.transferStars, header: header, modalWidth: width)
            let file = unique.file
            let layers: LoomHostedLayerFactory = { [weak context = self.context] element in
                guard element.style.image == GiftTransferConfirmLoomLibrary.stickerKey, let file, let context else { return nil }
                return GiftStickerHost(account: context.account, file: file, playPolicy: .onceEnd)
            }
            showConfirmation(title: nil, text: text, button: button, transfer: transfer, images: images, layers: layers, event: event, call: call)
        }

        func confirmRecipient(event: String, id: String, title: String, text: String, button: String, call: LoomCall) {
            guard let peer, let from = auctionRecipient, let option = starGifts[id], let auction, auction.gift.giftId == option.native.giftId else { return }
            let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(15) })
            images.update([from._asPeer(), peer._asPeer()])
            let recipients: Value = .record([
                "from": .string(LoomPeerAvatars.name(from.id)),
                "to": .string(LoomPeerAvatars.name(peer.id)),
                "label": .string("\(from._asPeer().displayTitle) → \(peer._asPeer().displayTitle)"),
            ])
            showConfirmation(title: title, text: text, button: button, recipients: recipients, images: images, event: event, call: call)
        }

        private func showConfirmation(title: String?, text: String, button: String, transfer: Value = .null, recipients: Value = .null, images: LoomImageSource, layers: LoomHostedLayerFactory? = nil, event: String, call: LoomCall) {
            guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
            let cancel = L.modal.cancel
            let okText = NSAttributedString.initialize(string: button, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width
            let cancelText = NSAttributedString.initialize(string: cancel, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width
            let width: CGFloat = title == nil ? 340 : max(260, round(okText + 40 + max(cancelText + 40, okText - 40) + 50))
            func backgroundToken(_ presentation: TelegramPresentationTheme) -> Value {
                let colors = presentation.colors
                return .string(colors.parent.isMonochrome ? (colors.isDark ? "surface" : "card") : "background")
            }
            let presentation = theme
            let background = backgroundToken(presentation)
            let captions = LoomHostText(limit: 2, keepsTextForRegistration: true)
            var state: [String: Value] = [
                "width": .double(Double(width)),
                "transfer": transfer,
                "recipients": recipients,
                "info": .string(text),
                "ink": .string(GiftCardsLoom.hex(presentation.colors.darkGrayText)),
                "background": background,
                "confirmTitle": .string(button),
            ]
            state.merge(giftingConfirmationFooter(confirm: button, cancel: cancel, presentation: presentation, registry: captions, paletteIdentity: environment.context.theme.identity)) { _, footer in footer }
            let meta: [String: Value] = [
                "width": .double(Double(width)),
                "header": .bool(title != nil),
                "border": .bool(presentation.colors.parent.isMonochrome),
                "modalBackground": background,
            ]
            guard let modal = LoomScreens.make(.bundled(id: "stars.gifting.confirm", bundle: .module), environment: environment, account: context, title: title, state: state, layers: layers, images: images, hostTextRegistry: captions, meta: meta, onResult: { result in
                if result == .bool(true) { call.send(event, []) }
            }) as? LoomModalController else { return }
            modal.onAppear = { controller in
                let presentation = theme
                let background = backgroundToken(presentation)
                if let view = controller.screen.loomView {
                    view.performPresentationUpdate {
                        let footer = giftingConfirmationFooter(confirm: button, cancel: cancel, presentation: presentation, registry: captions, paletteIdentity: view.theme.identity)
                        controller.screen.set("ink", .string(GiftCardsLoom.hex(presentation.colors.darkGrayText)))
                        controller.screen.set("background", background)
                        for (key, value) in footer {
                            controller.screen.set(key, value)
                        }
                        view.updateNow()
                    }
                }
                if controller.meta["modalBackground"] != background {
                    controller.meta["modalBackground"] = background
                    controller.modal?.updateLocalizationAndTheme(theme: presentation)
                }
            }
            showModal(with: modal, for: window(call), animationType: .scaleCenter)
        }

        func transfer(_ id: String) {
            dispatchPrecondition(condition: .onQueue(.main))
            let window = context.window
            guard let ownedGiftsContext, !disallowed.contains(.unique), let gift = collectibles[id], let unique = gift.gift.unique else {
                presentStarGiftTransferFailure(.generic, window: window)
                return
            }
            let reference = gift.reference ?? .peer(peerId: context.peerId, id: unique.id)
            let signal = ownedGiftsContext.transferStarGift(prepaid: gift.transferStars == nil, reference: reference, peerId: peerId)
            _ = starGiftTransferOutcome(signal).startStandalone(next: { outcome in
                switch outcome {
                case .transferred:
                    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 1.5).start()
                case .failed(let error):
                    presentStarGiftTransferFailure(error, window: window)
                }
            })
        }
    }
}
