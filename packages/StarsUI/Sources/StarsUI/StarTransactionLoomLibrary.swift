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
        let libraries = LoomLibraries([LoomTelegramLibraries.starTransaction])
        libraries.implementSource("starTransaction.details") { _, _, update in
            session.start(update: update)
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
        var canDeleteGift: Bool
    }

    private struct TableRowModel {
        let id: String
        let leftText: String?
        let rightText: NSAttributedString
        let rightSpans: Value
        let rightLines: Int
        let icon: String
        let iconSize: Int
        let iconFill: Bool
        let badgeText: String
        let badgeColor: NSColor?
        let badgeAction: String
        let badgePayload: String
        let badgeA11y: String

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

        func badgeLayout() -> LoomHostTextLayout? {
            guard !badgeText.isEmpty else { return nil }
            let text = NSAttributedString.initialize(string: badgeText, color: badgeColor ?? theme.colors.accent, font: .normal(.small))
            return TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural, lineLimit: 1)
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
                author: nil,
                canDeleteGift: Self.canDeleteGift(context: context, transaction: transaction, purpose: purpose, reference: reference)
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
                disposable.add((transactionUpdates |> deliverOnMainQueue).start(next: { [weak self] updated in
                    guard let self else { return }
                    let deletable = Self.canDeleteGift(context: self.context, transaction: updated, purpose: self.purpose, reference: self.reference)
                    apply {
                        $0.transaction = updated
                        $0.canDeleteGift = deletable
                    }
                }))
            }

            return {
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

        func convertQuote() -> Value {
            guard let reference, let peer = initialPeer,
                  case let .starGift(_, convertStars, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _) = purpose,
                  let convertStars else {
                return .null
            }
            let _ = reference
            let periodMax = context.appConfiguration.getGeneralValue("stargifts_convert_period_max", orElse: 300) + (state.transaction.date - Int32(context.timeDifference))
            let dateFormatter = makeNewDateFormatter()
            dateFormatter.dateStyle = .medium
            dateFormatter.timeStyle = .none
            let until = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(periodMax)))
            return .record([
                "allowed": .bool(periodMax > context.timestamp),
                "peerTitle": .string(peer._asPeer().displayTitle),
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
            guard let reference else { return }
            if let profileContext {
                profileContext.convertStarGift(reference: reference)
            } else {
                _ = context.engine.payments.convertStarGift(reference: reference).start()
            }
            PlayConfetti(for: window(for: call), stars: true)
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

        private static func canDeleteGift(context: any AccountContextProtocol, transaction: StarsContext.State.Transaction, purpose: Star_TransactionPurpose, reference: StarGiftReference?) -> Bool {
            guard let reference,
                  case let .starGift(gift, _, _, _, _, _, converted, fromProfile, upgraded, _, _, _, _, _, _, _, _, _, _, _, isRefunded, _, _, _) = purpose,
                  case let .generic(generic) = gift,
                  generic.availability == nil else {
                return false
            }
            if upgraded || isRefunded || (converted && !fromProfile) {
                return false
            }
            guard case let .peer(owner) = transaction.peer else {
                return false
            }
            if case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                if owner.id == peerId, case let .channel(channel) = owner {
                    return channel.flags.contains(.isCreator)
                }
                return false
            }
            return owner.id == context.peerId
        }

        func snapshotValue() -> Value {
            let tx = state.transaction
            let purpose = state.purpose
            let currency = state.currency
            let peer = state.peer
            let isGift = purpose.isGift || tx.flags.contains(.isGift) || tx.giveawayMessageId != nil || tx.starGift != nil
            let uniqueGift: StarGift.UniqueGift?
            if case let .unique(unique) = tx.starGift {
                uniqueGift = unique
            } else {
                uniqueGift = nil
            }

            var fromProfile = false
            var upgraded = false
            var starGiftItem: StarGift?
            var giftNumber: Int32?
            if case let .starGift(g, _, _, _, _, _, _, fp, upg, _, _, _, _, _, _, _, _, _, _, num, _, _, _, _) = purpose {
                fromProfile = fp
                upgraded = upg
                starGiftItem = g
                giftNumber = num
            }

            var headerTitle: String?
            if let starGiftItem {
                headerTitle = starGiftItem.title
                if let giftNumber {
                    headerTitle = starGiftItem.title + " #\(giftNumber)"
                }
            }

            let incoming = tx.count.amount.value > 0
            let isTon = tx.count.currency == .ton
            let title: String
            var authorText = ""
            if let uniqueGift {
                title = uniqueGift.title
            } else if isGift {
                if let author = state.author?._asPeer() {
                    authorText = L.star.transactionReleasedBy(author.addressName ?? "")
                }
                if purpose == .unavailableGift {
                    title = L.gift.unavailable
                } else if tx.giveawayMessageId != nil {
                    title = L.stars.transactionReceivedPrize
                } else if tx.flags.contains(.isStarGiftAuctionBid) {
                    title = L.stars.transactionGiftAuctionBid
                } else if fromProfile {
                    title = L.stars.transactionGift
                } else {
                    title = headerTitle ?? L.stars.transactionGiftSimple
                }
            } else if tx.flags.contains(.isReaction) {
                title = L.stars.transactionPaidReaction
            } else if let period = tx.subscriptionPeriod {
                if period == 30 * 24 * 60 * 60 {
                    title = L.stars.subscriptionPeriodMonthly
                } else if period == 7 * 24 * 60 * 60 {
                    title = L.stars.subscriptionPeriodWeekly
                } else if period == 1 * 24 * 60 * 60 {
                    title = L.stars.subscriptionPeriodDaily
                } else {
                    title = L.stars.subscriptionPeriodUnknown
                }
            } else if let commission = tx.starrefCommissionPermille, tx.starrefPeerId == nil {
                title = L.stars.transactionCommission("\(commission.decemial.string)%")
            } else {
                switch tx.peer {
                case .appStore:
                    title = L.star.listTransactionAppStore
                case .fragment:
                    title = L.star.listTransactionFragment
                case .playMarket:
                    title = L.star.listTransactionPlayMarket
                case .premiumBot:
                    title = L.star.listTransactionPremiumBot
                case .ads:
                    title = L.star.listTransactionAds
                case .unsupported:
                    title = tx.outgoingTonTitle ?? L.star.listTransactionUnknown
                case .peer:
                    if let count = tx.paidMessageCount {
                        title = L.star.transactionMessageFee(Int(count))
                    } else if !tx.media.isEmpty {
                        title = L.stars.transactionMediaPurchase
                    } else {
                        title = tx.title ?? peer?._asPeer().displayTitle ?? ""
                    }
                case .apiLimitExtension:
                    title = L.stars.introTransactionTelegramBotApiTitle
                }
            }

            let amount: Double = isTon ? abs(tx.count.amount.totalValue) / 1_000_000_000 : tx.count.amount.totalValue

            let artworkKind: String
            let artworkImage: String
            var showSubscriptionBadge = false
            if isGift {
                artworkKind = "gift"
                artworkImage = ""
            } else if !tx.media.isEmpty, tx.paidMessageId != nil {
                artworkKind = "paidMedia"
                artworkImage = "media:paid"
            } else if tx.photo != nil {
                artworkKind = "webPhoto"
                artworkImage = "media:webPhoto"
            } else if let peer {
                artworkKind = "avatar"
                artworkImage = "starTxPeer:\(peer.id.toInt64()):80"
                showSubscriptionBadge = tx.subscriptionPeriod != nil
            } else {
                artworkKind = "icon"
                switch tx.peer {
                case .appStore: artworkImage = "icon.starTxAppStore"
                case .fragment, .ads: artworkImage = "icon.starTxFragment"
                case .playMarket: artworkImage = "icon.starTxAndroid"
                case .premiumBot: artworkImage = "icon.starTxPremiumBot"
                case .unsupported: artworkImage = "icon.starTxUnknown"
                case .apiLimitExtension: artworkImage = "icon.starTxPaidBroadcast"
                case .peer: artworkImage = ""
                }
            }

            var infoSpans: [Value] = []
            var infoSize = 15
            var infoBottomPad = 2
            var resaleSpans: [Value] = []
            var a11yInfoText = ""
            if let uniqueGift {
                infoSize = 13
                infoBottomPad = 1
                let collectibleText = L.star.transactionGiftCollectible("#\(uniqueGift.number)")
                infoSpans.append(.record(["text": .string(collectibleText), "size": .int(13), "color": .string("white@0.6")]))
                a11yInfoText = collectibleText
                if tx.flags.contains(.isStarGiftResale) {
                    let prefix = "\(incoming && !fromProfile ? "+" : "")\(amount) "
                    let emojiKey = (purpose == .tonGift || isTon) ? "starTx.ton" : "starTx.star"
                    let unit = (purpose == .tonGift || isTon) ? TON : L.voiceOver.commonStars
                    resaleSpans = [
                        .record(["text": .string(prefix), "size": .int(15), "weight": .string("medium"), "color": .string("white@0.8")]),
                        .record(["text": .string(clown), "size": .int(15), "weight": .string("medium"), "emoji": .string(emojiKey)]),
                    ]
                    a11yInfoText += "\n\n\(prefix)\(unit)"
                }
            } else {
                switch purpose {
                case .unavailableGift, .starGift:
                    if purpose.isRefunded {
                        infoSize = 13
                        infoBottomPad = 1
                        let refundedText = L.starTransaction.giftRefundedInfo
                        infoSpans.append(.record(["text": .string(refundedText), "size": .int(13), "color": .string("red")]))
                        a11yInfoText = refundedText
                    }
                default:
                    if purpose == .tonGift || isTon {
                        let formatted = isTon ? tx.count.amount.string(.ton) : formatCurrencyAmount(Int64(amount), currency: TON).prettyCurrencyNumberUsd
                        let positive = isTon ? incoming : amount > 0
                        let colorToken = positive ? "green" : "red"
                        let emojiKey = positive ? "starTx.ton.green" : "starTx.ton.red"
                        let prefix = "\(incoming && !fromProfile ? "+" : "")\(formatted) \(TON) "
                        infoSpans = [
                            .record(["text": .string(prefix), "size": .int(15), "color": .string(colorToken)]),
                            .record(["text": .string(clown), "size": .int(15), "emoji": .string(emojiKey)]),
                        ]
                        a11yInfoText = prefix.trimmingCharacters(in: .whitespaces)
                    } else {
                        let colorToken = incoming ? "green" : (amount > 0 ? "text" : "red")
                        let prefix = "\(incoming && !fromProfile ? "+" : "")\(amount) "
                        infoSpans = [
                            .record(["text": .string(prefix), "size": .int(15), "color": .string(colorToken)]),
                            .record(["text": .string(clown), "size": .int(15), "emoji": .string("starTx.star")]),
                        ]
                        a11yInfoText = "\(prefix)\(L.voiceOver.commonStars)"
                    }
                }
            }

            let descAttr = buildDescriptionAttributedString(
                state: state,
                isGift: isGift,
                uniqueGift: uniqueGift,
                incoming: incoming,
                upgraded: upgraded
            )
            let descSpans = descAttr.map { Self.spans(from: $0, linkColorToken: "accent") } ?? .list([])
            let hasDesc = descAttr != nil
            let hasInfo = !infoSpans.isEmpty
            let isRefund = tx.flags.contains(.isRefund)
            let isUnique = uniqueGift != nil

            let headerBottomPad: Int
            let afterHeaderGap: Int
            if hasDesc {
                headerBottomPad = isUnique ? 10 : 0
                afterHeaderGap = 10
            } else if hasInfo || isRefund {
                headerBottomPad = isUnique ? 8 : 0
                afterHeaderGap = isUnique ? 10 : 8
            } else {
                headerBottomPad = isUnique ? 15 : 5
                afterHeaderGap = 10
            }

            let a11yParts = [
                a11yInfoText,
                descAttr.map { TGUIKitAccessibility.spokenText($0) },
                isRefund ? L.star.listRefund : nil,
            ].compactMap { $0?.replacingOccurrences(of: clown, with: "").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let headerA11yValue = a11yParts.joined(separator: ", ")

            let isIncomingPeer: Bool
            switch tx.peer {
            case let .peer(p):
                isIncomingPeer = p.id == context.peerId
            default:
                isIncomingPeer = tx.count.amount.value > 0
            }

            var buttonTitleKey = "Modal.Done"
            var buttonAction = "done"
            var convertStarsAmount: Int64?
            var savedToProfile = false
            var prepaidUpgradeHash = ""
            if case let .starGift(_, convertStars, _, _, _, saved, converted, _, upg, hash, _, _, _, sender, _, _, _, _, canUpgrade, _, _, _, _, upgradeStars) = purpose {
                savedToProfile = saved
                prepaidUpgradeHash = hash ?? ""
                if tx.count.amount.value > 0 || isIncomingPeer, !upg {
                    if case let .peer(p) = tx.peer {
                        if p.id == context.peerId || p._asPeer().groupAccess.canManageGifts {
                            if !converted {
                                convertStarsAmount = convertStars
                            }
                            if !upg, canUpgrade {
                                buttonTitleKey = (upgradeStars ?? 0) > 0 ? "Star.Transaction.Button.UpgradeFree" : "Star.Transaction.Button.Upgrade"
                                buttonAction = "upgrade"
                            } else {
                                if saved {
                                    buttonTitleKey = sender != nil ? "Star.Transaction.StarGift.Channel.HideFromMyPage" : "Star.Transaction.StarGift.HideFromMyPage"
                                } else {
                                    buttonTitleKey = sender != nil ? "Star.Transaction.StarGift.Channel.DisplayOnMyPage" : "Star.Transaction.StarGift.DisplayOnMyPage"
                                }
                                buttonAction = convertStarsAmount != nil ? "displayOnMyPage" : "done"
                            }
                        } else if hash != nil, purpose.canUpgrade {
                            buttonTitleKey = "Star.Transaction.Button.GiftUpgrade"
                            buttonAction = purpose.gift?.generic?.upgradeStars != nil ? "giftUpgrade" : "done"
                        }
                    }
                }
            }

            let showProfileFooter = buttonTitleKey != "Modal.Done" && prepaidUpgradeHash.isEmpty && purpose.canUpgrade
            let showTosFooter = buttonTitleKey == "Modal.Done" && purpose != .tonGift && currency != .ton

            let tableWidth: CGFloat = 340
            let rowModels = buildTableRows(state: state, convertStarsAmount: convertStarsAmount, savedToProfile: savedToProfile)
            let leftLayouts = rowModels.map { $0.leftLayout(width: tableWidth) }
            let leftSizes = zip(rowModels, leftLayouts).map { row, layout in
                row.leftText.map { _ in layout?.size ?? .zero }
            }
            let maxLeft = leftSizes.compactMap { $0?.width }.max().map { $0 + 20 } ?? 0
            let rightWidth = tableWidth - 40 - maxLeft
            let basicWidth = tableWidth - 40
            let badgeLayouts = rowModels.map { $0.badgeLayout() }
            let badgeWrapped = rowModels.indices.map { index in
                rowModels[index].isBadgeWrapped(rightWidth: rightWidth, basicWidth: basicWidth, hasLeft: leftSizes[index] != nil,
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
                return .record([
                    "id": .string(row.id),
                    "hasLeft": .bool(row.leftText != nil),
                    "left": .string(row.leftText ?? ""),
                    "leftCaption": caption(id: row.leftTextID, layout: leftLayouts[index]),
                    "height": .double(Double(rowHeight)),
                    "icon": .string(row.icon),
                    "iconSize": .int(row.iconSize),
                    "iconFill": .bool(row.iconFill),
                    "rightSpans": hostedSpans ?? row.rightSpans,
                    "rightA11y": .string(TGUIKitAccessibility.spokenText(row.rightText)),
                    "rightCodeHeaders": .list(hostedSpans == nil ? [] : right.codeHeaders),
                    "rightLines": .int(row.rightLines),
                    "badgeText": .string(row.badgeText),
                    "badgeWrapped": .bool(badgeWrapped[index]),
                    "badgeCaption": caption(id: row.badgeTextID, layout: badgeLayouts[index]),
                    "badgeColor": .string(Self.rarityColorToken(row.badgeColor)),
                    "badgeAction": .string(row.badgeAction),
                    "badgePayload": .string(row.badgePayload),
                    "badgeA11y": .string(row.badgeA11y),
                ])
            }

            var canTransferUnique = false
            var nftLink = ""
            if let uniqueGift {
                nftLink = uniqueGift.link(context)
                if case let .peerId(ownerId) = uniqueGift.owner, ownerId == context.peerId {
                    canTransferUnique = true
                }
            }

            return .record([
                "ready": .bool(true),
                "isGift": .bool(isGift),
                "isUniqueGift": .bool(isUnique),
                "backdrop": .string(currentUniqueContent.flatMap { backdropImages?.backdrop($0, style: Self.backdropStyle) } ?? ""),
                "showScene": .bool(showAnimatedScene && !isUnique),
                "artworkKind": .string(artworkKind),
                "artworkImage": .string(artworkImage),
                "showSubscriptionBadge": .bool(showSubscriptionBadge),
                "title": .string(title),
                "hasAuthor": .bool(!authorText.isEmpty),
                "authorText": .string(authorText),
                "hasInfo": .bool(hasInfo),
                "infoSpans": .list(infoSpans),
                "infoSize": .int(infoSize),
                "infoBottomPad": .int(infoBottomPad),
                "hasResale": .bool(!resaleSpans.isEmpty),
                "resaleSpans": .list(resaleSpans),
                "isRefund": .bool(isRefund),
                "hasDesc": .bool(hasDesc),
                "descSpans": descSpans,
                "headerBottomPad": .int(headerBottomPad),
                "afterHeaderGap": .int(afterHeaderGap),
                "tableWidth": .double(Double(basicWidth)),
                "tableLeftWidth": .double(Double(maxLeft)),
                "rows": .list(rowsValue),
                "showProfileFooter": .bool(showProfileFooter),
                "savedToProfile": .bool(savedToProfile),
                "showTosFooter": .bool(showTosFooter),
                "buttonTitleKey": .string(buttonTitleKey),
                "buttonAction": .string(buttonAction),
                "prepaidUpgradeHash": .string(prepaidUpgradeHash),
                "hasReference": .bool(reference != nil),
                "txId": .string(tx.id),
                "nftLink": .string(nftLink),
                "canDeleteGift": .bool(state.canDeleteGift),
                "canTransferUnique": .bool(canTransferUnique),
                "headerA11yValue": .string(headerA11yValue),
            ])
        }

        private func buildDescriptionAttributedString(
            state: State,
            isGift: Bool,
            uniqueGift: StarGift.UniqueGift?,
            incoming: Bool,
            upgraded: Bool
        ) -> NSAttributedString? {
            let tx = state.transaction
            let purpose = state.purpose
            let currency = state.currency
            let peer = state.peer
            if tx.paidMessageCount != nil, let commission = tx.starrefCommissionPermille?.decemial {
                let text = L.star.transactionMessageFeeInfo("\((100 - commission).string)%")
                let attr = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text),
                    bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text),
                    link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.accentIcon),
                    linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents) }
                )).mutableCopy() as! NSMutableAttributedString
                attr.detectBoldColorInString(with: .medium(.text))
                return attr
            } else if let premiumGiftMonths = tx.premiumGiftMonths {
                return .initialize(string: L.stars.transactionPremiumFor(Int(premiumGiftMonths)), color: theme.colors.text, font: .normal(.text))
            } else if upgraded || uniqueGift != nil {
                return nil
            } else if purpose == .unavailableGift {
                return .initialize(string: L.gift.soldOutError, color: theme.colors.redUI, font: .normal(.text))
            } else if !tx.media.isEmpty {
                var description = ""
                let videoCount = tx.media.filter { $0 is TelegramMediaFile }.count
                let photoCount = Int(tx.media.count - videoCount)
                if photoCount > 0 && videoCount > 0 {
                    description = L.stars.transferMediaAnd(L.stars.transferPhotos(photoCount), L.stars.transferVideos(videoCount))
                } else if photoCount > 0 {
                    description = photoCount > 1 ? L.stars.transferPhotos(photoCount) : L.stars.transferSinglePhoto
                } else if videoCount > 0 {
                    description = videoCount > 1 ? L.stars.transferVideos(videoCount) : L.stars.transferSingleVideo
                }
                return .initialize(string: description, color: theme.colors.text, font: .normal(.text))
            } else if let floodskipNumber = tx.floodskipNumber {
                let string = L.star.transactionBroadcastMessages(Int(floodskipNumber)).replacingOccurrences(of: "\(floodskipNumber)", with: floodskipNumber.formattedWithSeparator)
                return .initialize(string: string, color: theme.colors.text, font: .normal(.text))
            } else if let desc = tx.description {
                return .initialize(string: desc, color: theme.colors.text, font: .normal(.text))
            } else if isGift && purpose.isGift {
                let giftValues = MarkdownTemplateValues()
                var text: String
                var fromProfile = false
                var nameHidden = false
                switch purpose {
                case let .starGift(_, convertStars, _, _, hidden, savedToProfile, convertedToStars, fp, _, _, _, _, _, sender, _, _, _, _, _, _, _, _, _, _):
                    let displayTitle: String
                    if case let .peer(txPeer) = tx.peer {
                        displayTitle = giftValues.insert(txPeer._asPeer().displayTitle)
                    } else {
                        displayTitle = giftValues.insert(peer?._asPeer().compactDisplayTitle ?? "")
                    }
                    if let convertStars {
                        let convertStarsString = L.star.listItemCount(Int(convertStars))
                        fromProfile = fp
                        nameHidden = hidden
                        if incoming {
                            if savedToProfile {
                                text = sender != nil ? L.stars.starGiftTextKeptOnPageIncomingGifts : L.stars.starGiftTextKeptOnPageIncoming
                            } else if convertedToStars {
                                text = sender != nil ? L.gift.viewKeepUpgradeOrConvertDescriptionChannel(convertStarsString) : L.stars.starGiftTextConvertedIncoming(convertStarsString)
                            } else {
                                text = sender != nil ? L.gift.viewKeepOrConvertDescriptionChannel(convertStarsString) : L.stars.starGiftTextIncoming(convertStarsString)
                            }
                        } else {
                            if savedToProfile {
                                text = L.stars.starGiftTextKeptOnPageOutgoing(displayTitle)
                            } else if convertedToStars {
                                text = L.stars.starGiftTextConvertedOutgoing(displayTitle, convertStarsString)
                            } else {
                                text = L.stars.starGiftTextOutgoing(displayTitle, convertStarsString)
                            }
                        }
                    } else {
                        text = L.stars.starGiftTextKeepOrHide
                    }
                default:
                    text = (purpose == .tonGift || currency == .ton) ? L.star.transactionTonDescription : L.stars.exampleAppsText
                }
                if !fromProfile {
                    if purpose != .tonGift && currency != .ton {
                        text += " " + L.stars.starGiftTextLink
                    }
                    let attr = giftValues.render(text, attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text),
                        bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text),
                        link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.accentIcon),
                        linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents) }
                    )).mutableCopy() as! NSMutableAttributedString
                    if nameHidden, incoming {
                        attr.append(string: "\n\n")
                        attr.append(string: L.star.transactionStarGiftAnonymous, color: theme.colors.grayText, font: .normal(.text))
                    }
                    return attr
                }
                return nil
            }
            return nil
        }

        private func buildTableRows(state: State, convertStarsAmount: Int64?, savedToProfile: Bool) -> [TableRowModel] {
            let tx = state.transaction
            let purpose = state.purpose
            var rows: [TableRowModel] = []

            func plainRow(
                id: String,
                left: String,
                right: String,
                icon: String = "",
                iconSize: Int = 20,
                iconFill: Bool = false,
                badgeText: String = "",
                badgeColor: NSColor? = nil,
                badgeAction: String = "",
                badgePayload: String = ""
            ) -> TableRowModel {
                let rightText = NSAttributedString.initialize(string: right, color: theme.colors.text, font: .normal(.text))
                let spans: Value = .list([.record(["text": .string(right)])])
                let a11y = badgeText.isEmpty ? "" : "\(left), \(badgeText)"
                return TableRowModel(
                    id: id,
                    leftText: left,
                    rightText: rightText,
                    rightSpans: spans,
                    rightLines: 0,
                    icon: icon,
                    iconSize: iconSize,
                    iconFill: iconFill,
                    badgeText: badgeText,
                    badgeColor: badgeColor,
                    badgeAction: badgeAction,
                    badgePayload: badgePayload,
                    badgeA11y: a11y
                )
            }

            if let peer = state.peer {
                if tx.flags.contains(.isStarGiftResale) {
                    let reasonText = tx.count.amount.value > 0 ? L.star.transactionGiftSale : L.star.transactionGiftPurchase
                    rows.append(plainRow(id: "reason", left: L.star.transactionReason, right: reasonText))
                } else if tx.starrefCommissionPermille != nil, tx.paidMessageCount == nil {
                    let left = L.star.transactionReason
                    let attr = parseMarkdownIntoAttributedString(L.star.transactionReasonAffiliate, attributes: MarkdownAttributes(
                        body: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.text),
                        bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text),
                        link: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.accentIcon),
                        linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents.hasPrefix("affiliate") ? "affiliate" : contents) }
                    ))
                    rows.append(TableRowModel(
                        id: "affiliate",
                        leftText: left,
                        rightText: attr,
                        rightSpans: Self.spans(from: attr, linkColorToken: "accent"),
                        rightLines: 1,
                        icon: "",
                        iconSize: 20,
                        iconFill: false,
                        badgeText: "",
                        badgeColor: nil,
                        badgeAction: "",
                        badgePayload: "",
                        badgeA11y: ""
                    ))
                }

                let fromText: String
                if tx.flags.contains(.isStarGiftResale) {
                    fromText = tx.count.amount.value < 0 ? L.star.transactionFrom : L.star.transactionTo
                } else if case .unique = tx.starGift {
                    fromText = L.star.transactionOwner
                } else if tx.starrefCommissionPermille != nil, tx.paidMessageCount == nil {
                    fromText = tx.starrefPeerId == nil ? L.star.transactionMiniApp : L.star.transacitonReferredUser
                } else if tx.giveawayMessageId != nil {
                    fromText = L.star.transactionFrom
                } else if peer._asPeer().isUser && tx.count.amount.value > 0 {
                    fromText = L.star.transactionFrom
                } else if tx.count.amount.value < 0, tx.starGift != nil {
                    fromText = L.star.transactionFrom
                } else {
                    fromText = L.star.transactionTo
                }

                var badgeText = ""
                var badgeAction = ""
                var badgePayload = ""
                if case let .unique(gift) = tx.starGift, case let .peerId(ownerId) = gift.owner, context.peerId == ownerId {
                    badgeText = L.gift.uniqueTransfer
                    badgeAction = "transferUnique"
                } else if fromText == L.star.transactionFrom, tx.starGift != nil, peer.id != context.peerId {
                    if state.ownerPeer?._asPeer().isChannel == false, peer.id != servicePeerId {
                        badgeText = L.star.transactionSendGift
                        badgeAction = "sendGift"
                        badgePayload = String(peer.id.toInt64())
                    }
                }

                let peerDisplay: String
                let peerLink: String
                if let messageId = tx.giveawayMessageId {
                    peerDisplay = peer._asPeer().compactDisplayTitle
                    peerLink = "\(context.meUrlDisplayPrefix)c/\(peer.id.id._internalGetInt64Value())/\(messageId.id)"
                } else if peer.id == servicePeerId {
                    peerDisplay = L.star.transactionUnknwonUser
                    peerLink = ""
                } else {
                    peerDisplay = peer._asPeer().compactDisplayTitle
                    peerLink = "peer:\(peer.id.toInt64())"
                }

                let peerIcon = peer.id == servicePeerId ? "icon.starTxAnonymous" : "starTxPeer:\(peer.id.toInt64()):20"
                let peerAttr = NSAttributedString.initialize(string: peerDisplay, color: peerLink.isEmpty ? theme.colors.text : theme.colors.accentIcon, font: .medium(.text))
                var peerSpanFields: [String: Value] = ["text": .string(peerDisplay), "weight": .string("medium"), "color": .string(peerLink.isEmpty ? "text" : "accent")]
                if !peerLink.isEmpty { peerSpanFields["link"] = .string(peerLink) }
                rows.append(TableRowModel(
                    id: "peer",
                    leftText: fromText,
                    rightText: peerAttr,
                    rightSpans: .list([.record(peerSpanFields)]),
                    rightLines: 1,
                    icon: peerIcon,
                    iconSize: 20,
                    iconFill: false,
                    badgeText: badgeText,
                    badgeColor: nil,
                    badgeAction: badgeAction,
                    badgePayload: badgePayload,
                    badgeA11y: badgeText.isEmpty ? "" : "\(fromText), \(badgeText)"
                ))

                if let commission = tx.starrefCommissionPermille, tx.count.amount.value > 0, tx.flags.contains(.isStarGiftResale) {
                    rows.append(plainRow(id: "resaleCommission", left: L.star.transactionCommission, right: "\(commission.decemial.string)%"))
                }

                if let starrefPeer = state.starrefPeer, tx.paidMessageCount == nil, !tx.flags.contains(.isStarGiftResale) {
                    let refLabel = L.star.transactionMiniApp
                    let refName = starrefPeer._asPeer().compactDisplayTitle
                    let refLink = "peer:\(starrefPeer.id.toInt64())"
                    let refAttr = NSAttributedString.initialize(string: refName, color: theme.colors.accentIcon, font: .medium(.text))
                    rows.append(TableRowModel(
                        id: "starrefPeer",
                        leftText: refLabel,
                        rightText: refAttr,
                        rightSpans: .list([.record(["text": .string(refName), "weight": .string("medium"), "color": .string("accent"), "link": .string(refLink)])]),
                        rightLines: 1,
                        icon: "starTxPeer:\(starrefPeer.id.toInt64()):20",
                        iconSize: 20,
                        iconFill: false,
                        badgeText: "",
                        badgeColor: nil,
                        badgeAction: "",
                        badgePayload: "",
                        badgeA11y: ""
                    ))
                    if let commission = tx.starrefCommissionPermille {
                        rows.append(plainRow(id: "commission", left: L.star.transactionCommission, right: "\(commission.decemial.string)%"))
                    }
                }

                if let messageId = tx.paidMessageId, let paidPeer = state.paidPeer {
                    let link: String
                    if let address = paidPeer.addressName {
                        link = context.meUrlDisplayPrefix + "\(address)/\(messageId.id)"
                    } else {
                        link = context.meUrlDisplayPrefix + "c/\(paidPeer.id.id._internalGetInt64Value())/\(messageId.id)"
                    }
                    let left = tx.flags.contains(.isReaction) ? L.star.transactionReactionId : L.star.transactionMessageId
                    let attr = NSAttributedString.initialize(string: link, color: theme.colors.accent, font: .normal(.text))
                    rows.append(TableRowModel(
                        id: "messageId",
                        leftText: left,
                        rightText: attr,
                        rightSpans: .list([.record(["text": .string(link), "color": .string("accent"), "link": .string(link)])]),
                        rightLines: 0,
                        icon: "",
                        iconSize: 20,
                        iconFill: false,
                        badgeText: "",
                        badgeColor: nil,
                        badgeAction: "",
                        badgePayload: "",
                        badgeA11y: ""
                    ))
                }
            } else if tx.flags.contains(.isGift), purpose != .unavailableGift {
                let left = L.star.transactionFrom
                let unknown = L.star.transactionUnknwonUser
                let attr = NSAttributedString.initialize(string: unknown, color: theme.colors.text, font: .medium(.text))
                rows.append(TableRowModel(
                    id: "anonymous",
                    leftText: left,
                    rightText: attr,
                    rightSpans: .list([.record(["text": .string(unknown), "weight": .string("medium"), "color": .string("text")])]),
                    rightLines: 1,
                    icon: "icon.starTxAnonymous",
                    iconSize: 20,
                    iconFill: false,
                    badgeText: "",
                    badgeColor: nil,
                    badgeAction: "",
                    badgePayload: "",
                    badgeA11y: ""
                ))
            }

            if !tx.id.isEmpty, tx.giveawayMessageId == nil {
                let idDisplay = tx.id.prefixWithDots(30, mode: .middle)
                let idTarget = "copy:" + String(decoding: tx.id.utf16.prefix(16_384), as: UTF16.self)
                let left = L.star.transactionId
                let idAttr = NSAttributedString(string: idDisplay, attributes: [.font: NSFont.code(.text), .foregroundColor: theme.colors.text])
                rows.append(TableRowModel(
                    id: "txId",
                    leftText: left,
                    rightText: idAttr,
                    rightSpans: .list([.record(["text": .string(idDisplay), "mono": .bool(true), "color": .string("text"), "link": .string(idTarget)])]),
                    rightLines: 0,
                    icon: "",
                    iconSize: 20,
                    iconFill: false,
                    badgeText: "",
                    badgeColor: nil,
                    badgeAction: "",
                    badgePayload: "",
                    badgeA11y: ""
                ))

                if let transactionUrl = tx.transactionUrl {
                    let urlDisplay = transactionUrl.prefixWithDots(40)
                    let urlTarget = String(decoding: transactionUrl.utf16.prefix(16_384), as: UTF16.self)
                    let urlLeft = L.star.transactionTransactionUrl
                    let urlAttr = NSAttributedString(string: urlDisplay, attributes: [.font: NSFont.normal(.text), .foregroundColor: theme.colors.link])
                    rows.append(TableRowModel(
                        id: "txUrl",
                        leftText: urlLeft,
                        rightText: urlAttr,
                        rightSpans: .list([.record(["text": .string(urlDisplay), "color": .string("link"), "link": .string(urlTarget)])]),
                        rightLines: 0,
                        icon: "",
                        iconSize: 20,
                        iconFill: false,
                        badgeText: "",
                        badgeColor: nil,
                        badgeAction: "",
                        badgePayload: "",
                        badgeA11y: ""
                    ))
                }
            }

            if tx.giveawayMessageId != nil {
                rows.append(plainRow(id: "giveawayGift", left: L.star.transactionGift, right: L.star.listItemCount(Int(tx.count.amount.value))))
                rows.append(plainRow(id: "giveawayReason", left: L.star.transactionReason, right: L.star.transactionReasonGiveaway))
            }

            if purpose != .unavailableGift {
                var date = stringForFullDate(timestamp: tx.date)
                if let status = tx.outgoingTonStatus {
                    date += " — \(status)"
                }
                rows.append(plainRow(id: "date", left: L.star.transactionDate, right: date))
            }

            switch purpose {
            case .unavailableGift:
                if let gift = tx.starGift?.generic {
                    if let soldOut = gift.soldOut {
                        rows.append(plainRow(id: "firstSale", left: L.star.transactionFirstSale, right: stringForFullDate(timestamp: soldOut.firstSale)))
                        rows.append(plainRow(id: "lastSale", left: L.star.transactionLastSale, right: stringForFullDate(timestamp: soldOut.lastSale)))
                    }
                    rows.append(plainRow(id: "value", left: L.star.transactionValue, right: gift.price.formattedWithSeparator, icon: "icon.starCurrency", iconSize: 18, iconFill: true))
                }
            case let .starGift(gift, _, text, entities, _, _, _, _, upgraded, _, _, _, _, _, _, _, _, _, _, _, _, _, _, upgradeStars):
                if let generic = gift.generic, !upgraded {
                    var giftValue = generic.price
                    if let upgradeStars, upgradeStars > 0 {
                        giftValue += upgradeStars
                    }
                    let convertBadge = convertStarsAmount.map { L.star.transactionSaleFor(Int($0)) } ?? ""
                    rows.append(plainRow(
                        id: "value",
                        left: L.star.transactionValue,
                        right: giftValue.formattedWithSeparator,
                        icon: "icon.starCurrency",
                        iconSize: 18,
                        iconFill: true,
                        badgeText: convertBadge,
                        badgeAction: convertBadge.isEmpty ? "" : "convertStars"
                    ))

                    if let availability = generic.availability {
                        rows.append(plainRow(
                            id: "availability",
                            left: L.star.transactionAvailability,
                            right: L.star.transactionAvailabilityOfLeft(Int(availability.remains).formattedWithSeparator, Int(availability.total).formattedWithSeparator)
                        ))
                    }

                    if savedToProfile, case let .peer(p) = tx.peer, context.peerId == p.id || p._asPeer().groupAccess.canManageGifts {
                        rows.append(plainRow(
                            id: "visibility",
                            left: L.star.transactionVisibility,
                            right: L.star.transactionVisibilityInfo,
                            badgeText: L.star.transactionVisibilityHide,
                            badgeAction: "displayOnMyPage"
                        ))
                    }
                }

                if case let .unique(unique) = gift {
                    for (idx, attr) in unique.attributes.enumerated() {
                        switch attr {
                        case let .model(name, _, rarity, _):
                            rows.append(plainRow(id: "attr.model.\(idx)", left: L.gift.uniqueModel, right: name, badgeText: rarity.badgeText, badgeColor: rarity.badgeColor))
                        case let .pattern(name, _, rarity):
                            rows.append(plainRow(id: "attr.pattern.\(idx)", left: L.gift.uniqueSymbol, right: name, badgeText: rarity.badgeText, badgeColor: rarity.badgeColor))
                        case let .backdrop(name, _, _, _, _, _, rarity):
                            rows.append(plainRow(id: "attr.backdrop.\(idx)", left: L.gift.uniqueBackdrop, right: name, badgeText: rarity.badgeText, badgeColor: rarity.badgeColor))
                        default:
                            break
                        }
                    }
                    rows.append(plainRow(
                        id: "availability",
                        left: L.star.transactionAvailability,
                        right: L.star.transactionGiftUpgradeIssued(Int(unique.availability.issued).formattedWithSeparator, Int(unique.availability.total).formattedWithSeparator)
                    ))
                }

                if gift.generic?.upgradeStars != nil, !purpose.isUpgraded, tx.count.amount.value > 0 {
                    let showStatus: Bool
                    if let owner = state.ownerPeer, owner.id == context.peerId || owner._asPeer().groupAccess.isCreator {
                        showStatus = true
                    } else if case let .peer(p) = tx.peer, p._asPeer().groupAccess.isCreator {
                        showStatus = true
                    } else {
                        showStatus = false
                    }
                    if showStatus {
                        rows.append(plainRow(id: "status", left: L.gift.viewStatus, right: L.gift.viewStatusNonUnique))
                    }
                }

                if let text {
                    let attr = (AppActions.perform(.starsApplyMessageEntities, context, (entities ?? [], text, theme.fontSize, { _, _, _, _ in }, theme.colors.text, theme.colors.isDark, true)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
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
                    rows.append(TableRowModel(
                        id: "comment",
                        leftText: nil,
                        rightText: attr,
                        rightSpans: Self.spans(from: attr, linkColorToken: "link"),
                        rightLines: 0,
                        icon: "",
                        iconSize: 20,
                        iconFill: false,
                        badgeText: "",
                        badgeColor: nil,
                        badgeAction: "",
                        badgePayload: "",
                        badgeA11y: ""
                    ))
                }
            default:
                break
            }

            return rows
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

        private static func spans(from text: NSAttributedString, linkColorToken: String) -> Value {
            var out: [Value] = []
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
                let string = text.attributedSubstring(from: range).string
                guard !string.isEmpty else { return }
                var r: [String: Value] = ["text": .string(string)]
                if let font = attrs[.font] as? NSFont {
                    let w = fontWeight(font)
                    if w != "regular" { r["weight"] = .string(w) }
                    let sym = font.fontDescriptor.symbolicTraits
                    if sym.contains(.italic) { r["italic"] = .bool(true) }
                    if sym.contains(.monoSpace) || font.fontName.lowercased().contains("mono") { r["mono"] = .bool(true) }
                    if abs(font.pointSize - 13) > 0.1 { r["size"] = .double(Double(font.pointSize)) }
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
