import Cocoa
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import InlineStickerLayer
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramUtils
import HostedRows
import TGUIKit

struct ChatLoomDrawnEmptyPeerGeometry: Equatable {
    struct Input {
        var size: CGSize
        var text: CGSize
        var singleLine: Bool
        var stand: CGSize? = nil
        var media: CGSize? = nil
        var sticker: CGSize? = nil
        var button: CGSize? = nil
        var link: CGSize? = nil
        var intro: CGSize? = nil
        var xOffset: CGFloat = 0
        var obstruction: CGFloat = 0
    }

    var background: CGRect
    var radius: CGFloat
    var text: CGRect
    var stand: CGRect?
    var media: CGRect?
    var sticker: CGRect?
    var button: CGRect?
    var link: CGRect?
    var intro: CGRect?

    typealias Metrics = ChatEmptyPeerItem.Metrics

    static func textMeasureWidth(rowWidth: CGFloat, hasStandImage: Bool) -> CGFloat {
        hasStandImage ? Metrics.textMeasureWidthWithStandImage : min(rowWidth - Metrics.textMeasureWidthMargin, Metrics.textMeasureWidthDefault)
    }

    static func standFrameSize(image: CGSize, side: CGFloat) -> CGSize {
        CGSize(width: side, height: image.aspectFitted(NSMakeSize(side, side)).height)
    }

    static func aspectRect(image: CGSize, in frame: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return frame }
        let scale = min(frame.width / image.width, frame.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: frame.minX + (frame.width - size.width) / 2, y: frame.minY + (frame.height - size.height) / 2, width: size.width, height: size.height)
    }

    private static func centerX(_ width: CGFloat, in container: CGFloat) -> CGFloat {
        CGFloat(roundf(Float((container - width) / 2.0)))
    }

    init?(_ input: Input) {
        if input.stand != nil, input.media != nil || input.sticker != nil { return nil }
        if input.media != nil, input.sticker != nil { return nil }

        var width = input.text.width + Metrics.containerPadding
        if input.media != nil || input.link != nil || input.stand != nil {
            width = max(width, Metrics.containerMinWidth)
        }
        var height = [input.media, input.stand, input.button, input.sticker, input.link].compactMap { $0?.height }.reduce(0, +)
        if input.stand != nil { height += 10 + Metrics.containerPadding }
        if input.button != nil { height += 20 }
        if input.sticker != nil { height += 10 }
        if input.link != nil { height += 8 }
        height += input.text.height + Metrics.containerPadding

        var background = CGRect(x: round((input.size.width - width) / 2.0) + input.xOffset, y: round((input.size.height - height) / 2.0), width: width, height: height)
        if input.obstruction > 0 {
            background.origin.y = max(0, min(background.minY, input.size.height - input.obstruction - ChatEmptyPeerItem.obstructionGap - height))
        }
        self.background = background

        let textX = Self.centerX(input.text.width, in: width)
        if let stand = input.stand {
            let frame = CGRect(origin: CGPoint(x: Self.centerX(stand.width, in: width), y: Metrics.containerPadding), size: stand)
            self.stand = frame
            self.text = CGRect(origin: CGPoint(x: textX, y: frame.maxY + 10), size: input.text)
        } else if let media = input.media {
            let frame = CGRect(origin: CGPoint(x: Self.centerX(media.width, in: width), y: 0), size: media)
            self.media = frame
            self.text = CGRect(origin: CGPoint(x: textX, y: frame.maxY + 10), size: input.text)
        } else if let sticker = input.sticker {
            let text = CGRect(origin: CGPoint(x: textX, y: 10), size: input.text)
            self.text = text
            self.sticker = CGRect(origin: CGPoint(x: Self.centerX(sticker.width, in: width), y: text.maxY + 10), size: sticker)
        } else {
            self.text = CGRect(origin: CGPoint(x: round((width - input.text.width) / 2.0), y: round((height - input.text.height) / 2.0)), size: input.text)
        }

        if let button = input.button {
            self.button = CGRect(origin: CGPoint(x: Self.centerX(button.width, in: width) + input.xOffset, y: text.maxY + 10), size: button)
        }
        if let link = input.link {
            self.link = CGRect(origin: CGPoint(x: Self.centerX(link.width, in: width) + input.xOffset, y: text.maxY + 8), size: link)
        }
        if let intro = input.intro {
            self.intro = CGRect(origin: CGPoint(x: Self.centerX(intro.width, in: input.size.width) + input.xOffset, y: background.maxY + 10), size: intro)
        }

        let radius: CGFloat = input.media == nil && input.stand == nil && input.singleLine ? input.text.height / 2 : 20
        self.radius = min(radius, min(width, height) / 2)
    }
}

