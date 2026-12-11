import Cocoa
import ChatHistoryModel
import HostedRows
import InputDataUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaPlayer
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatCompactActionCardItem: ChatCompactPillCardItem, ChatLoomGiftStickerSource {
    enum Content {
        case suggestPhoto(ChatServicePayloads.SuggestPhotoData)
        case wallpaper(ChatServicePayloads.WallpaperData, telegram: TelegramWallpaper, forBoth: Bool)
        case setTheme(ChatServicePayloads.SetThemeData)
        case community(ChatServicePayloads.CommunityChangedData, peer: Peer)
    }

    static let cardWidthValue: CGFloat = 200
    static let pictureSize: CGFloat = 100
    static let buttonHeight: CGFloat = 30
    static let openRegion = "open"
    static let cancelRegion = "cancel"

    let content: Content
    let buttonText: TextViewLayout
    private(set) var stickerFile: TelegramMediaFile?
    private(set) var uploadProgress: Float?
    private var uploadText: TextViewLayout?
    private let uploadDisposable = MetaDisposable()

    static func isActionCard(_ action: TelegramMediaActionType) -> Bool {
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

    static func makeAction(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                           channelCommentButton: Bool? = nil) -> ChatCompactActionCardItem? {
        guard case let .MessageEntry(message, _, _, renderType, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, isActionCard(media.action),
              renderType == .bubble || renderType == .list,
              message.forwardInfo == nil, message.adAttribute == nil, message.htmlBubbleState == nil,
              !message.flags.contains(.Unsent), !message.flags.contains(.Failed),
              message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil,
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = NSMutableAttributedString()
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
        } else {
            return nil
        }
        ChatServiceContent.applyBoldMarkup(to: text)
        return ChatCompactActionCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, content: content,
                                         pillText: text.length > 0 ? NSAttributedString(attributedString: text) : nil, channelCommentButton: channelCommentButton)
    }

    static func buttonTitle(_ content: Content) -> String {
        switch content {
        case .suggestPhoto:
            return L.chatService.suggestView
        case .setTheme:
            return L.chat.serviceSetThemeButtonView
        case .community:
            return L.alert.view
        case let .wallpaper(data, telegram, forBoth):
            if data.isIncoming {
                return forBoth && data.installed?.isBasicallyEqual(to: telegram) == true ? L.chatService.removeBackground : L.chatService.viewBackground
            }
            return L.chatService.updateBackground
        }
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 content: Content, pillText: NSAttributedString?, channelCommentButton: Bool?) {
        self.content = content
        if case let .setTheme(data) = content { self.stickerFile = data.gift.file }
        let blur = !interaction.interactionContext.isLite(.blur) && presentation.shouldBlurService
        let color: NSColor = blur ? .white : presentation.colors.underSelectedColor
        let button = TextViewLayout(.initialize(string: Self.buttonTitle(content), color: color, font: .normal(.text)), maximumNumberOfLines: 1, alignment: .center)
        button.measure(width: .greatestFiniteMagnitude)
        self.buttonText = button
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

    func setUploadProgress(_ progress: Float?) {
        guard progress != uploadProgress else { return }
        let previous = uploadProgress
        uploadProgress = progress
        if let progress, let previous, Int(progress * 100) == Int(previous * 100) { return }
        if let progress {
            let text = NSMutableAttributedString()
            _ = text.append(string: L.chatService.uploadingWallpaper("\(Int(progress * 100))"), color: presentation.chatServiceItemTextColor, font: .normal(.short))
            text.detectBoldColorInString(with: .medium(.short))
            let layout = TextViewLayout(text, alignment: .center)
            layout.measure(width: Self.cardWidthValue - 40)
            uploadText = layout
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
        default: return false
        }
    }

    var hasVideoPicture: Bool {
        if case let .suggestPhoto(data) = content { return data.image.videoRepresentations.last != nil }
        return false
    }

    override var cardWidth: CGFloat { Self.cardWidthValue }

    var infoTextHeight: CGFloat { infoText?.layoutSize.height ?? 0 }

    private var infoText: TextViewLayout? {
        switch content {
        case let .suggestPhoto(data): return data.text
        case let .setTheme(data): return data.text
        case let .community(data, _): return data.text
        case .wallpaper: return nil
        }
    }

    override var cardHeight: CGFloat {
        switch content {
        case let .suggestPhoto(data): return data.height
        case let .wallpaper(data, _, _): return data.height
        case let .setTheme(data): return data.height
        case let .community(data, _): return data.height
        }
    }

    override var accessibilityLabel: String? {
        [pill?.attributedString.string, infoText?.attributedString.string, buttonText.attributedString.string].compactMap { $0 }.joined(separator: ", ")
    }

    func open() -> Bool {
        guard let message else { return false }
        let context = self.context
        let interaction = chatInteraction
        switch content {
        case let .suggestPhoto(data):
            if data.isIncoming {
                ChatNavigationHooks.shared.openPhotoEditor(context, data.image)
            } else {
                showChatGallery(context: context, message: message, nil, nil, type: .alone, chatMode: interaction.mode, chatLocation: interaction.chatLocation,
                                cachedPeerData: interaction.presentation.cachedData, analyticsContext: interaction.captureAnalyticsContext())
            }
        case let .setTheme(data):
            if data.gift.flags.contains(.isBurned) {
                showModalText(for: context.window, text: L.chatService.giftUsedForCrafting)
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

    private func pictureName() -> String? {
        let size = CGSize(width: Self.pictureSize, height: Self.pictureSize)
        let corners = ImageCorners(radius: Self.pictureSize / 2)
        switch content {
        case let .suggestPhoto(data):
            guard let representation = data.image.representationForDisplayAtSize(PixelDimensions(640, 640)) else { return nil }
            let arguments = TransformImageArguments(corners: corners, imageSize: representation.dimensions.size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            let account = context.account
            let reference = ImageMediaReference.message(message: MessageReference(message!), media: data.image)
            let image = data.image
            return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)actionphoto:\(image.imageId.id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))",
                                              .transform(signal: { scale in
                                                  chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
                                              }, arguments: arguments))
        case .setTheme:
            return nil
        case let .community(data, peer):
            return ChatLoomDrawnRichImages.avatar(peer, token: "community_\(data.communityId.toInt64())", font: .avatar(.huge))
        case let .wallpaper(data, _, _):
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            let context = self.context
            let palette = presentation.colors
            let wallpaper = data.wallpaper
            return ChatLoomDrawnWebpage.store("\(ChatLoomDrawnWebpage.imagePrefix)actionwallpaper:\(message?.id.peerId.toInt64() ?? 0)_\(message?.id.id ?? 0):\(ChatLoomDrawnWebpage.argumentsToken(arguments)):\(palette.isDark)",
                                              .transform(signal: { scale in
                                                  wallpaperPreview(accountContext: context, palette: palette, wallpaper: wallpaper, mode: .thumbnail, scale: scale)
                                              }, arguments: arguments))
        }
    }

    override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0, message != nil else { return nil }
        let kind: ChatLoomDrawnCard.Kind
        switch content {
        case .suggestPhoto: kind = .suggestPhoto
        case .wallpaper: kind = .wallpaper
        case .setTheme: kind = .setTheme
        case .community: kind = .community
        }
        var card = ChatLoomDrawnCard(kind: kind, families: .serviceCards)
        guard let frame = openCard(&card, kind: kind, width: width, radius: 20) else { return nil }
        let side: CGFloat
        switch content {
        case .setTheme, .community: side = 80
        case .suggestPhoto, .wallpaper: side = Self.pictureSize
        }
        let picture = CGRect(x: floor((frame.width - side) / 2), y: 10, width: side, height: side)
        if case let .setTheme(data) = content {
            if let name = ChatLoomDrawnWebpageMedia.giftName(data.gift, style: .item(giftCenterY: side / 2, cornerRadius: 20), context: context) {
                card.add(.imageSource(name, picture))
            }
            if let file = stickerFile {
                let sticker = CGRect(x: picture.midX - 25, y: picture.midY - 25, width: 50, height: 50)
                card.add(.media("gift.sticker.\(ChatLoomDrawnEmptyPeerMedia.revision(file.fileId))", sticker))
            }
        } else if let name = pictureName() {
            card.add(.imageSource(name, picture))
            if case let .suggestPhoto(data) = content, data.image.videoRepresentations.last != nil {
                card.add(.media("action.video.\(data.image.imageId.id)", picture))
            }
        } else {
            card.add(.shimmer(picture, background: presentation.colors.grayForeground, radius: Self.pictureSize / 2))
        }
        if case .wallpaper = content, let progress = uploadProgress, let uploadText {
            let ring = CGRect(x: picture.midX - 20, y: picture.midY - 20, width: 40, height: 40)
            card.add(.radial(ring, progress: Double(progress), background: .blackTransparent, foreground: .white))
            guard let textSize = ChatLoomDrawnCard.measured(uploadText) else { return nil }
            let origin = CGPoint(x: floor((frame.width - textSize.width) / 2), y: picture.maxY + 10)
            guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: textSize)) else { return nil }
            card.add(.text(uploadText, origin))
            card.add(.tap(CGRect(x: 0, y: 0, width: frame.width, height: frame.height), Self.openRegion))
            card.region(Self.openRegion, CGRect(origin: .zero, size: frame.size))
            card.add(.tap(ring, Self.cancelRegion))
            card.region(Self.cancelRegion, ring)
            return card
        }
        var buttonTop = picture.maxY + 10
        if let info = infoText {
            guard let infoSize = ChatLoomDrawnCard.measured(info) else { return nil }
            let origin = CGPoint(x: floor((frame.width - infoSize.width) / 2), y: picture.maxY + 10)
            guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: infoSize)) else { return nil }
            card.add(.text(info, origin))
            buttonTop = origin.y + infoSize.height + 10
        }
        guard let labelSize = ChatLoomDrawnCard.measured(buttonText) else { return nil }
        let button = CGSize(width: ceil(labelSize.width) + 20, height: Self.buttonHeight)
        let buttonFrame = CGRect(x: floor((frame.width - button.width) / 2), y: buttonTop, width: button.width, height: button.height)
        guard ChatLoomDrawnCard.valid(buttonFrame) else { return nil }
        card.add(.fill(buttonFrame, shouldBlurService ? presentation.chatServiceItemColor.withAlphaComponent(0.5) : presentation.colors.accent, radius: button.height / 2))
        card.add(.text(buttonText, CGPoint(x: buttonFrame.minX + floor((button.width - labelSize.width) / 2), y: buttonFrame.minY + floor((button.height - labelSize.height) / 2))))
        let area = CGRect(origin: .zero, size: frame.size)
        card.add(.tap(area, Self.openRegion))
        card.region(Self.openRegion, area)
        return card
    }
}

