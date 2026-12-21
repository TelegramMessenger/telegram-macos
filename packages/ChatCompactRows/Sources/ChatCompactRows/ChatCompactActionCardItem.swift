import InputDataUI
import Cocoa
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import HostedRows
import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaPlayer
import TelegramTheme
import TelegramUtils
import LoomAppKit; import Colors; import FoundationUtils
import ChatModeTypes

public final class ChatCompactActionCardItem: ChatCompactPillCardItem, ChatLoomGiftStickerSource {
    public enum Content {
        case suggestPhoto(ChatServicePayloads.SuggestPhotoData)
        case wallpaper(ChatServicePayloads.WallpaperData, telegram: TelegramWallpaper, forBoth: Bool)
        case setTheme(ChatServicePayloads.SetThemeData)
        case community(ChatServicePayloads.CommunityChangedData, peer: Peer)
    }

    public static let cardWidthValue: CGFloat = 200
    public static let pictureSize: CGFloat = 100
    public static let buttonHeight: CGFloat = 30
    public static let openRegion = "open"
    public static let cancelRegion = "cancel"

    public let content: Content
    public let buttonText: ChatHostSelectableText
    private let cardDetails: (kind: ChatLoomDrawnCard.Kind, picture: CGFloat, text: ChatHostSelectableText?, height: CGFloat)
    public private(set) var stickerFile: TelegramMediaFile?
    public private(set) var uploadProgress: Float?
    private var uploadText: ChatHostSelectableText?
    private let uploadDisposable = MetaDisposable()

    public static func isActionCard(_ action: TelegramMediaActionType) -> Bool {
        switch action {
        case .suggestedProfilePhoto(.some), .setChatWallpaper, .communityChanged(.some):
            return true
        case let .setChatTheme(chatTheme):
            if case let .gift(gift, _) = chatTheme { return gift.unique != nil }
            return false
        default:
            return false
        }
    }