struct ChatLoomDrawnEmptyPeerRevision: Equatable {
    let text: ObjectIdentifier?
    let intro: ObjectIdentifier?
    let link: ObjectIdentifier?
    let stand: ObjectIdentifier?
    let image: MediaId?
    let sticker: MediaId?
    let premiumRequired: Bool
    let obstruction: CGFloat

    init(_ item: ChatEmptyPeerItem?) {
        text = item.map { ObjectIdentifier($0.textViewLayout) }
        intro = item?.introInfo.map { ObjectIdentifier($0) }
        link = item?.linkText.map { ObjectIdentifier($0) }
        stand = item?.standImage.map { ObjectIdentifier($0.0) }
        image = item?.image?.id
        sticker = item?.sticker?.fileId
        premiumRequired = item?.premiumRequired ?? false
        obstruction = item?.bottomObstruction ?? 0
    }
}

extension ChatLoomDrawnCard {
    static func emptyPeerBackground(_ item: ChatEmptyPeerItem, rect: CGRect, radius: CGFloat) -> Layer {
        let background = item.presentation.colors.background
        if item.chatInteraction.assistantLayout {
            return .glass(rect, tint: background.withAlphaComponent(0.4), radius: radius, chrome: true)
        }
        return .glass(rect, tint: background, radius: radius)
    }