final class ChatLoomDrawnActionVideoMedia: ChatLoomDrawnCardMediaContent {
    private let host = View(frame: .zero)
    private var surface: MediaPlayerSurface?
    private var player: MediaPlayer?
    private var videoId: MediaResourceId?
    private var wantsPlaying = false
    private let statusDisposable = MetaDisposable()

    init() {
        host.isEventLess = true
        host.backgroundColor = .clear
    }

    deinit {
        statusDisposable.dispose()
    }

    var view: NSView { host }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let item = item as? ChatCompactActionCardItem, case let .suggestPhoto(data) = item.content, let video = data.image.videoRepresentations.last,
              !LockdownContentPolicy.restrictsAutomaticMedia, let message = item.message else {
            removePlayer()
            return
        }
        host.setFrameSize(size)
        surface?.layer.frame = CGRect(origin: .zero, size: size)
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
        surface.preventsCapture = ChatCompactPollCard.mediaProtected(message, cachedData: item.chatInteraction.presentation.cachedData)
        surface.corners = ImageCorners(radius: size.height / 2)
        surface.setVideoLayerGravity(.resizeAspectFill)
        surface.layer.opacity = 0
        surface.layer.frame = CGRect(origin: .zero, size: size)
        host.layer?.addSublayer(surface.layer)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: .peer(message.id.peerId), userContentType: .avatar, reference: reference, streamable: true,
                                 video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
        player.setActionAtEnd(.loop(nil))
        if let start = video.startTimestamp { player.seek(timestamp: start) }
        player.attachPlayerSurface(surface)
        self.surface = surface
        self.player = player
        statusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            if case .playing = status.status { self?.surface?.layer.opacity = 1 }
        }))
        if wantsPlaying { player.play() }
    }

    func setPlaying(_ playing: Bool) {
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

enum ChatLoomDrawnActionMedia {
    static func content(argument: String, item: HostedRowItem, size: NSSize) -> ChatLoomDrawnCardMediaContent? {
        guard let item = item as? ChatCompactActionCardItem, argument.hasPrefix("video"), item.hasVideoPicture else { return nil }
        return ChatLoomDrawnActionVideoMedia()
    }
}
