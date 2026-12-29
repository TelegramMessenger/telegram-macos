import InputDataUI
import Foundation
import ChatCore
import ChatHistoryModel
import ChatMessageContent
import HostedRows
import InputTextView
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import PlatformServices; import Colors; import FoundationUtils
import ChatModeTypes

final class ChatCompactActionCardItem: ChatCompactPillCardItem, ChatLoomGiftStickerSource {
    enum Content {
        case suggestPhoto(ChatServicePayloads.SuggestPhotoData)
        case wallpaper(ChatServicePayloads.WallpaperData, telegram: TelegramWallpaper, forBoth: Bool)
        case setTheme(ChatServicePayloads.SetThemeData)
        case community(ChatServicePayloads.CommunityChangedData, peer: EngineRawPeer)
        case offer(StarGift.UniqueGift, facts: (Int32) -> [String: Value])
        case sharing
        case suggestedPost(String)
    }

    private struct Details {
        let kind: ChatLoomDrawnCard.Kind
        let plan: LoomRecord
        let text: ChatHostSelectableText?
        let buttons: [(region: String, label: ChatHostSelectableText)]

        var height: CGFloat { plan.dimension("height") + (text?.layoutSize.height ?? 0) }
        var ticks: Bool { plan["ticks"]?.isTruthy == true }
    }

    static let pictureSize: CGFloat = 100
    static let buttonHeight: CGFloat = 30
    static let openRegion = "open"
    static let cancelRegion = "cancel"

    let content: Content
    private var details: Details
    private var deadline: SwiftSignalKit.Timer?
    private var answered = false
    var stickerFile: TelegramMediaFile? { gift?.file }
    private(set) var uploadProgress: Float?
    private var uploadText: ChatHostSelectableText?
    private let uploadDisposable = MetaDisposable()

    static func isActionCard(_ action: TelegramMediaActionType) -> Bool {
        switch action {
        case .suggestedProfilePhoto(.some), .setChatWallpaper, .communityChanged(.some), .starGiftPurchaseOffer(.unique, _, _, _, _), .copyProtectionRequest, .suggestedPostApprovalStatus:
            return true
        case let .starGiftOnchainOffer(offer):
            return offer.gift.unique != nil
        case let .setChatTheme(chatTheme):
            if case let .gift(gift, _) = chatTheme { return gift.unique != nil }
            return false
        default:
            return false
        }
    }