    static func emptyPeer(_ item: ChatEmptyPeerItem, width: CGFloat, height: CGFloat, env: Env) -> Self? {
        observeEmptyPeer(item, env: env)
        typealias Geometry = ChatLoomDrawnEmptyPeerGeometry
        let interaction = item.chatInteraction
        let measureWidth = Geometry.textMeasureWidth(rowWidth: width, hasStandImage: item.standImage != nil)
        guard measureWidth > 0 else { return nil }

        let text = item.textViewLayout
        text.measure(width: measureWidth)
        if text.lineSpacing != nil {
            for (index, line) in text.lines.enumerated() {
                line.penFlush = index == 0 ? 0.5 : 0.0
            }
        }
        guard let textSize = measured(text) else { return nil }

        let stand = item.standImage.map { image -> (image: CGImage, frame: CGSize) in
            (image.0, Geometry.standFrameSize(image: image.0.backingSize, side: image.1))
        }
        let mediaSize = item.image.map { ChatLayoutUtils.contentSize(for: $0, with: Geometry.Metrics.mediaContentWidth) }
        let stickerSize = item.sticker.map { sticker -> CGSize in
            let target = NSMakeSize(Geometry.Metrics.stickerSide, Geometry.Metrics.stickerSide)
            return sticker.dimensions?.size.aspectFitted(target) ?? target
        }
        let premium = item.premiumRequired
            ? button(L.chat.emptyPremiumRequiredAction, font: .medium(.text), color: item.presentation.colors.underSelectedColor, addition: NSMakeSize(20, 20))
            : nil
        if item.premiumRequired, premium == nil { return nil }
        let linkSize = item.linkText.flatMap { measured($0) }
        if item.linkText != nil, linkSize == nil { return nil }
        let intro = item.introInfo
        if let intro {
            intro.measure(width: Geometry.Metrics.introInfoWidth)
            intro.generateAutoBlock(backgroundColor: item.presentation.colors.background)
        }
        let introSize = intro.flatMap { measured($0) }
        if intro != nil, introSize == nil { return nil }

        let input = Geometry.Input(size: CGSize(width: width, height: height), text: textSize, singleLine: text.lines.count == 1,
                                   stand: stand?.frame, media: mediaSize, sticker: stickerSize, button: premium?.size, link: linkSize, intro: introSize,
                                   xOffset: interaction.presentation.monoforumState == .vertical ? Geometry.Metrics.monoforumXOffset : 0,
                                   obstruction: item.bottomObstruction)
        guard let geometry = Geometry(input), valid(geometry.background), valid(geometry.text) else { return nil }
        let background = emptyPeerBackground(item, rect: CGRect(origin: .zero, size: geometry.background.size), radius: geometry.radius)

        var card = Self(kind: .emptyPeer, families: .emptyPeer)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        if let intro, let frame = geometry.intro {
            guard valid(frame) else { return nil }
            let block = intro.autoBlockImage
            if let image = block.image {
                let size = image.backingSize
                card.add(.picture(image, CGRect(x: frame.minX + block.origin.x, y: frame.minY + block.origin.y, width: size.width, height: size.height), flipped: true))
            }
            card.add(.text(intro, frame.origin))
            card.region("intro", frame)
        }

        card.open("bg", frame: geometry.background)
        card.add(background)
        if let stand, let frame = geometry.stand {
            let rect = Geometry.aspectRect(image: stand.image.backingSize, in: frame)
            guard valid(rect) else { return nil }
            card.add(.picture(stand.image, rect, flipped: false))
        }
        if let media = item.image, let frame = geometry.media {
            guard valid(frame) else { return nil }
            if let image = media as? TelegramMediaImage, image.video == nil {
                card.add(.imageSource(ChatLoomDrawnEmptyPeerMedia.image(image, frame: frame, account: interaction.interactionContext.account), frame))
            } else {
                card.add(.media("empty.image.\(ChatLoomDrawnEmptyPeerMedia.revision(media.id))", frame))
            }
        }
        card.add(.text(text, geometry.text.origin))
        card.region("text", geometry.text)
        card.embedEmoji(text)
        if let sticker = item.sticker, let frame = geometry.sticker {
            guard valid(frame) else { return nil }
            if sticker.isChatStaticSticker, !sticker.isAnimatedSticker, !sticker.isVideoSticker, !sticker.isWebm,
               let name = ChatLoomDrawnWebpage.staticSticker(sticker, id: "", frame: frame,
                                                           account: interaction.interactionContext.account, small: frame.width < 120).name {
                card.add(.imageSource(name, frame))
            } else {
                card.add(.media("empty.sticker.\(ChatLoomDrawnEmptyPeerMedia.revision(sticker.fileId))", frame))
            }
            card.region("sticker", frame)
        }
        if let premium, let frame = geometry.button {
            guard valid(frame) else { return nil }
            addButton(premium, frame: frame, background: item.presentation.colors.accent, into: &card, region: "premium")
        }
        if let link = item.linkText, let frame = geometry.link {
            card.add(.text(link, frame.origin))
        }
        return card
    }

    private static func observeEmptyPeer(_ item: ChatEmptyPeerItem, env: Env) {
        let interaction = item.chatInteraction
        guard let state = env.state, interaction.peerId.namespace == Namespaces.Peer.CloudUser,
              interaction.mode.customChatContents == nil, interaction.mode.customChatLink == nil else { return }
        let key = env.key
        let peerId = interaction.peerId
        let context = interaction.interactionContext
        let postbox = context.account.postbox
        state.observe(key, "empty.cloud.\(peerId.toInt64())") { () -> Signal<ChatLoomDrawnEmptyPeerRevision, NoError> in
            let cachedData = getCachedDataView(peerId: peerId, postbox: postbox) |> deliverOnMainQueue
            let peer = getPeerView(peerId: peerId, postbox: postbox) |> deliverOnMainQueue
            let sticker: Signal<FoundStickerItem?, NoError> = .single(nil) |> then(context.engine.stickers.randomGreetingSticker() |> deliverOnMainQueue)
            let managerPeer: Signal<Peer?, NoError> = cachedData |> mapToSignal { cached in
                if let cached = cached as? CachedUserData, let botManagerId = cached.botManagerId {
                    return postbox.transaction { $0.getPeer(botManagerId) } |> deliverOnMainQueue
                }
                return .single(nil)
            }
            return combineLatest(queue: .mainQueue(), cachedData, peer, sticker, managerPeer)
                |> delay(0.0, queue: .mainQueue())
                |> map { [weak state] _ in ChatLoomDrawnEmptyPeerRevision(state?.list?.item(for: key) as? ChatEmptyPeerItem) }
        }
    }

