import Cocoa
import Foundation
import TGUIKit
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import InlineStickers
import TelegramUtils
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import TelegramMedia
import LocalAnimations
import CurrencyFormat
import SceneEffects
import DateUtils
import FoundationUtils
import InlineStickerLayer
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

public enum StarTransactionLoomLibrary {
    public struct Configuration {
        public let libraries: LoomLibraries
        public let media: LoomNativeControlFactory
        public let layers: LoomHostedLayerFactory
        public let images: LoomImageSource
        public let hostTextRegistry: LoomHostText
        public let meta: [String: Value]
    }

    public static func make(
        context: any AccountContextProtocol,
        fromPeerId: PeerId,
        peer: EnginePeer?,
        transaction: StarsContext.State.Transaction,
        purpose: Star_TransactionPurpose = .payment,
        reference: StarGiftReference? = nil,
        profileContext: ProfileGiftsContext? = nil,
        currency: CurrencyAmount.Currency = .stars,
        transactionUpdates: Signal<StarsContext.State.Transaction, NoError>? = nil,
        giftMenuItems: (() -> [ContextMenuItem])? = nil,
        showAnimatedScene: Bool = true
    ) -> Configuration {
        let session = Session(
            context: context,
            fromPeerId: fromPeerId,
            peer: peer,
            transaction: transaction,
            purpose: purpose,
            reference: reference,
            profileContext: profileContext,
            currency: currency,
            transactionUpdates: transactionUpdates,
            showAnimatedScene: showAnimatedScene
        )
        session.profileGiftMenu = giftMenuItems
        let libraries = LoomLibraries([LoomTelegramLibraries.starTransaction])
        libraries.implementAction("starTransaction.openGiftMenu") { _, call in
            session.openGiftMenu(call: call)
        }
        libraries.implementSource("starTransaction.details") { _, _, update in
            session.start(update: update)
        }
        libraries.implement("starTransaction.layoutTable") { args in
            session.layoutTable(args.first?.asList ?? [])
        }
        libraries.implement("starTransaction.descriptionText") { args in
            guard args.count == 4 else { return .null }
            return Session.descriptionText(args[0].text, name: args[1].text, mode: args[2].text, suffix: args[3].asString)
        }
        libraries.implement("starTransaction.groupedNumber") { args in
            args.first?.asInt.map { .string($0.formattedWithSeparator) } ?? .null
        }
        libraries.implement("starTransaction.speechPart") { args in
            .string((args.first?.text ?? "").trimmingCharacters(in: .whitespaces))
        }
        libraries.implement("starTransaction.convertQuote") { _ in
            session.convertQuote()
        }
        libraries.implementAction("starTransaction.copy") { args, _ in
            if let text = args.first?.asString, !text.isEmpty {
                copyToClipboard(text)
            }
        }
        libraries.implementAction("starTransaction.openLink") { args, call in
            guard let url = args.first?.asString, !url.isEmpty else { return }
            session.openLink(url, call: call)
        }
        libraries.implementAction("starTransaction.previewMedia") { _, call in
            session.previewMedia(call: call)
        }
        libraries.implementAction("starTransaction.openApps") { _, call in
            session.openApps(call: call)
        }
        libraries.implementAction("starTransaction.openStars") { _, call in
            session.openStars(call: call)
        }
        libraries.implementAction("starTransaction.convertToStars") { _, call in
            session.convertToStars(call: call)
        }
        libraries.implementAction("starTransaction.toggleProfileVisibility") { _, _ in
            session.toggleProfileVisibility()
        }
        libraries.implementAction("starTransaction.sendGift") { args, call in
            guard let raw = args.first?.asString, let rawId = Int64(raw) else { return }
            session.sendGift(peerId: PeerId(rawId), call: call)
        }
        libraries.implementAction("starTransaction.openAffiliate") { _, _ in
            session.openAffiliate()
        }
        libraries.implementAction("starTransaction.upgrade") { args, call in
            guard let event = args.first?.asString else { return }
            session.upgrade(event: event, call: call)
        }
        libraries.implementAction("starTransaction.giftUpgrade") { args, call in
            guard args.count >= 2, let event = args[0].asString, let hash = args[1].asString, !hash.isEmpty else { return }
            session.giftUpgrade(event: event, hash: hash, call: call)
        }
        libraries.implementAction("starTransaction.transferUnique") { args, call in
            guard let event = args.first?.asString else { return }
            session.transferUnique(event: event, call: call)
        }
        libraries.implementAction("starTransaction.shareNft") { _, call in
            session.shareNft(call: call)
        }
        libraries.implementAction("starTransaction.changeFee") { _, _ in
            session.changeFee()
        }
        libraries.implementAction("starTransaction.deleteGift") { _, _ in
            session.deleteGift()
        }
        libraries.implementAction("starTransaction.openAuthorMenu") { args, call in
            guard let event = args.first?.asString else { return }
            session.openAuthorMenu(event: event, call: call)
        }

        let media: LoomNativeControlFactory = { [weak session] element, _ in
            guard element.kind == .media, element.style.image == "starTx:scene", session != nil else { return nil }
            return StarsSceneView.hiddenStar(size: element.frame.size)
        }

        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let session else { return nil }
            switch element.style.image {
            case "starTx:giftSticker":
                guard let file = session.currentGiftFile else { return nil }
                return GiftStickerHost(account: session.context.account, file: file, playPolicy: .onceEnd)
            default:
                return nil
            }
        }

        let fallback = (context as? LoomUIContextProviding)?.loomImages
        let images = UniqueGiftLoomImages(context: context, fallback: StarTransactionImages(session: session, account: context.account, fallback: fallback))
        session.backdropImages = images

        let analytics: String
        switch purpose {
        case .starGift:
            analytics = AnalyticsScreen.giftsGift.rawValue
        case .unavailableGift:
            analytics = AnalyticsScreen.giftsSoldOut.rawValue
        default:
            analytics = AnalyticsScreen.starsTransaction.rawValue
        }