    static func makeAction(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                           channelCommentButton: Bool? = nil) -> ChatCompactActionCardItem? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, isActionCard(media.action),
              ChatCompactRowHelpers.admitsServiceCard(message),
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        if let status = ChatServicePresentation.suggestedPost(media.action, in: message, accountPeerId: interaction.interactionContext.peerId) {
            return ChatCompactActionCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, content: .suggestedPost(status),
                                             pillText: nil, channelCommentButton: channelCommentButton)
        }
        let text = ChatTextComposer()
        guard let service = ChatServiceContent.make(message: message, media: media, interaction: interaction, context: interaction.interactionContext,
                                                    entry: entry, theme: presentation, text: text) else { return nil }
        let content: Content
        if let data = service.suggestPhotoData {
            content = .suggestPhoto(data)
        } else if let data = service.wallpaperData, case let .setChatWallpaper(telegram, forBoth) = media.action {
            content = .wallpaper(data, telegram: telegram, forBoth: forBoth)
        } else if let data = service.setThemeData {
            content = .setTheme(data)
        } else if let data = service.communityChangedData, let peer = message.peers[data.communityId] {
            content = .community(data, peer: peer)
        } else if let data = offer(media.action, message: message, context: interaction.interactionContext) {
            content = data
        } else if service.sharingRequest != nil {
            content = .sharing
        } else {
            return nil
        }
        ChatServiceContent.applyBoldMarkup(to: text)
        return ChatCompactActionCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, content: content,
                                         pillText: text.length > 0 ? text.spans(color: presentation.chatServiceItemTextColor) : nil, channelCommentButton: channelCommentButton)
    }

    private init?(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: EngineRawMessage,
                 content: Content, pillText: ChatTextSpans?, channelCommentButton: Bool?) {
        guard let details = Self.details(content, context: interaction.interactionContext, presentation: presentation) else { return nil }
        self.content = content
        self.details = details
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
        if case .wallpaper = content, message.id.namespace == Namespaces.Message.Local {
            uploadDisposable.set((interaction.interactionContext.account.pendingPeerMediaUploadManager.uploadProgress(messageId: message.id)
                                  |> deliverOnMainQueue).start(next: { [weak self] progress in
                self?.setUploadProgress(progress)
            }))
        }
        if details.ticks {
            deadline = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: { [weak self] in self?.updateOffer() }, queue: .mainQueue())
            deadline?.start()
        }
    }

    private static func details(_ content: Content, context: any AccountContextProtocol, presentation: TelegramPresentationTheme) -> Details? {
        let kind: ChatLoomDrawnCard.Kind
        var facts: [String: Value] = [:]
        switch content {
        case let .suggestPhoto(data):
            kind = .suggestPhoto
            facts["text"] = .string(data.text)
        case let .setTheme(data):
            kind = .setTheme
            facts["text"] = .string(data.text)
        case let .community(data, _):
            kind = .community
            facts["text"] = .string(data.text)
        case let .wallpaper(data, telegram, forBoth):
            kind = .wallpaper
            facts["incoming"] = .bool(data.isIncoming)
            facts["forBoth"] = .bool(forBoth)
            facts["installed"] = .bool(data.installed?.isBasicallyEqual(to: telegram) == true)
        case let .offer(_, offer):
            kind = .offer
            facts = offer(context.timestamp)
        case .sharing:
            kind = .copyProtection
        case let .suggestedPost(text):
            kind = .suggestPost
            facts["text"] = .string(text)
        }
        facts["kind"] = .string(kind.rawValue)
        facts["blur"] = .bool(!context.isLite(.blur) && presentation.shouldBlurService)
        guard case let .record(plan)? = stackPresentation.value("labels", [.record(facts)], slot: "layout"),
              let ink = ChatHistoryStatus.ink(plan["ink"], presentation) else { return nil }
        let buttons = (plan["buttons"]?.asList ?? []).compactMap { button -> (region: String, label: ChatHostSelectableText)? in
            guard case let .record(button) = button, let region = button["region"]?.asString, let title = ChatTextSpans(plan: button["title"], color: ink),
                  let label = ChatHostSelectableText(title, width: plan.dimension("buttonWidth"), lines: 1, alignment: .center, mode: .textView) else { return nil }
            return (region, label)
        }
        let color = presentation.chatServiceItemTextColor
        let text = plan["marked"]?.asString.map { ChatTextSpans(boldMarked: $0, color: color, font: .normal(.text), bold: .medium(.text)) } ?? ChatTextSpans(plan: plan["info"], color: color)
        return Details(kind: kind, plan: plan, text: text.flatMap { ChatHostSelectableText($0, width: plan.dimension("width"), alignment: .center, mode: .textView) }, buttons: buttons)
    }

    private static func offer(_ action: TelegramMediaActionType, message: EngineRawMessage, context: any AccountContextProtocol) -> Content? {
        let configuration = context.appConfiguration
        switch action {
        case let .starGiftPurchaseOffer(.unique(gift), amount, expireDate, isAccepted, isDeclined):
            let isTon = amount.currency == .ton
            var facts: [String: Value] = [
                "title": .string(gift.title), "number": .int(Int(gift.number)), "peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? ""),
                "ton": .bool(isTon), "value": .int(Int(amount.amount.value)), "incoming": .bool(message.effectivelyIncoming(context.peerId)),
                "accepted": .bool(isAccepted), "declined": .bool(isDeclined), "expires": .int(Int(expireDate)), "starsOnly": .bool(StarGift.UniqueGift.resaleOnlyForStars),
                "rate": .double(configuration.getGeneralValueDouble(isTon ? "ton_usd_rate" : "star_usd_rate", orElse: isTon ? 3 : 0.013)),
                "commission": .int(Int(configuration.getGeneralValue(isTon ? "ton_stargift_resale_commission_permille" : "stars_stargift_resale_commission_permille", orElse: 800)))
            ]
            facts["worth"] = gift.valueUsdAmount.map { .int(Int($0)) }
            return .offer(gift) { [facts] in facts.merging(["now": .int(Int($0))]) { $1 } }
        case let .starGiftOnchainOffer(offer):
            guard let gift = offer.displayedGift.unique, let card = StarGiftOnchainOfferCard(message: message), card.originalMessageId == nil else { return nil }
            let answers = AppActions.isRegistered(.starsResolveOnchainGiftOffer)
            return .offer(gift) { now in
                ["onchain": .bool(true), "title": .string(gift.title), "number": .int(Int(gift.number)), "value": .int(Int(offer.amount)), "buyer": .bool(offer.flags.contains(.buyer)),
                 "rate": .double(configuration.getGeneralValueDouble("ton_usd_rate", orElse: 0)), "status": .string(starGiftOnchainOfferDetails(offer, timestamp: now)),
                 "starsOnly": .bool(StarGift.UniqueGift.resaleOnlyForStars),
                 "answers": .bool(answers && card.allows(.accept, at: now)), "withdraws": .bool(answers && card.allows(.cancel, at: now)), "ticks": .bool(offer.expiresAt > now)]
            }
        default:
            return nil
        }
    }

    private func updateOffer() {
        guard let next = Self.details(content, context: context, presentation: presentation) else { return }
        if !next.ticks {
            deadline = nil
        }
        let previous = details
        guard next.text?.value.string != previous.text?.value.string || next.buttons.count != previous.buttons.count else { return }
        details = next
        if next.height != previous.height { noteHeightOfRow(animated: false) }
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    private func answerOffer(_ region: String) -> Bool {
        guard case let .offer(_, facts) = content, let message, buttonTitles[region] != nil else { return false }
        let context = self.context
        if let decision = ["review": StarGiftOnchainOfferDecision.accept, "decline": .decline, "withdraw": .cancel][region] {
            AppActions.perform(.starsResolveOnchainGiftOffer, context, (message.id, decision))
            return true
        }
        let accepts = region == "accept"
        guard case let .record(question)? = Self.stackPresentation.value("question", [.record(LoomRecord(facts(context.timestamp))), .bool(accepts)], slot: "layout"),
              let text = question["text"]?.asString, let ok = question["ok"]?.asString else { return false }
        LoomAppUI.ask(text, ok: ok, for: context.window) { answer in
            guard answer.ok else { return }
            _ = pendingToast(context.engine.payments.resolveStarGiftOffer(messageId: message.id, accept: accepts), for: context.window, cancellable: false)
                .startStandalone(error: { _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) })
        }
        return true
    }

    private func answerSharing(_ region: String) -> Bool {
        guard let message, buttonTitles[region] != nil, !answered, let media = message.media.first as? TelegramMediaAction,
              let plan = ChatServicePresentation.sharing(media.action, in: message, by: message.author?.displayTitle ?? "",
                                                         byAccount: message.author?.id == context.peerId, context: context) else { return false }
        let window = context.window
        guard case let .bool(enabled)? = plan[region] else {
            if let text = plan["text"]?.asString { LoomAppUI.toast(text, for: window) }
            return false
        }
        answered = true
        context.sayIfRefused(context.setCopyProtection(enabled, in: message.id.peerId, answering: message.id) |> deliverOnMainQueue |> afterNext { result in
            guard let text = Self.stackPresentation.value("answered", [.bool(enabled), .bool(result == .requested)], slot: "layout")?.asString else { return }
            LoomAppUI.toast(text, for: window)
        }, answered: { [weak self] in self?.answered = $0 })
        return true
    }

    deinit {
        uploadDisposable.dispose()
    }

    func setUploadProgress(_ progress: Float?) {
        guard progress != uploadProgress else { return }
        let previous = uploadProgress
        uploadProgress = progress
        if let progress, let previous, Int(progress * 100) == Int(previous * 100) { return }
        if let progress {
            let text = ChatTextSpans(boldMarked: L.chatService.uploadingWallpaper("\(Int(progress * 100))"), color: presentation.chatServiceItemTextColor,
                                     font: .normal(.short), bold: .medium(.short))
            uploadText = ChatHostSelectableText(text, width: cardWidth - 40, alignment: .center, mode: .textView, mayItems: true)
        } else {
            uploadText = nil
        }
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    func perform(_ region: String) -> Bool {
        switch region {
        case Self.openRegion: return open()
        case Self.cancelRegion:
            guard let message else { return false }
            context.account.pendingPeerMediaUploadManager.cancel(peerId: message.id.peerId)
            return true
        default:
            if case .sharing = content { return answerSharing(region) }
            return answerOffer(region)
        }
    }

    var buttonTitles: [String: String] {
        Dictionary(details.buttons.map { ($0.region, $0.label.value.string) }) { $1 }
    }

    private var gift: StarGift.UniqueGift? {
        switch content {
        case let .setTheme(data): return data.gift
        case let .offer(gift, _): return gift
        default: return nil
        }
    }

    var hasVideoPicture: Bool {
        if case let .suggestPhoto(data) = content { return data.image.videoRepresentations.last != nil }
        return false
    }

    override var cardWidth: CGFloat { details.plan.dimension("cardWidth") }

    override var cardHeight: CGFloat { details.height }

    override var accessibilityLabel: String? {
        ([pill?.label.value.string, details.text?.value.string].compactMap { $0 } + details.buttons.map(\.label.value.string)).joined(separator: ", ")
    }

    override var accessibilityCustomActions: [PlatformAccessibilityAction]? {
        details.buttons.map { button in
            PlatformAccessibilityAction(button.label.value.string) { [weak self] in self?.perform(button.region) ?? false }
        }
    }

    func open() -> Bool {
        guard let message else { return false }
        let context = self.context
        let interaction = chatInteraction
        switch content {
        case let .suggestPhoto(data):
            if data.isIncoming {
                ChatNavigationHooks.openPhotoEditor(context, data.image)
            } else {
                interaction.openGallery(message)
            }
        case .setTheme, .offer:
            guard let gift else { return false }
            if gift.flags.contains(.isBurned) {
                LoomAppUI.toast(L.chatService.giftUsedForCrafting, for: context.window)
            } else {
                showCollectibleGift(gift, context: context)
            }
        case let .wallpaper(data, telegram, forBoth):
            if data.isIncoming {
                if forBoth, data.installed?.isBasicallyEqual(to: telegram) == true {
                    _ = (context.engine.themes.revertChatWallpaper(peerId: message.id.peerId) |> deliverOnMainQueue).start(error: { _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) })
                } else {
                    LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": data.wallpaper, "source": WallpaperSource.message(message.id), "complete": { [weak interaction] (_: TelegramWallpaper?) in
                        interaction?.closeChatThemes()
                    }], window: context.window)
                }
            } else {
                interaction.setupChatThemes()
            }
        case let .community(data, _):
            AppActions.perform(.featureShowCommunityView, context, data.communityId)
        case .suggestedPost:
            guard let post = message.replyAttribute?.messageId else { return false }
            interaction.focusMessageId(nil, .init(messageId: post, string: nil), .CenterEmpty)
        case .sharing:
            return false
        }
        return true
    }

    private static let stackPresentation = ChatPresentationDocument("chat.action.card.presentation", bundle: .module)

    private static func metrics(_ text: ChatDrawnSelectableText?) -> Value {
        guard let text else { return .null }
        guard let size = ChatLoomDrawnRecord.measured(text) else { return .record([:]) }
        return .record(["w": .double(size.width), "h": .double(size.height)])
    }

    override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, let message else { return nil }
        let standsAlone = details.plan["standalone"]?.isTruthy == true
        var card = ChatLoomDrawnCard(kind: details.kind, families: .serviceCards)
        guard let frame = openCard(&card, kind: details.kind, width: width, radius: 20, background: !standsAlone) else { return nil }
        let facts: Value = .record([
            "kind": .string(details.kind.rawValue), "width": .double(frame.width), "side": .double(details.plan.dimension("picture")),
            "info": Self.metrics(details.text), "upload": Self.metrics(uploadText),
            "button": Self.metrics(details.buttons.first?.label), "buttons": .list(details.buttons.map { Self.metrics($0.label) }), "buttonHeight": .double(Self.buttonHeight)
        ])
        guard case let .record(layout)? = Self.stackPresentation.value("place", [facts], slot: "layout"),
              let picture = ChatHistoryStatus.rect(layout["picture"]) else { return nil }
        let size = CGSize(width: Self.pictureSize, height: Self.pictureSize)
        let corners = LoomImageOptions(radius: Self.pictureSize / 2)
        switch content {
        case let .suggestPhoto(data):
            let image = data.image
            guard let representation = image.representationForDisplayAtSize(PixelDimensions(640, 640)) else {
                card.add(.shimmer(picture, background: presentation.colors.grayForeground, radius: Self.pictureSize / 2))
                break
            }
            let arguments = TransformImageArguments(corners: corners, imageSize: representation.dimensions.size, boundingSize: size)
            let account = context.account
            let reference = ImageMediaReference.message(message: MessageReference(message), media: image)
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)actionphoto:\(image.imageId.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                                 .transform(signal: { scale in
                                                     chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
                                                 }, arguments: arguments))
            card.add(.imageSource(name, picture))
            if image.videoRepresentations.last != nil {
                card.add(.media("\(ChatLoomDrawnCard.suggestedPhotoVideoPrefix)\(image.imageId.id)", picture))
            }
        case .setTheme, .offer:
            if let gift, let name = ChatLoomDrawnWebpageMedia.giftName(gift, style: .item(giftCenterY: picture.height / 2, cornerRadius: 20), context: context) {
                card.add(.imageSource(name, picture))
            }
            if let file = stickerFile {
                let sticker = CGRect(x: picture.midX - 25, y: picture.midY - 25, width: 50, height: 50)
                card.add(.media("gift.sticker.\(ChatCompactRowHelpers.mediaRevision(file.fileId))", sticker))
            }
        case let .community(data, peer):
            let name = ChatLoomDrawnRichImages.avatar(peer, token: "community_\(data.communityId.toInt64())", font: .avatar(.huge))
            card.add(.imageSource(name, picture))
        case let .wallpaper(data, _, _):
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: size)
            let context = self.context
            let palette = presentation.colors
            let wallpaper = data.wallpaper
            let name = ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)actionwallpaper:\(message.id.peerId.toInt64())_\(message.id.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments)):\(palette.isDark)",
                                                 .transform(signal: { scale in
                                                     wallpaperPreview(accountContext: context, palette: palette, wallpaper: wallpaper, scale: scale)
                                                 }, arguments: arguments))
            card.add(.imageSource(name, picture))
        case .sharing, .suggestedPost:
            break
        }

        let openFrame = CGRect(origin: .zero, size: frame.size)
        if let ring = ChatHistoryStatus.rect(layout["progress"]) {
            guard let progress = uploadProgress, let uploadText, let textFrame = ChatHistoryStatus.rect(layout["text"]) else { return nil }
            card.add(.radial(ring, progress: Double(progress), background: .blackTransparent, foreground: .white))
            card.add(.text(uploadText, textFrame.origin))
            card.tapRegion(Self.openRegion, frame: openFrame)
            card.tapRegion(Self.cancelRegion, frame: ring)
            return card
        }

        if let info = details.text {
            guard let textFrame = ChatHistoryStatus.rect(layout["text"]) else { return nil }
            card.add(.text(info, textFrame.origin))
        }
        if !standsAlone { card.tapRegion(Self.openRegion, frame: openFrame) }
        let service = presentation.chatServiceItemColor
        let color = !shouldBlurService ? presentation.colors.accent : standsAlone ? service : service.withAlphaComponent(0.5)
        for (button, place) in zip(details.buttons, layout["buttons"]?.asList ?? [.record(layout)]) {
            guard case let .record(place) = place, let frame = ChatHistoryStatus.rect(place["button"]), let label = ChatHistoryStatus.rect(place["label"]),
                  let radius = place["radius"]?.asFiniteDouble else { return nil }
            card.add(.fill(frame, color, radius: radius))
            card.add(.text(button.label, label.origin))
            if button.region != Self.openRegion { card.tapRegion(button.region, frame: frame) }
        }
        return card
    }
}