    public static func makeAction(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                           channelCommentButton: Bool? = nil) -> ChatCompactActionCardItem? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, isActionCard(media.action),
              ChatCompactRowHelpers.admitsServiceCard(message),
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = ChatTextComposer()
        guard let service = ChatCompactRowsHooks.shared.makeServiceContent(message, media, interaction, interaction.interactionContext,
                                                    entry, presentation, text) else { return nil }
        let content: Content
        if let data = service.suggestPhotoData {
            content = .suggestPhoto(data)
        } else if let data = service.wallpaperData, case let .setChatWallpaper(telegram, forBoth) = media.action {
            content = .wallpaper(data, telegram: telegram, forBoth: forBoth)
        } else if let data = service.setThemeData {
            content = .setTheme(data)
        } else if let data = service.communityChangedData, let peer = message.peers[data.communityId] {
            content = .community(data, peer: peer)
        } else {
            return nil
        }
        ChatCompactRowsHooks.shared.applyBoldMarkup(text)
        return ChatCompactActionCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, content: content,
                                         pillText: text.length > 0 ? text.spans(color: presentation.chatServiceItemTextColor) : nil, channelCommentButton: channelCommentButton)
    }

    private init?(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 content: Content, pillText: ChatTextSpans?, channelCommentButton: Bool?) {
        self.content = content
        if case let .setTheme(data) = content { self.stickerFile = data.gift.file }
        let blur = !interaction.interactionContext.isLite(.blur) && presentation.shouldBlurService
        let kind: ChatLoomDrawnCard.Kind
        var facts: [String: Value] = ["blur": .bool(blur)]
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
        }
        facts["kind"] = .string(kind.rawValue)
        guard case let .record(plan)? = Self.stackPresentation.value("labels", [.record(facts)], slot: "layout"),
              let ink = ChatHistoryStatus.ink(plan["ink"], presentation),
              let button = ChatTextSpans(plan: plan["button"], color: ink),
              let label = ChatHostSelectableText(button, width: .greatestFiniteMagnitude, lines: 1, alignment: .center, mode: .textView) else { return nil }
        self.buttonText = label
        let info = ChatTextSpans(plan: plan["info"], color: presentation.chatServiceItemTextColor).flatMap {
            ChatHostSelectableText($0, width: plan.dimension("width"), alignment: .center, mode: .textView)
        }
        self.cardDetails = (kind, plan.dimension("picture"), info, plan.dimension("height") + (info?.layoutSize.height ?? 0))
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
        if case .wallpaper = content, message.id.namespace == Namespaces.Message.Local {
            uploadDisposable.set((interaction.interactionContext.account.pendingPeerMediaUploadManager.uploadProgress(messageId: message.id)
                                  |> deliverOnMainQueue).start(next: { [weak self] progress in
                self?.setUploadProgress(progress)
            }))
        }
    }

    deinit {
        uploadDisposable.dispose()
    }

    public func setUploadProgress(_ progress: Float?) {
        guard progress != uploadProgress else { return }
        let previous = uploadProgress
        uploadProgress = progress
        if let progress, let previous, Int(progress * 100) == Int(previous * 100) { return }
        if let progress {
            let text = ChatTextSpans(boldMarked: L.chatService.uploadingWallpaper("\(Int(progress * 100))"), color: presentation.chatServiceItemTextColor,
                                     font: .normal(.short), bold: .medium(.short))
            uploadText = ChatHostSelectableText(text, width: Self.cardWidthValue - 40, alignment: .center, mode: .textView, mayItems: true)
        } else {
            uploadText = nil
        }
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    public func perform(_ region: String) -> Bool {
        switch region {
        case Self.openRegion: return open()
        case Self.cancelRegion:
            guard let message else { return false }
            context.account.pendingPeerMediaUploadManager.cancel(peerId: message.id.peerId)
            return true
        default: return false
        }
    }

    public var hasVideoPicture: Bool {
        if case let .suggestPhoto(data) = content { return data.image.videoRepresentations.last != nil }
        return false
    }

    public override var cardWidth: CGFloat { Self.cardWidthValue }

    public override var cardHeight: CGFloat { cardDetails.height }

    public override var accessibilityLabel: String? {
        [pill?.label.value.string, cardDetails.text?.value.string, buttonText.value.string].compactMap { $0 }.joined(separator: ", ")
    }

    public func open() -> Bool {
        guard let message else { return false }
        let context = self.context
        let interaction = chatInteraction
        switch content {
        case let .suggestPhoto(data):
            if data.isIncoming {
                ChatNavigationHooks.shared.openPhotoEditor(context, data.image)
            } else {
                ChatCompactRowsHooks.shared.showChatGallery(context, message, nil, nil, .alone, interaction.mode, interaction.chatLocation, nil,
                                interaction.presentation.cachedData, interaction.captureAnalyticsContext())
            }
        case let .setTheme(data):
            if data.gift.flags.contains(.isBurned) {
                LoomAppUI.toast(L.chatService.giftUsedForCrafting, for: context.window)
            } else {
                ChatNavigationHooks.shared.showCollectibleGift(context, data.gift, nil, nil, false, nil)
            }
        case let .wallpaper(data, telegram, forBoth):
            if data.isIncoming {
                if forBoth, data.installed?.isBasicallyEqual(to: telegram) == true {
                    _ = context.engine.themes.revertChatWallpaper(peerId: message.id.peerId).start()
                } else {
                    ChatNavigationHooks.shared.showWallpaperPreview(context, data.wallpaper, message.id, { [weak interaction] in
                        interaction?.closeChatThemes()
                    }, context.window)
                }
            } else {
                interaction.setupChatThemes()
            }
        case let .community(data, _):
            AppActions.perform(.featureShowCommunityView, context, data.communityId)
        }
        return true
    }

    private static let stackPresentation = ChatPresentationDocument("chat.action.card.presentation", bundle: .module)

    private static func metrics(_ text: ChatDrawnSelectableText?) -> Value {
        guard let text else { return .null }
        guard let size = ChatLoomDrawnRecord.measured(text) else { return .record([:]) }
        return .record(["w": .double(size.width), "h": .double(size.height)])
    }

    public override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, let message else { return nil }
        let details = cardDetails
        var card = ChatLoomDrawnCard(kind: details.kind, families: .serviceCards)
        guard let frame = openCard(&card, kind: details.kind, width: width, radius: 20) else { return nil }
        let facts: Value = .record([
            "kind": .string(details.kind.rawValue), "width": .double(frame.width), "side": .double(details.picture),
            "info": Self.metrics(details.text), "upload": Self.metrics(uploadText),
            "button": Self.metrics(buttonText), "buttonHeight": .double(Self.buttonHeight)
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
        case let .setTheme(data):
            if let name = ChatLoomDrawnWebpageMedia.giftName(data.gift, style: .item(giftCenterY: picture.height / 2, cornerRadius: 20), context: context) {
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
                                                     wallpaperPreview(accountContext: context, palette: palette, wallpaper: wallpaper, mode: .thumbnail, scale: scale)
                                                 }, arguments: arguments))
            card.add(.imageSource(name, picture))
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
        guard let button = ChatHistoryStatus.rect(layout["button"]), let label = ChatHistoryStatus.rect(layout["label"]),
              let radius = layout["radius"]?.asFiniteDouble else { return nil }
        let color = shouldBlurService ? presentation.chatServiceItemColor.withAlphaComponent(0.5) : presentation.colors.accent
        card.add(.fill(button, color, radius: radius))
        card.add(.text(buttonText, label.origin))
        card.tapRegion(Self.openRegion, frame: openFrame)
        return card
    }
}