        return Configuration(
            libraries: libraries,
            media: media,
            layers: layers,
            images: images,
            hostTextRegistry: session.rightTextStore.registry,
            meta: ["analytics": .string(analytics)]
        )
    }

    private struct State: Equatable {
        var transaction: StarsContext.State.Transaction
        var currency: CurrencyAmount.Currency
        var purpose: Star_TransactionPurpose
        var peer: EnginePeer?
        var paidPeer: EnginePeer?
        var starrefPeer: EnginePeer?
        var ownerPeer: EnginePeer?
        var author: EnginePeer?
    }

    private struct TableRowModel {
        let specification: LoomRecord
        let id: String
        let leftText: String?
        let rightText: NSAttributedString
        let rightSpans: Value
        let rightLines: Int
        let icon: String
        let badgeText: String
        let badgeColor: NSColor?

        var leftTextID: String { "left/" + id }
        var badgeTextID: String { "badge/" + id }

        func leftLayout(width: CGFloat) -> LoomHostTextLayout? {
            guard let leftText else { return nil }
            let text = NSAttributedString.initialize(string: leftText, color: theme.colors.text, font: .normal(.text))
            return TextSystem.shapeAttributedText(text, maxWidth: width / 1.5 - 40, alignment: .natural)
        }

        static let badgeWrapGap: CGFloat = 5
        static let badgeInlineExtra: CGFloat = 16
        static let badgeVerticalPadding: CGFloat = 4

        func badgeLayout(width: CGFloat) -> LoomHostTextLayout? {
            guard !badgeText.isEmpty else { return nil }
            let text = NSAttributedString.initialize(string: badgeText, color: badgeColor ?? theme.colors.accent, font: .normal(.small))
            return TextSystem.shapeAttributedText(text, maxWidth: max(1, width), alignment: .natural)
        }

        func rightColumnWidth(rightWidth: CGFloat, basicWidth: CGFloat, hasLeft: Bool) -> CGFloat {
            (hasLeft ? rightWidth : basicWidth) - 20 - (icon.isEmpty ? 0 : 25)
        }

        func isBadgeWrapped(rightWidth: CGFloat, basicWidth: CGFloat, hasLeft: Bool, badgeWidth: CGFloat) -> Bool {
            guard !badgeText.isEmpty else { return false }
            let column = rightColumnWidth(rightWidth: rightWidth, basicWidth: basicWidth, hasLeft: hasLeft)
            let rightNaturalWidth = rightShape(width: 10000).shape.size.width
            return rightNaturalWidth + badgeWidth + Self.badgeInlineExtra > column
        }

        func measurementWidth(rightWidth: CGFloat, basicWidth: CGFloat, hasLeft: Bool, badgeWidth: CGFloat, badgeWrapped: Bool) -> CGFloat {
            var additional: CGFloat = badgeText.isEmpty || badgeWrapped ? 0 : badgeWidth + Self.badgeInlineExtra
            if !icon.isEmpty {
                additional += 25
            }
            return hasLeft ? rightWidth - 20 - additional : basicWidth - additional - 20
        }

        func rightLayout(width: CGFloat) -> (height: CGFloat, layout: LoomHostTextLayout?, codeHeaders: [Value]) {
            let (text, shape, quoteData) = rightShape(width: width)
            guard !shape.lines.isEmpty else { return (shape.size.height, nil, []) }
            let spans = LoomSpans.parse(rightSpans)
            guard spans.string.utf16.elementsEqual(rightText.string.utf16) else {
                return (shape.size.height, nil, [])
            }
            let rightParagraph = StarTransactionRightParagraph(
                original: rightText, text: text, shape: shape, quoteData: quoteData, links: spans.links
            )
            return (shape.size.height, rightParagraph.layout, rightParagraph.codeHeaders)
        }

        private func rightShape(width: CGFloat) -> (text: NSAttributedString, shape: TextSystem.AttributedParagraphShape, quoteData: [TextViewBlockQuoteData]) {
            let range = NSRange(location: 0, length: rightText.length)
            var shapedText: NSMutableAttributedString?
            var blocks: [TextSystem.AttributedParagraphBlock] = []
            var quoteData: [TextViewBlockQuoteData] = []
            rightText.enumerateAttributes(in: range) { attributes, run, _ in
                let embedded = attributes[TextInputAttributes.embedded] as? AnyHashable
                let hasStrikethrough = attributes[.strikethroughStyle] != nil
                if embedded != nil || hasStrikethrough {
                    let shaped = shapedText ?? NSMutableAttributedString(attributedString: rightText)
                    if embedded != nil {
                        shaped.addAttribute(.foregroundColor, value: NSColor.clear, range: run)
                    }
                    if hasStrikethrough {
                        shaped.removeAttribute(.strikethroughStyle, range: run)
                    }
                    shapedText = shaped
                }
            }
            rightText.enumerateAttribute(TextInputAttributes.quote, in: range) { value, blockRange, _ in
                guard let quote = value as? TextViewBlockQuoteData else { return }
                quoteData.append(quote)
                let header = quote.header.map { CGSize(width: $0.0.size.width, height: 20) } ?? .zero
                blocks.append(.init(range: blockRange, padding: quote.space, trailingInset: 20, headerSize: header))
            }
            let text = shapedText ?? rightText
            let shape = TextSystem.shapeAttributedParagraph(
                text,
                width: width,
                lineLimit: rightLines == 0 ? nil : rightLines,
                blocks: blocks,
                defaultFont: .normal(.text)
            )
            return (text, shape, quoteData)
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let fromPeerId: PeerId
        let initialPeer: EnginePeer?
        let purpose: Star_TransactionPurpose
        let reference: StarGiftReference?
        weak var profileContext: ProfileGiftsContext?
        let currency: CurrencyAmount.Currency
        let transactionUpdates: Signal<StarsContext.State.Transaction, NoError>?
        let showAnimatedScene: Bool

        var profileGiftMenu: (() -> [ContextMenuItem])?
        private var updateSnapshot: (() -> Void)?
        var revision = 0
        var state: State
        var starsState: StarsContext.State?
        var peers: [PeerId: Peer] = [:]
        let mediaImages = LoomMediaImages()
        let rightTextStore = StarTransactionRightTextStore()
        var currentGiftFile: TelegramMediaFile?
        var currentUniqueContent: UniqueGiftBackgroundContent?
        weak var backdropImages: UniqueGiftLoomImages?
        static let backdropStyle: UniqueGiftBackgroundStyle = .header(patternCenterY: 91)

        init(
            context: any AccountContextProtocol,
            fromPeerId: PeerId,
            peer: EnginePeer?,
            transaction: StarsContext.State.Transaction,
            purpose: Star_TransactionPurpose,
            reference: StarGiftReference?,
            profileContext: ProfileGiftsContext?,
            currency: CurrencyAmount.Currency,
            transactionUpdates: Signal<StarsContext.State.Transaction, NoError>?,
            showAnimatedScene: Bool
        ) {
            self.context = context
            self.fromPeerId = fromPeerId
            self.initialPeer = peer
            self.purpose = purpose
            self.reference = reference
            self.profileContext = profileContext
            self.currency = currency
            self.transactionUpdates = transactionUpdates
            self.showAnimatedScene = showAnimatedScene

            var ownerPeer: EnginePeer?
            if case let .unique(gift) = transaction.starGift, case .peerId = gift.owner {
                ownerPeer = nil
            } else if case let .peer(enginePeer) = transaction.peer {
                ownerPeer = enginePeer
            }

            self.state = State(
                transaction: transaction,
                currency: currency,
                purpose: purpose,
                peer: peer,
                paidPeer: nil,
                starrefPeer: nil,
                ownerPeer: ownerPeer,
                author: nil
            )
            syncDynamicAssets()
        }

        private func window(for call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }

        private func screen(for call: LoomCall) -> LoomScreenController? {
            (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
        }

        func start(update: @escaping (Value) -> Void) -> () -> Void {
            let disposable = DisposableSet()
            var lastState = state
            update(snapshotValue())
            updateSnapshot = { [weak self] in
                guard let self else { return }
                update(self.snapshotValue())
            }
            if canConvertGift {
                let remaining = conversionDeadline - Int64(context.timestamp)
                disposable.add((Signal<Void, NoError>.single(()) |> delay(Double(max(0, remaining)), queue: .mainQueue())).start(next: { [weak self] in
                    self?.updateSnapshot?()
                }))
            }

            var lastAppearance = appAppearance
            disposable.add((appearanceSignal |> deliverOnMainQueue).startStrict(next: { [weak self] appearance in
                guard appearance != lastAppearance, let self else { return }
                lastAppearance = appearance
                update(self.snapshotValue())
            }))

            let apply: ((inout State) -> Void) -> Void = { [weak self] mutate in
                guard let self else { return }
                var next = self.state
                mutate(&next)
                guard next != lastState else { return }
                lastState = next
                self.state = next
                self.syncDynamicAssets()
                update(self.snapshotValue())
            }

            let transaction = state.transaction

            if let paidMessageId = transaction.paidMessageId {
                disposable.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: paidMessageId.peerId)) |> deliverOnMainQueue).start(next: { peer in
                    apply { $0.paidPeer = peer }
                }))
            }

            if case let .unique(gift) = transaction.starGift, case let .peerId(peerId) = gift.owner {
                disposable.add((combineLatest(
                    context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
                    context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: fromPeerId))
                ) |> deliverOnMainQueue).start(next: { peer, ownerPeer in
                    apply {
                        $0.peer = peer
                        $0.ownerPeer = ownerPeer
                    }
                }))
            }

            if let starrefPeerId = transaction.starrefPeerId {
                disposable.add((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: starrefPeerId)) |> deliverOnMainQueue).start(next: { peer in
                    apply { $0.starrefPeer = peer }
                }))
            }

            let authorPeer: Signal<EnginePeer?, NoError>
            if let authorId = transaction.starGift?.releasedBy {
                authorPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: authorId))
            } else {
                authorPeer = .single(nil)
            }

            disposable.add((combineLatest(context.starsContext.state, authorPeer) |> deliverOnMainQueue).startStrict(next: { [weak self] starsState, author in
                self?.starsState = starsState
                apply { $0.author = author }
            }))

            if let transactionUpdates {
                disposable.add((transactionUpdates |> deliverOnMainQueue).start(next: { updated in
                    apply { $0.transaction = updated }
                }))
            }

            return { [weak self] in
                self?.updateSnapshot = nil
                disposable.dispose()
            }
        }

        private func syncDynamicAssets() {
            var nextPeers: [PeerId: Peer] = [:]
            for enginePeer in [state.peer, state.paidPeer, state.starrefPeer, state.ownerPeer, state.author].compactMap({ $0 }) {
                nextPeers[enginePeer.id] = enginePeer._asPeer()
            }
            if case let .peer(enginePeer) = state.transaction.peer {
                nextPeers[enginePeer.id] = enginePeer._asPeer()
            }
            peers = nextPeers

            let tx = state.transaction
            if case let .unique(unique) = tx.starGift {
                currentUniqueContent = UniqueGiftBackgroundContent(gift: unique)
            } else {
                currentUniqueContent = nil
            }
            currentGiftFile = giftFile(for: state)

            let account = context.account
            var items: [String: LoomMediaImages.Item] = [:]
            if let media = tx.media.first, let messageId = tx.paidMessageId {
                let txRef = StarsTransactionReference(peerId: messageId.peerId, ton: tx.count.currency == .ton, id: tx.id, isRefund: tx.flags.contains(.isRefund))
                if let image = media as? TelegramMediaImage {
                    let dims = image.representationForDisplayAtSize(PixelDimensions(NSMakeSize(80, 80)))?.dimensions.size ?? NSMakeSize(80, 80)
                    items["paid"] = LoomMediaImages.Item(media: image, dimensions: dims) { scale in
                        chatMessagePhoto(account: account, imageReference: ImageMediaReference.starsTransaction(transaction: txRef, media: image), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                    }
                } else if let file = media as? TelegramMediaFile {
                    let dims = file.dimensions?.size ?? NSMakeSize(80, 80)
                    items["paid"] = LoomMediaImages.Item(media: file, dimensions: dims) { scale in
                        chatMessageVideo(account: account, fileReference: .starsTransaction(transaction: txRef, media: file), scale: scale)
                    }
                }
            } else if let photo = tx.photo {
                _ = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: photo.resource)).start()
                let dims = photo.dimensions?.size ?? NSMakeSize(80, 80)
                items["webPhoto"] = LoomMediaImages.Item(media: photo, dimensions: dims) { scale in
                    chatMessageWebFilePhoto(account: account, photo: photo, scale: scale)
                }
            }
            if !items.isEmpty {
                mediaImages.update(items)
            }
        }

        private func giftFile(for state: State) -> TelegramMediaFile {
            switch state.purpose {
            case let .starGift(gift, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                switch gift {
                case let .generic(gift):
                    return gift.file
                case let .unique(gift):
                    return gift.file ?? LocalAnimatedSticker.bestForStarsGift(abs(state.transaction.count.amount.value)).file
                }
            case .unavailableGift:
                return state.transaction.starGift?.generic?.file ?? LocalAnimatedSticker.bestForStarsGift(abs(state.transaction.count.amount.value)).file
            case .tonGift:
                return LocalAnimatedSticker.bestForTonGift(abs(state.transaction.count.amount.value)).file
            default:
                if state.currency == .ton {
                    return LocalAnimatedSticker.bestForTonGift(abs(state.transaction.count.amount.value)).file
                }
                return state.transaction.starGift?.generic?.file ?? state.transaction.starGift?.unique?.file ?? LocalAnimatedSticker.bestForStarsGift(abs(state.transaction.count.amount.value)).file
            }
        }

        private var conversionPeriod: Int32 {
            context.appConfiguration.getGeneralValue("stargifts_convert_period_max", orElse: 90 * 24 * 60 * 60)
        }

        private var conversionDeadline: Int64 {
            starGiftConversionDeadline(date: state.transaction.date, period: conversionPeriod)
        }

        private var canManageGift: Bool {
            guard let reference, case let .starGift(gift, _, _, _, _, _, converted, fromProfile, upgraded, _, _, _, _, _, _, _, _, _, _, _, refunded, _, _, _) = purpose,
                  gift.generic != nil, !upgraded, !refunded, !converted || fromProfile,
                  case let .peer(owner) = state.transaction.peer else { return false }
            if case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                return owner.id == peerId && owner._asPeer().groupAccess.canManageGifts
            }
            return owner.id == context.peerId
        }

        private var canConvertGift: Bool {
            guard canManageGift,
                  case let .starGift(_, amount, _, _, _, _, converted, _, upgraded, _, _, _, _, _, _, _, _, _, _, _, refunded, _, _, _) = purpose else { return false }
            return starGiftCanConvert(date: state.transaction.date, period: conversionPeriod, timestamp: context.timestamp, amount: amount, converted: converted, upgraded: upgraded, refunded: refunded)
        }

        func openGiftMenu(call: LoomCall) {
            guard canManageGift, let view = call.origin as? LoomView,
                  case let .starGift(gift, _, _, _, _, savedToProfile, converted, fromProfile, upgraded, _, _, _, _, _, _, _, _, _, _, _, refunded, _, _, _) = purpose,
                  case let .peer(owner) = state.transaction.peer else { return }
            let canDelete = starGiftCanDelete(gift: gift, reference: reference, owner: owner, accountPeerId: context.peerId, converted: converted, fromProfile: fromProfile, upgraded: upgraded, refunded: refunded)
            let delete: (() -> Void)? = canDelete ? { call.send("actionPicked", [.string("deleteGift")]) } : nil
            if let profileGiftMenu {
                var items = profileGiftMenu()
                guard !items.isEmpty else { return }
                prepareStarGiftDetailMenu(items, perform: { [weak self] action in
                    guard let self else { return }
                    let analyticsContext = Analytics.shared.captureContext(engine: self.context.engine, peerId: self.context.peerId, inherited: self.screen(for: call)?.analyticsContext ?? Analytics.shared.unresolvedContext())
                    let presentation = analyticsContext.beginPresentation()
                    defer { withExtendedLifetime(presentation) {} }
                    call.send("closedAfterAction", [])
                    action()
                })
                if let delete {
                    items.append(ContextSeparatorItem())
                    items.append(ContextMenuItem(L.gift.viewContextDelete, handler: delete, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                }
                view.showMenu(items)
            } else {
                view.showMenu(genericGiftMenuItems(collections: nil, savedToProfile: savedToProfile, toggleVisibility: {
                    call.send("toggleProfile", [])
                }, delete: delete))
            }
        }

        func convertQuote() -> Value {
            guard canConvertGift, case let .peer(owner) = state.transaction.peer,
                  case let .starGift(_, convertStars, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _) = purpose,
                  let convertStars else {
                return .null
            }
            let periodMax = conversionDeadline
            let dateFormatter = makeNewDateFormatter()
            dateFormatter.dateStyle = .medium
            dateFormatter.timeStyle = .none
            let until = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(periodMax)))
            return .record([
                "deadline": .int(Int(periodMax)),
                "now": .int(Int(context.timestamp)),
                "peerTitle": .string((initialPeer ?? owner)._asPeer().displayTitle),
                "stars": .int(Int(convertStars)),
                "until": .string(until),
            ])
        }

        func openLink(_ url: String, call: LoomCall) {
            let win = window(for: call)
            let context = self.context
            AppActions.perform(.starsOpenLink, context, (url, { _, _, messageId, _ in
                if let messageId {
                    let signal = context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: false)) |> filter {
                        switch $0 {
                        case .progress:
                            return false
                        default:
                            return true
                        }
                    } |> take(1)
                    _ = showModalProgress(signal: signal, for: win).startStandalone(next: { result in
                        switch result {
                        case let .result(messages):
                            if messages.first != nil {
                                AppActions.perform(.starsOpenChatAt, context, messageId)
                                closeAllModals()
                            } else {
                                showModalText(for: win, text: L.chat.openMessageNotExist)
                            }
                        default:
                            break
                        }
                    })
                }
            }))
        }

        func previewMedia(call: LoomCall) {
            let medias = state.transaction.media
            let amount = state.transaction.count.amount
            guard !medias.isEmpty, let peer = state.peer?._asPeer() else { return }
            let message = Message(TelegramMediaPaidContent(amount: amount.value, extendedMedia: medias.map { .full(media: $0) }), stableId: 0, messageId: .init(peerId: peer.id, namespace: 0, id: 0))
            let supplyment = screen(for: call)?.interactionContent { _ in "mediaPreview" }
            AppActions.perform(.starsShowGalleryMedia, context, (medias, message, supplyment))
        }

        func openApps(call: LoomCall) {
            let win = window(for: call)
            if let modal = LoomScreens.modal("stars.app_examples", context: context) {
                showModal(with: modal, for: win)
            }
        }

        func openStars(call: LoomCall) {
            if let promo = StarUsePromoController(context: context) {
                showModal(with: promo, for: window(for: call))
            }
        }

        func convertToStars(call: LoomCall) {
            guard let reference, canConvertGift else {
                updateSnapshot?()
                return
            }
            if let profileContext {
                profileContext.convertStarGift(reference: reference)
            } else {
                _ = context.engine.payments.convertStarGift(reference: reference).start()
            }
            PlayConfetti(for: window(for: call), stars: true)
            call.send("convertedToStars", [])
        }

        func toggleProfileVisibility() {
            guard let reference, case let .starGift(_, _, _, _, _, savedToProfile, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _) = purpose else { return }
            if let profileContext {
                profileContext.updateStarGiftAddedToProfile(reference: reference, added: !savedToProfile)
            } else {
                _ = context.engine.payments.updateStarGiftAddedToProfile(reference: reference, added: !savedToProfile).startStandalone()
            }
        }

        func sendGift(peerId: PeerId, call: LoomCall) {
            if let gifting = GiftingController(context: context, peerId: peerId, isBirthday: false) {
                showModal(with: gifting, for: window(for: call))
            }
        }

        func openAffiliate() {
            AppActions.perform(.starsOpenAffiliatePeer, context, (fromPeerId, false))
        }

        func upgrade(event: String, call: LoomCall) {
            let tx = state.transaction
            guard let gift = tx.starGift, let id = gift.generic?.id, let peer = initialPeer, let reference else { return }
            let win = window(for: call)
            let context = self.context
            let purpose = self.purpose
            let profileContext = self.profileContext
            _ = showModalProgress(signal: context.engine.payments.starGiftUpgradePreview(giftId: id), for: win).startStandalone(next: { attributes in
                call.send(event, [])
                if let attributes, let controller = StarGift_Nft_Controller(context: context, gift: gift, source: .upgrade(peer, attributes, reference), transaction: tx, purpose: purpose, giftsContext: profileContext) {
                    showModal(with: controller, for: win)
                }
            })
        }

        func giftUpgrade(event: String, hash: String, call: LoomCall) {
            let tx = state.transaction
            guard let gift = tx.starGift, let id = gift.generic?.id, case let .peer(peer) = tx.peer else { return }
            let win = window(for: call)
            let context = self.context
            let profileContext = self.profileContext
            _ = showModalProgress(signal: context.engine.payments.starGiftUpgradePreview(giftId: id), for: win).startStandalone(next: { attributes in
                call.send(event, [])
                if let attributes, let controller = StarGift_Nft_Controller(context: context, gift: gift, source: .giftUpgrade(peer, attributes, prepaidUpgradeHash: hash), transaction: tx, giftsContext: profileContext) {
                    showModal(with: controller, for: win)
                }
            })
        }

        func transferUnique(event: String, call: LoomCall) {
            guard case let .unique(gift) = state.transaction.starGift,
                  let reference,
                  case let .starGift(_, _, _, _, _, _, _, _, _, _, transferStars, canExportDate, _, _, _, _, _, _, _, _, _, _, _, _) = purpose else {
                return
            }
            let win = window(for: call)
            let inherited = screen(for: call)?.analyticsContext ?? Analytics.shared.unresolvedContext()
            let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
            let presentation = analyticsContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }

            let starsState = self.starsState
            let context = self.context
            if let controller = giftTransferController(
                context: context,
                window: win,
                analyticsContext: analyticsContext,
                gift: gift,
                reference: reference,
                giftsContext: profileContext ?? ProfileGiftsContext(account: context.account, peerId: context.peerId),
                canExportDate: canExportDate,
                transferStars: transferStars,
                transfer: { peer, dismiss in
                    let transferContext = analyticsContext.restricting(peerId: peer.id)
                    let presentation = transferContext.beginPresentation()
                    defer { withExtendedLifetime(presentation) {} }
                    if let convertStars = transferStars, let starsState, starsState.balance.value < convertStars {
                        AppActions.perform(.featureShowStarsPurchase, context, (win, .stars, nil, convertStars, transferContext))
                        return
                    }
                    dismiss()
                    _ = transferContext.preservingPresentation(starGiftTransferOutcome(context.engine.payments.transferStarGift(prepaid: true, reference: reference, peerId: peer.id))).startStandalone(next: { outcome in
                        switch outcome {
                        case .transferred:
                            _ = transferContext.preservingPresentation(showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.5)).start()
                        case let .failed(error):
                            presentStarGiftTransferFailure(error, window: context.window)
                        }
                    })
                    call.send(event, [])
                }
            ) {
                showModal(with: controller, for: win)
            }
        }

        func shareNft(call: LoomCall) {
            guard case let .unique(gift) = state.transaction.starGift else { return }
            AppActions.perform(.starsShareLink, context, (gift.link(context), window(for: call)))
        }

        func changeFee() {
            let context = self.context
            let privacySignal = context.privacy |> take(1) |> deliverOnMainQueue
            _ = (privacySignal |> deliverOnMainQueue).startStandalone(next: { info in
                if let info {
                    let updated: (SelectivePrivacySettings, GlobalPrivacySettings) -> Void = { noPaidMessages, globalSettings in
                        context.updateMessagesPrivacy(noPaidMessages: noPaidMessages, globalSettings: globalSettings)
                    }
                    LoomScreens.open("settings.privacy.messages", context: context, native: [
                        "noPaidMessages": info.noPaidMessages,
                        "globalSettings": info.globalSettings,
                        "updated": updated,
                    ], presentation: .push)
                }
            })
        }

        func deleteGift() {
            guard let reference else { return }
            if let profileContext {
                profileContext.deleteStarGift(reference: reference)
            } else {
                _ = context.engine.payments.deleteStarGift(reference: reference).startStandalone()
            }
        }

        func openAuthorMenu(event: String, call: LoomCall) {
            guard let author = state.author?._asPeer(), let view = call.origin as? LoomView else { return }
            let context = self.context
            let data = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.Peer(id: author.id),
                TelegramEngine.EngineData.Item.Peer.AboutText(id: author.id)
            ) |> take(1) |> deliverOnMainQueue

            _ = data.start(next: { [weak view] data in
                guard let peer = data.0, let view else { return }
                var items: [ContextMenuItem] = []
                if let avatarItem = AppActions.perform(.starsMakeAvatarMenuItem, context, peer._asPeer()) ?? nil {
                    items.append(avatarItem)
                }
                let peerIdText = String(peer.id.toInt64())
                items.append(ContextMenuItem(peer._asPeer().displayTitle, handler: {
                    call.send(event, [.string(peerIdText)])
                }, itemImage: MenuAnimation.menu_open_profile.value))
                if let username = peer.addressName {
                    items.append(ContextMenuItem("\(username)", handler: {
                        call.send(event, [.string(peerIdText)])
                    }, itemImage: MenuAnimation.menu_atsign.value))
                }
                if case let .known(about) = data.1, let about, !about.isEmpty {
                    items.append(ContextMenuItem(about, handler: {
                        call.send(event, [.string(peerIdText)])
                    }, itemImage: MenuAnimation.menu_bio.value, removeTail: false, overrideWidth: 200))
                }
                view.showMenu(items)
            })
        }

        func snapshotValue() -> Value {
            let tx = state.transaction
            let peerKind: String
            var transactionPeer: EnginePeer?
            switch tx.peer {
            case let .peer(peer):
                peerKind = "peer"
                transactionPeer = peer
            case .appStore: peerKind = "appStore"
            case .fragment: peerKind = "fragment"
            case .playMarket: peerKind = "playMarket"
            case .premiumBot: peerKind = "premiumBot"
            case .ads: peerKind = "ads"
            case .unsupported: peerKind = "unsupported"
            case .apiLimitExtension: peerKind = "apiLimitExtension"
            }

            var giftDetails: Value = .null
            let purposeKind: String
            switch state.purpose {
            case .payment: purposeKind = "payment"
            case .gift: purposeKind = "gift"
            case .tonGift: purposeKind = "tonGift"
            case .unavailableGift: purposeKind = "unavailableGift"
            case let .starGift(gift, convertStars, text, _, hidden, saved, converted, fromProfile, upgraded, hash, _, _, _, sender, _, _, _, _, canUpgrade, number, refunded, _, _, upgradeStars):
                purposeKind = "starGift"
                giftDetails = .record([
                    "title": .string(gift.title),
                    "number": number.map { .int(Int($0)) } ?? .null,
                    "convertStars": convertStars.map { .int(Int($0)) } ?? .null,
                    "text": text.map(Value.string) ?? .null,
                    "hidden": .bool(hidden), "saved": .bool(saved), "converted": .bool(converted),
                    "fromProfile": .bool(fromProfile), "upgraded": .bool(upgraded), "refunded": .bool(refunded),
                    "hash": hash.map(Value.string) ?? .null, "hasSender": .bool(sender != nil),
                    "canUpgrade": .bool(canUpgrade), "upgradeStars": upgradeStars.map { .int(Int($0)) } ?? .null,
                    "generic": Self.genericGiftValue(gift), "unique": gift.unique.map(Self.uniqueDetails) ?? .null,
                ])
            }

            let unique = tx.starGift?.unique
            var uniqueOwner: Value = .null
            if let unique, case let .peerId(ownerId) = unique.owner {
                uniqueOwner = .string(String(ownerId.toInt64()))
            }
            var referenceChannel: Value = .null
            if case let .peer(id, _) = reference, id.namespace == Namespaces.Peer.CloudChannel {
                referenceChannel = .string(String(id.toInt64()))
            }
            let isTon = tx.count.currency == .ton
            let amount = isTon ? abs(tx.count.amount.totalValue) / 1_000_000_000 : tx.count.amount.totalValue
            let formattedTon: Value
            if isTon {
                formattedTon = .string(tx.count.amount.string(.ton))
            } else if state.purpose == .tonGift, unique == nil {
                formattedTon = .string(formatCurrencyAmount(Int64(amount), currency: TON).prettyCurrencyNumberUsd)
            } else {
                formattedTon = .null
            }
            revision += 1
            var model: [String: Value] = [
                "revision": .int(revision), "purpose": .string(purposeKind), "gift": giftDetails,
                "accountId": .string(String(context.peerId.toInt64())), "serviceId": .string(String(servicePeerId.toInt64())),
                "urlPrefix": .string(context.meUrlDisplayPrefix), "peerKind": .string(peerKind),
                "transactionPeer": Self.peerValue(transactionPeer), "peer": Self.peerValue(state.peer),
                "starrefPeer": Self.peerValue(state.starrefPeer), "paidPeer": Self.peerValue(state.paidPeer),
                "ownerPeer": Self.peerValue(state.ownerPeer), "author": Self.peerValue(state.author),
                "hasReference": .bool(reference != nil), "referenceChannel": referenceChannel,
                "canManageGift": .bool(canManageGift), "canConvertGift": .bool(canConvertGift),
                "flagGift": .bool(tx.flags.contains(.isGift)), "refund": .bool(tx.flags.contains(.isRefund)),
                "reaction": .bool(tx.flags.contains(.isReaction)), "resale": .bool(tx.flags.contains(.isStarGiftResale)),
                "auction": .bool(tx.flags.contains(.isStarGiftAuctionBid)),
                "pending": .bool(tx.flags.contains(.isPending)), "failed": .bool(tx.flags.contains(.isFailed)),
                "hasStarGift": .bool(tx.starGift != nil), "stock": tx.starGift.map(Self.genericGiftValue) ?? .null,
            ]
            model["uniqueTitle"] = unique.map { .string($0.title) } ?? .null
            model["uniqueNumber"] = unique.map { .int(Int($0.number)) } ?? .null
            model["uniqueOwner"] = uniqueOwner
            model["linkPrefix"] = .string(context.meUrlPrefix)
            model["backdrop"] = .string(currentUniqueContent.flatMap { backdropImages?.backdrop($0, style: Self.backdropStyle) } ?? "")
            model["showAnimatedScene"] = .bool(showAnimatedScene)
            model["currencyTon"] = .bool(state.currency == .ton)
            model["isTon"] = .bool(isTon)
            model["value"] = .int(Int(tx.count.amount.value))
            model["total"] = .double(tx.count.amount.totalValue)
            model["amountText"] = .string(String(amount))
            model["formattedTon"] = formattedTon
            model["nanos"] = .int(Int(tx.count.amount.nanos))
            model["txId"] = .string(tx.id)
            model["idTarget"] = .string(String(decoding: tx.id.utf16.prefix(16_384), as: UTF16.self))
            model["url"] = tx.transactionUrl.map(Value.string) ?? .null
            model["urlTarget"] = tx.transactionUrl.map { .string(String(decoding: $0.utf16.prefix(16_384), as: UTF16.self)) } ?? .null
            model["date"] = .string(stringForFullDate(timestamp: tx.date))
            model["title"] = tx.title.map(Value.string) ?? .null
            model["description"] = tx.description.map(Value.string) ?? .null
            model["subscription"] = tx.subscriptionPeriod.map { .int(Int($0)) } ?? .null
            model["commission"] = tx.starrefCommissionPermille.map { .int(Int($0)) } ?? .null
            model["hasStarrefId"] = .bool(tx.starrefPeerId != nil)
            model["giveawayId"] = tx.giveawayMessageId.map { .int(Int($0.id)) } ?? .null
            model["messageId"] = tx.paidMessageId.map { .int(Int($0.id)) } ?? .null
            model["messageCount"] = tx.paidMessageCount.map { .int(Int($0)) } ?? .null
            model["broadcastCount"] = tx.floodskipNumber.map { .int(Int($0)) } ?? .null
            model["premiumMonths"] = tx.premiumGiftMonths.map { .int(Int($0)) } ?? .null
            model["hasPhoto"] = .bool(tx.photo != nil)
            model["media"] = .list(tx.media.map { .string($0 is TelegramMediaFile ? "video" : "photo") })
            model["bodyStyle"] = .record(Self.fontFields(.normal(.text)))
            model["errorColor"] = .string(Self.colorToken(theme.colors.redUI))
            model["nameMarker"] = .string(Self.nameMarker)
            return .record(model)
        }

        private static func peerValue(_ peer: EnginePeer?) -> Value {
            guard let peer else { return .null }
            let model = peer._asPeer()
            let channelCreator: Bool
            if case let .channel(channel) = peer {
                channelCreator = channel.flags.contains(.isCreator)
            } else {
                channelCreator = false
            }
            return .record([
                "id": .string(String(peer.id.toInt64())), "internalId": .string(String(peer.id.id._internalGetInt64Value())),
                "name": .string(model.displayTitle), "compact": .string(model.compactDisplayTitle),
                "address": peer.addressName.map(Value.string) ?? .null, "user": .bool(model.isUser),
                "channel": .bool(model.isChannel), "creator": .bool(model.groupAccess.isCreator),
                "channelCreator": .bool(channelCreator), "manageGifts": .bool(model.groupAccess.canManageGifts),
            ])
        }

        private static func genericGiftValue(_ gift: StarGift) -> Value {
            guard let generic = gift.generic else { return .null }
            return .record([
                "price": .int(Int(generic.price)), "upgradeStars": generic.upgradeStars.map { .int(Int($0)) } ?? .null,
                "remains": generic.availability.map { .int(Int($0.remains)) } ?? .null,
                "total": generic.availability.map { .int(Int($0.total)) } ?? .null,
                "firstSale": generic.soldOut.map { .string(stringForFullDate(timestamp: $0.firstSale)) } ?? .null,
                "lastSale": generic.soldOut.map { .string(stringForFullDate(timestamp: $0.lastSale)) } ?? .null,
            ])
        }

        private static func uniqueDetails(_ gift: StarGift.UniqueGift) -> Value {
            let attributes: [Value] = gift.attributes.enumerated().map { index, attribute in
                let kind: String
                let name: String
                let rarity: StarGift.UniqueGift.Attribute.Rarity
                switch attribute {
                case let .model(value, _, r, _): (kind, name, rarity) = ("model", value, r)
                case let .pattern(value, _, r): (kind, name, rarity) = ("pattern", value, r)
                case let .backdrop(value, _, _, _, _, _, r): (kind, name, rarity) = ("backdrop", value, r)
                default: return .record(["kind": "other", "index": .int(index)])
                }
                let rarityValue: Value
                switch rarity {
                case let .permille(n): rarityValue = .int(Int(n))
                case .rare: rarityValue = "rare"
                case .epic: rarityValue = "epic"
                case .legendary: rarityValue = "legendary"
                case .uncommon: rarityValue = "uncommon"
                }
                return .record(["index": .int(index), "kind": .string(kind), "name": .string(name), "rarity": rarityValue])
            }
            return .record(["issued": .int(Int(gift.availability.issued)), "total": .int(Int(gift.availability.total)), "attributes": .list(attributes)])
        }

        static let nameMarker = UUID().uuidString

        static func descriptionText(_ text: String, name: String, mode: String, suffix: String?) -> Value {
            let body = MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text)
            let markdown = MarkdownAttributes(body: body, bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text),
                link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.accentIcon),
                linkAttribute: { (NSAttributedString.Key.link.rawValue, $0) })
            let attr: NSMutableAttributedString
            if mode == "fee" {
                attr = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(text, attributes: markdown))
                attr.detectBoldColorInString(with: .medium(.text))
            } else {
                let values = MarkdownTemplateValues()
                let template = text.replacingOccurrences(of: nameMarker, with: values.insert(name))
                attr = NSMutableAttributedString(attributedString: values.render(template, attributes: markdown))
                if let suffix {
                    attr.append(string: "\n\n")
                    attr.append(string: suffix, color: theme.colors.grayText, font: .normal(.text))
                }
            }
            return .record(["spans": spans(from: attr, linkColorToken: "accent"), "speech": .string(TGUIKitAccessibility.spokenText(attr))])
        }

        func layoutTable(_ specifications: [Value]) -> Value {
            let tableWidth: CGFloat = 340
            let rowModels = specifications.compactMap(tableRow)
            var labelsByText: [Data: LoomHostTextLayout] = [:]
            let leftLayouts = rowModels.map { row -> LoomHostTextLayout? in
                guard let text = row.leftText else { return nil }
                let key = Data(text.utf8)
                if let layout = labelsByText[key] { return layout }
                let layout = row.leftLayout(width: tableWidth)
                labelsByText[key] = layout
                return layout
            }
            let leftSizes = zip(rowModels, leftLayouts).map { row, layout in
                row.leftText.map { _ in layout?.size ?? .zero }
            }
            let maxLeft = leftSizes.compactMap { $0?.width }.max().map { $0 + 20 } ?? 0
            let rightWidth = tableWidth - 40 - maxLeft
            let basicWidth = tableWidth - 40
            let badgeLayouts = rowModels.indices.map { index -> LoomHostTextLayout? in
                let row = rowModels[index]
                let width = row.rightColumnWidth(rightWidth: rightWidth, basicWidth: basicWidth, hasLeft: leftSizes[index] != nil) - 10
                return row.badgeLayout(width: width)
            }
            let badgeWrapped = rowModels.indices.map { index in
                (badgeLayouts[index]?.lines.count ?? 0) > 1 || rowModels[index].isBadgeWrapped(rightWidth: rightWidth, basicWidth: basicWidth, hasLeft: leftSizes[index] != nil,
                                                badgeWidth: badgeLayouts[index]?.size.width ?? 0)
            }
            let rightLayouts = rowModels.indices.map { index in
                let row = rowModels[index]
                let width = row.measurementWidth(rightWidth: rightWidth, basicWidth: basicWidth, hasLeft: leftSizes[index] != nil,
                                                 badgeWidth: badgeLayouts[index]?.size.width ?? 0, badgeWrapped: badgeWrapped[index])
                return row.rightLayout(width: width)
            }
            let labels = zip(rowModels, leftLayouts).compactMap { row, layout in layout.map { (row.leftTextID, $0) } }
            let badges = zip(rowModels, badgeLayouts).compactMap { row, layout in layout.map { (row.badgeTextID, $0) } }
            let paragraphs = zip(rowModels, rightLayouts).compactMap { row, right in right.layout.map { (row.id, $0) } }
            rightTextStore.update(labels + badges + paragraphs)

            func caption(id: String, layout: LoomHostTextLayout?) -> Value {
                guard let layout, let spans = rightTextStore.spans(for: id) else { return .null }
                return .record(["spans": spans, "width": .double(Double(layout.size.width)), "height": .double(Double(layout.size.height))])
            }

            let rowsValue: [Value] = rowModels.indices.map { index in
                let row = rowModels[index]
                let leftSize = leftSizes[index]
                let right = rightLayouts[index]
                let wrappedBadgeHeight: CGFloat = badgeWrapped[index]
                    ? TableRowModel.badgeWrapGap + (badgeLayouts[index]?.size.height ?? 0) + TableRowModel.badgeVerticalPadding
                    : 0
                let rowHeight: CGFloat = (leftSize?.height ?? 16) + 8 + right.height + wrappedBadgeHeight
                let hostedSpans = rightTextStore.spans(for: row.id)
                return .record(row.specification.merging([
                    "leftCaption": caption(id: row.leftTextID, layout: leftLayouts[index]),
                    "height": .double(Double(rowHeight)),
                    "rightSpans": hostedSpans ?? row.rightSpans,
                    "rightA11y": .string(TGUIKitAccessibility.spokenText(row.rightText)),
                    "rightCodeHeaders": .list(hostedSpans == nil ? [] : right.codeHeaders),
                    "badgeWrapped": .bool(badgeWrapped[index]),
                    "badgeCaption": caption(id: row.badgeTextID, layout: badgeLayouts[index]),
                    "badgeColor": .string(Self.rarityColorToken(row.badgeColor)),
                ]))
            }

            return .record(["tableWidth": .double(Double(basicWidth)), "tableLeftWidth": .double(Double(maxLeft)), "rows": .list(rowsValue)])
        }

        private func tableRow(_ value: Value) -> TableRowModel? {
            guard case let .record(fields) = value, let id = fields["id"]?.asString else { return nil }
            let text = fields["right"]?.text ?? ""
            let span = fields["span"] ?? .record(["text": .string(text)])
            let rightText: NSAttributedString
            let rightSpans: Value
            switch fields["style"]?.asString {
            case "comment":
                rightText = commentText()
                rightSpans = Self.spans(from: rightText, linkColorToken: "link")
            case "affiliate":
                rightText = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.text),
                    bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text),
                    link: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.accentIcon),
                    linkAttribute: { (NSAttributedString.Key.link.rawValue, $0.hasPrefix("affiliate") ? "affiliate" : $0) }
                ))
                rightSpans = Self.spans(from: rightText, linkColorToken: "accent")
            default:
                let font: NSFont
                switch fields["font"]?.asString {
                case "medium": font = .medium(.text)
                case "code": font = .code(.text)
                default: font = .normal(.text)
                }
                let color: NSColor
                switch fields["color"]?.asString {
                case "accentIcon": color = theme.colors.accentIcon
                case "accent": color = theme.colors.accent
                case "link": color = theme.colors.link
                default: color = theme.colors.text
                }
                rightText = NSAttributedString.initialize(string: text, color: color, font: font)
                rightSpans = .list([span])
            }
            let badgeColor: NSColor?
            switch fields["rarity"]?.asString {
            case "rare": badgeColor = StarGift.UniqueGift.Attribute.Rarity.rare.badgeColor
            case "epic": badgeColor = StarGift.UniqueGift.Attribute.Rarity.epic.badgeColor
            case "legendary": badgeColor = StarGift.UniqueGift.Attribute.Rarity.legendary.badgeColor
            case "uncommon": badgeColor = StarGift.UniqueGift.Attribute.Rarity.uncommon.badgeColor
            default: badgeColor = nil
            }
            return TableRowModel(
                specification: fields, id: id, leftText: fields["left"]?.asString, rightText: rightText, rightSpans: rightSpans,
                rightLines: fields["rightLines"]?.asInt ?? 0, icon: fields["icon"]?.text ?? "",
                badgeText: fields["badgeText"]?.text ?? "", badgeColor: badgeColor
            )
        }

        private func commentText() -> NSAttributedString {
            let text = purpose.giftText ?? ""
            let entities = purpose.giftEntities
            let attributed = AppActions.perform(.starsApplyMessageEntities, context, (entities ?? [], text, theme.fontSize, { _, _, _, _ in }, theme.colors.text, theme.colors.isDark, true))
            let attr = NSMutableAttributedString(attributedString: attributed ?? NSAttributedString())
            let nsText = text as NSString
            for entity in entities ?? [] {
                let range = NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)
                guard range.location >= 0, NSMaxRange(range) <= attr.length else { continue }
                switch entity.type {
                case let .TextUrl(url):
                    attr.addAttribute(.link, value: url, range: range)
                case .Url:
                    if NSMaxRange(range) <= nsText.length {
                        attr.addAttribute(.link, value: nsText.substring(with: range), range: range)
                    }
                case let .TextMention(peerId):
                    attr.addAttribute(.link, value: "peer:\(peerId.toInt64())", range: range)
                default:
                    break
                }
            }
            InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities ?? [], isPremium: context.isPremium)
            return attr
        }

        private static func rarityColorToken(_ color: NSColor?) -> String {
            guard let color else { return "accent" }
            return hex(color)
        }

        private static func hex(_ color: NSColor) -> String {
            let c = color.usingColorSpace(.sRGB) ?? color
            func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
            let v = b(c.redComponent) << 24 | b(c.greenComponent) << 16 | b(c.blueComponent) << 8 | b(c.alphaComponent)
            return "#" + String(format: "%08x", v)
        }

        private static func colorToken(_ color: NSColor) -> String {
            if color == theme.colors.text { return "text" }
            if color == theme.colors.grayText { return "secondary" }
            if color == theme.colors.listGrayText { return "listGray" }
            if color == theme.colors.redUI { return "red" }
            if color == theme.colors.greenUI { return "green" }
            if color == theme.colors.accent || color == theme.colors.accentIcon { return "accent" }
            if color == theme.colors.link { return "link" }
            if color == .white { return "white" }
            return hex(color)
        }

        private static func fontWeight(_ font: NSFont) -> String {
            let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
            let w = (traits?[.weight] as? CGFloat) ?? 0
            if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
            if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
            if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
            return "regular"
        }

        private static func fontFields(_ font: NSFont) -> [String: Value] {
            var fields: [String: Value] = [:]
            let weight = fontWeight(font)
            if weight != "regular" { fields["weight"] = .string(weight) }
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.italic) { fields["italic"] = .bool(true) }
            if traits.contains(.monoSpace) || font.fontName.lowercased().contains("mono") { fields["mono"] = .bool(true) }
            if abs(font.pointSize - 13) > 0.1 { fields["size"] = .double(Double(font.pointSize)) }
            return fields
        }

        private static func spans(from text: NSAttributedString, linkColorToken: String) -> Value {
            var out: [Value] = []
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
                let string = text.attributedSubstring(from: range).string
                guard !string.isEmpty else { return }
                var r: [String: Value] = ["text": .string(string)]
                if let font = attrs[.font] as? NSFont {
                    r.merge(fontFields(font)) { _, style in style }
                }
                if let embedded = attrs[TextInputAttributes.embedded] as? InlineStickerItem,
                   let fileId = embedded.customEmojiAttribute?.fileId {
                    r["emoji"] = .string("starTx.custom.\(fileId)")
                } else {
                    if let link = attrs[.link] as? String, !link.isEmpty {
                        r["link"] = .string(link)
                        r["color"] = .string(linkColorToken)
                    } else if let url = attrs[.link] as? URL {
                        r["link"] = .string(url.absoluteString)
                        r["color"] = .string(linkColorToken)
                    } else if let color = attrs[.foregroundColor] as? NSColor {
                        let token = colorToken(color)
                        if token != "text" { r["color"] = .string(token) }
                    }
                }
                if attrs[.strikethroughStyle] != nil { r["strike"] = .bool(true) }
                if attrs[.underlineStyle] != nil { r["underline"] = .bool(true) }
                if attrs[TextInputAttributes.spoiler] != nil { r["spoiler"] = .bool(true) }
                out.append(.record(r))
            }
            return .list(out)
        }
    }

    private final class StarTransactionImages: LoomImageSource {
        private final class PeerLoad {
            let disposable = MetaDisposable()
            deinit { disposable.dispose() }
        }

        private weak var session: Session?
        private let account: Account
        private let fallback: LoomImageSource?

        init(session: Session, account: Account, fallback: LoomImageSource?) {
            self.session = session
            self.account = account
            self.fallback = fallback
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix("starTxPeer:")
                || name.hasPrefix("emoji:starTx.")
                || name.hasPrefix(LoomMediaImages.prefix)
                || fallback?.handles(name) == true
        }

        func appliesTransforms(_ name: String) -> Bool {
            if name.hasPrefix(LoomMediaImages.prefix) { return true }
            if name.hasPrefix("starTxPeer:") || name.hasPrefix("emoji:starTx.") { return false }
            return fallback?.appliesTransforms(name) == true
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(LoomMediaImages.prefix) {
                return session?.mediaImages.loadImage(name, size: size, scale: scale, update: update)
            }
            if name.hasPrefix("starTxPeer:") {
                return loadPeerAvatar(name, size: size, scale: scale, update: update)
            }
            if name.hasPrefix("emoji:starTx.") {
                return loadEmoji(name, size: size, update: update)
            }
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(LoomMediaImages.prefix) {
                return session?.mediaImages.loadImage(name, size: size, scale: scale, options: options, update: update)
            }
            if name.hasPrefix("starTxPeer:") || name.hasPrefix("emoji:starTx.") {
                return loadImage(name, size: size, scale: scale, update: update)
            }
            guard let fallback else { return nil }
            return fallback.appliesTransforms(name)
                ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
                : fallback.loadImage(name, size: size, scale: scale, update: update)
        }

        private func loadPeerAvatar(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let parts = name.split(separator: ":")
            guard parts.count >= 2, let rawId = Int64(parts[1]), let peer = session?.peers[PeerId(rawId)] else {
                update(nil, false)
                return nil
            }
            let targetSize = parts.count >= 3 ? CGFloat(Double(parts[2]) ?? Double(size.width)) : size.width
            let font: NSFont = targetSize >= 50 ? .avatar(20) : .avatar(6)
            let signal: Signal<(CGImage?, Bool), NoError>
            if let emptyAvatar = peer.emptyAvatar {
                signal = generateEmptyPhoto(size, type: emptyAvatar, bubble: false) |> map { ($0, false) }
            } else if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
                let icon = theme.icons.deletedAccount
                let iconSide = max(8, min(50, size.width - 20))
                let type: EmptyAvatartType = .icon(colors: theme.colors.peerColors(Int(peer.id.id._internalGetInt64Value() % 7)), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(iconSide, iconSide)), cornerRadius: nil)
                signal = generateEmptyPhoto(size, type: type, bubble: peer.isMonoForum) |> map { ($0, false) }
            } else {
                let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
                let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
                signal = peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: false, disableForum: !isForum)
            }
            let load = PeerLoad()
            load.disposable.set((signal |> deliverOnMainQueue).start(next: { image, animated in
                update(image, animated)
            }))
            return LoomImageRequest {
                load.disposable.dispose()
            }
        }

        private func loadEmoji(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let key = String(name.dropFirst("emoji:starTx.".count))
            var holder: InlineStickerItemLayer?
            if key == "star" {
                let file = LocalAnimatedSticker.star_currency_new.file
                holder = InlineStickerItemLayer(account: account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown), size: size, playPolicy: .loop, textColor: theme.colors.text, contentDidUpdate: { image in
                    update(image, false)
                })
            } else if key == "ton" || key == "ton.green" || key == "ton.red" {
                let file = LocalAnimatedSticker.ton_logo.file
                let tint: NSColor? = key == "ton.green" ? theme.colors.greenUI : (key == "ton.red" ? theme.colors.redUI : nil)
                holder = InlineStickerItemLayer(account: account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: tint), size: size, playPolicy: .loop, textColor: tint ?? theme.colors.text, contentDidUpdate: { image in
                    update(image, false)
                })
            } else if key.hasPrefix("custom."), let fileId = Int64(key.dropFirst("custom.".count)) {
                holder = InlineStickerItemLayer(account: account, inlinePacksContext: session?.context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .loop, textColor: theme.colors.text, contentDidUpdate: { image in
                    update(image, false)
                })
            } else {
                return nil
            }
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        }
    }
}