final class ChatLoomDrawnActionVideoLayer: LoomSlotArtwork {
    private let item: () -> HostedRowItem?
    private var surface: MediaPlayerSurface?
    private var player: MediaPlayer?
    private var videoId: EngineRawMediaResourceId?
    private var wantsPlaying = false

    init(item: @escaping () -> HostedRowItem?) {
        self.item = item
        super.init(visibleAncestor: "suggested-photo-video-viewport")
    }

    deinit { player?.pause() }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard let item = item() as? ChatCompactActionCardItem, case let .suggestPhoto(data) = item.content, let video = data.image.videoRepresentations.last,
              !LockdownContentPolicy.restrictsAutomaticMedia, let message = item.message else {
            removePlayer()
            return
        }
        let bounds = CGRect(origin: .zero, size: size)
        surface?.bounds = bounds
        guard videoId != video.resource.id else { return }
        removePlayer()
        videoId = video.resource.id
        let context = item.context
        let peer = item.chatInteraction.peer.flatMap { PeerReference($0) }
        let reference: MediaResourceReference = peer.map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource)
        let surface = MediaPlayerSurface(hidesUntilReady: true)
        surface.preventsCapture = ChatCompactRowHelpers.mediaProtected(message, cachedData: item.chatInteraction.presentation.cachedData)
        surface.setVideoLayerGravity(.resizeAspectFill)
        surface.layer.isHidden = !wantsPlaying
        surface.bounds = bounds
        layer.addSublayer(surface.layer)
        let player = MediaPlayer(engine: context.engine, userLocation: .peer(message.id.peerId), userContentType: .avatar, reference: reference, streamable: true,
                                 video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        if let start = video.startTimestamp { player.seek(timestamp: start) }
        player.attachPlayerSurface(surface)
        self.surface = surface
        self.player = player
        if wantsPlaying { player.play() }
    }

    override func playbackChanged() {
        let playing = isPlayable && (host?.hostWindow.map { !$0.canBecomeKey || $0.isKeyWindow } ?? false)
        guard playing != wantsPlaying else { return }
        wantsPlaying = playing
        surface?.layer.isHidden = !playing
        if playing { player?.play() } else { player?.pause() }
    }

    private func removePlayer() {
        player?.pause()
        surface?.layer.removeFromSuperlayer()
        surface = nil
        player = nil
        videoId = nil
    }
}

enum ChatLoomDrawnActionMedia {
    static func layer(token: String, item: @escaping () -> HostedRowItem?) -> LoomHostedLayer? {
        guard token.hasPrefix(ChatLoomDrawnCard.suggestedPhotoVideoPrefix),
              let card = item() as? ChatCompactActionCardItem, card.hasVideoPicture else { return nil }
        return ChatLoomDrawnActionVideoLayer(item: item)
    }
}