    static func performEmptyPeer(_ region: String, item: ChatEmptyPeerItem) -> Bool {
        let context = item.chatInteraction.interactionContext
        switch region {
        case "sticker":
            guard item.sticker != nil else { return false }
            item.sendSticker()
            return true
        case "premium":
            guard item.premiumRequired else { return false }
            AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, nil, nil))
            return true
        case "intro":
            guard item.introInfo != nil else { return false }
            ChatNavigationHooks.shared.showBusinessIntroPremium(context)
            return true
        default:
            return false
        }
    }
}

enum ChatLoomDrawnEmptyPeerMedia {
    static func image(_ image: TelegramMediaImage, frame: CGRect, account: Account) -> String {
        let size = frame.size
        let dimensions = image.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        let corners = ImageCorners(topLeft: .Corner(20), topRight: .Corner(20), bottomLeft: .Corner(0), bottomRight: .Corner(0))
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions.aspectFitted(size), boundingSize: size,
                                                intrinsicInsets: NSEdgeInsets(), resizeMode: .blurBackground)
        let resource = image.representations.last?.resource.id.stringRepresentation ?? ""
        let token = "emptyPhoto:\(revision(image.id)):\(resource):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
        let reference = ImageMediaReference.standalone(media: image)
        return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
            chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: true)
        }, arguments: arguments))
    }

    static func revision(_ id: MediaId?) -> String {
        id.map { "\($0.namespace)_\($0.id)" } ?? "none"
    }

    static func content(argument: String, item: HostedRowItem, size: NSSize) -> ChatLoomDrawnCardMediaContent? {
        guard let item = item as? ChatEmptyPeerItem else { return nil }
        switch argument.split(separator: ".", maxSplits: 1).first {
        case "image":
            if let image = item.image as? TelegramMediaImage, image.video == nil { return nil }
            return ChatLoomDrawnEmptyPeerImageMedia()
        case "sticker":
            return ChatLoomDrawnEmptyPeerStickerMedia()
        default:
            return nil
        }
    }
}

final class ChatLoomDrawnEmptyPeerImageMedia: ChatLoomDrawnCardMediaContent {
    private let container = View()
    private var content: ChatMediaContentView?

    init() {
        container.backgroundColor = .clear
        container.layer?.masksToBounds = false
    }

    var view: NSView { container }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let item = item as? ChatEmptyPeerItem, let media = item.image else { return }
        let node = ChatLayoutUtils.contentNode(for: media)
        if content == nil || content?.isKind(of: node) == false {
            content?.removeFromSuperview()
            let view = node.init(frame: size.bounds)
            container.addSubview(view)
            content = view
        }
        guard let content else { return }
        content.update(with: media, size: size, context: item.chatInteraction.interactionContext, parent: nil, loomHistory: item.owner as? ChatLoomHistoryModel)
        content.fetch(userInitiated: true)
        content.layer?.cornerRadius = 20
        content.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        content.layer?.masksToBounds = true
    }
}

final class ChatLoomDrawnEmptyPeerStickerMedia: ChatLoomDrawnCardMediaContent {
    private let sticker = StickerMediaContentView(frame: .zero)

    init() {
        sticker.userInteractionEnabled = false
    }

    var view: NSView { sticker }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let item = item as? ChatEmptyPeerItem, let file = item.sticker else { return }
        sticker.update(with: file, size: size, context: item.chatInteraction.interactionContext, parent: nil, loomHistory: item.owner as? ChatLoomHistoryModel)
    }
}