final class ChatLoomDrawnActionVideoLayer: LoomHostedLayer {
    let layer = CALayer()
    let playsMedia = true
    let playbackVisibleAncestorID: String? = "suggested-photo-video-viewport"
    private let item: () -> HostedRowItem?
    private weak var hostView: NSView?
    private var surface: MediaPlayerSurface?
    private var player: MediaPlayer?
    private var videoId: MediaResourceId?
    private var wantsPlaying = false
    private let statusDisposable = MetaDisposable()

    init(item: @escaping () -> HostedRowItem?) {
        self.item = item
    }

    deinit {
        statusDisposable.dispose()
        player?.pause()
    }

    func hosted(in view: NSView?) {
        hostView = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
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
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 0), partialReference: nil, resource: video.resource, previewRepresentations: data.image.representations,
                                     videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: video.resource.size, attributes: [], alternativeRepresentations: [])
        let reference: MediaResourceReference
        if let peer = item.chatInteraction.peer, let peerReference = PeerReference(peer) {
            reference = .avatar(peer: peerReference, resource: file.resource)
        } else {
            reference = .standalone(resource: file.resource)
        }
        let surface = MediaPlayerSurface()
        surface.preventsCapture = ChatCompactRowHelpers.mediaProtected(message, cachedData: item.chatInteraction.presentation.cachedData)
        surface.setVideoLayerGravity(.resizeAspectFill)
        surface.layer.opacity = 0
        surface.bounds = bounds
        layer.addSublayer(surface.layer)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(message.id.peerId), userContentType: .avatar, reference: reference, streamable: true,
                                 video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.actionAtEnd = .loop(nil)
        if let start = video.startTimestamp { player.seek(timestamp: start) }
        player.attachPlayerSurface(surface)
        self.surface = surface
        self.player = player
        statusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            if case .playing = status.status { self?.surface?.layer.opacity = 1 }
        }))
        if wantsPlaying { player.play() }
    }

    func setPlayable(_ visible: Bool) {
        let playing = visible && (hostView?.window.map { !$0.canBecomeKey || $0.isKeyWindow } ?? false)
        guard playing != wantsPlaying else { return }
        wantsPlaying = playing
        if playing { player?.play() } else { player?.pause() }
    }

    private func removePlayer() {
        statusDisposable.set(nil)
        player?.pause()
        surface?.layer.removeFromSuperlayer()
        surface = nil
        player = nil
        videoId = nil
    }
}

public enum ChatLoomDrawnActionMedia {
    public static func layer(token: String, item: @escaping () -> HostedRowItem?) -> LoomHostedLayer? {
        guard token.hasPrefix(ChatLoomDrawnCard.suggestedPhotoVideoPrefix),
              let card = item() as? ChatCompactActionCardItem, card.hasVideoPicture else { return nil }
        return ChatLoomDrawnActionVideoLayer(item: item)
    }
}
