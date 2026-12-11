import Cocoa
import ChatHistoryModel
import InAppSettings
import InlineStickerLayer
import Localization
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatCompactStickerItem: ChatCompactStickerLocationRow, ChatReactionsRow {
    let kind: ChatLoomDrawnSticker.Kind
    let media: Media?
    let emoji: TextViewLayout?
    private let reply: ChatCompactReply?
    override var compactReply: ChatCompactReply? { reply }
    let bubbleForward: TextViewLayout?
    private let bubbleForwardSource: ChatCompactForward.Source?
    private var bubbleForwardAvailable = false
    var bubbleForwardHasLink: Bool { bubbleForwardSource?.hasLink == true }
    private let listForwardSource: ChatCompactForward.Source?
    private(set) var listForward: ChatCompactForward.Header?
    override var forwardInset: CGFloat { listForwardSource != nil ? 10 : 0 }
    override var forwardHeight: CGFloat { bubbleForward?.layoutSize.height ?? listForward?.height ?? 0 }
    private var approximateSynchronousValue = Thread.isMainThread
    private static let pendingPremiumPacks = NSHashTable<ChatCompactStickerItem>.weakObjects()

    var staticSticker: TelegramMediaFile? {
        guard let file = media as? TelegramMediaFile, file.isChatStaticSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm else { return nil }
        return file
    }

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction,
                     presentation: TelegramPresentationTheme) -> ChatCompactStickerItem? {
        guard let message = entry.message, message.media.count <= 1 else { return nil }
        let kind: ChatLoomDrawnSticker.Kind
        if let media = message.media.first {
            if let file = media as? TelegramMediaFile, ChatCompactChrome.showsSticker(file, in: message) {
                kind = .sticker
            } else if media is TelegramMediaDice, message.text.isEmpty {
                kind = .dice
            } else {
                return nil
            }
        } else {
            guard !message.text.isEmpty, bigEmojiMessage(interaction.interactionContext.sharedContext.baseSettings, message: message) else { return nil }
            kind = .bigEmoji
        }
        #if LOOM_BENCH
        guard !usesLegacyModelInBenchmark else { return nil }
        #endif
        guard let data = Entry(entry, interaction: interaction, allowsReply: true, allowsReactions: true, allowsVia: true, allowsPrivateContent: true), !LockdownContentPolicy.restricts(message) else { return nil }
        return ChatCompactStickerItem(size, entry: entry, data: data, interaction: interaction, presentation: presentation, kind: kind)
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, kind: ChatLoomDrawnSticker.Kind) {
        self.kind = kind
        let media = data.message.media.first
        self.media = media
        let bubbled = data.render == .bubble
        if kind == .bigEmoji {
            let incoming = data.message.isIncoming(interaction.interactionContext.account, bubbled)
            let font = NSFont.normal(presentation.fontSize * CGFloat(max(2, 9 - data.message.text.count)))
            let body = Self.bigEmojiText(data.message, color: presentation.chat.textColor(incoming, bubbled), font: font)
            emoji = TextViewLayout(body, selectText: presentation.chat.selectText(incoming, bubbled), alwaysStaticItems: true)
        } else {
            emoji = nil
        }
        if data.message.forwardInfo != nil, bubbled {
            guard let source = ChatCompactForward.source(data.message, entry: entry, interaction: interaction, presentation: presentation, incoming: true, hasBubble: false) else { return nil }
            let forward = TextViewLayout(source.string, maximumNumberOfLines: 2, truncationType: .end, alwaysStaticItems: true)
            forward.interactions = LinkHooks.shared.globalLinkExecutor()
            bubbleForward = forward
            bubbleForwardSource = source
            listForwardSource = nil
        } else if data.message.forwardInfo != nil, !bubbled {
            guard let source = ChatCompactForward.source(data.message, entry: entry, interaction: interaction, presentation: presentation,
                                                         incoming: data.message.isIncoming(interaction.interactionContext.account, false)) else { return nil }
            bubbleForward = nil
            bubbleForwardSource = nil
            listForwardSource = source
        } else {
            guard data.message.forwardInfo == nil else { return nil }
            bubbleForward = nil
            bubbleForwardSource = nil
            listForwardSource = nil
        }
        reply = ChatCompactReply(data.message, entry: entry, interaction: interaction, presentation: presentation,
                                        incoming: data.message.isIncoming(interaction.interactionContext.account, bubbled),
                                        bubbled: bubbled, hasBubble: false)
        super.init(size, entry: entry, data: data, interaction: interaction, presentation: presentation, hasBubble: false,
                   overlay: bubbled, interactiveMedia: media?.isInteractiveMedia == true)
    }

    static func bigEmojiText(_ message: Message, color: NSColor, font: NSFont) -> NSAttributedString {
        let text = NSMutableAttributedString(string: message.text, attributes: [.foregroundColor: color, .font: font])
        InlineStickerItem.apply(to: text, associatedMedia: message.associatedMedia, entities: message.entities, isPremium: true)
        return text
    }

    var bubbleForwardFrame: CGRect? {
        guard bubbleForwardAvailable, let bubbleForward, bubbleForward.layoutSize.width > 0, bubbleForward.layoutSize.height > 0 else { return nil }
        let padding = ChatLoomDrawnSticker.accessoryPadding
        let size = CGSize(width: bubbleForward.layoutSize.width + padding, height: bubbleForward.layoutSize.height + padding)
        let content = geometry.content
        return CGRect(origin: CGPoint(x: isIncoming ? content.maxX : content.minX - size.width, y: contentTop - 1), size: size)
    }

    private var sideForwardReplyInset: CGFloat {
        guard isBubbled, bubbleForwardAvailable, let bubbleForward, bubbleForward.layoutSize.height > 0 else { return 0 }
        return bubbleForward.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset
    }

    var bubbleForwardPhoto: (peer: Peer, offset: CGPoint)? {
        guard let bubbleForward, let photo = bubbleForwardSource?.photo, bubbleForward.layoutSize.width > 0,
              let rect = bubbleForward.rects(photo.range).last else { return nil }
        return (photo.peer, CGPoint(x: rect.0.minX + 2, y: rect.0.minY))
    }

    var positionFlags: LayoutPositionFlags? {
        kind == .dice || (isBubbled && kind == .sticker) ? [.top, .bottom, .left, .right] : nil
    }

    override var menuText: TextViewLayout? { emoji }

    private(set) lazy var reactionsLayout: ChatReactionsLayout? = ChatCompactReactions.layout(
        parent, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: !isBubbled,
        isOutOfBounds: true, stateOverlayTextColor: isBubbled ? presentation.chatServiceItemTextColor : presentation.colors.grayText,
        canApply: { [weak self] in self != nil })

    private var reactionsInset: CGFloat {
        isBubbled ? 4 : ChatHistoryMetrics.defaultContentInnerInset
    }

    var reactionsFrame: CGRect? {
        guard let reactions = reactionsLayout else { return nil }
        let content = geometry.content
        var frame = CGRect(x: content.minX, y: content.maxY + (isBubbled ? 4 : ChatHistoryMetrics.defaultContentInnerInset),
                           width: reactions.size.width, height: reactions.size.height)
        if isBubbled, kind == .bigEmoji {
            frame.origin.y = geometry.bubble.maxY + reactionsInset
        }
        if !isIncoming, isBubbled || kind == .bigEmoji {
            frame.origin.x = content.maxX - reactions.size.width
        }
        return frame
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != self.oldWidth || geometry.height == 0 {
            let layout = ChatCompactRowGeometry.self
            let inset = isBubbled && kind == .bigEmoji ? 0 : layout.bubbleInset
            let available = max(1, blockWidth(width, bubbleInset: inset))
            emoji?.measure(width: available, isBigEmoji: true)
            let size = media.map { ChatLayoutUtils.contentSize(for: $0, with: available) } ?? emoji?.layoutSize ?? .zero
            measureAuthor(isBubbled ? size.width : available)
            if let bubbleForward {
                let forwardWidth = min(width - size.width - 85 - (entry.additionalData.monoforumState == .vertical ? 80 : 0), 250)
                bubbleForwardAvailable = forwardWidth > 0
                if bubbleForwardAvailable, bubbleForward.constrainedWidth != forwardWidth || bubbleForward.layoutSize == .zero {
                    bubbleForward.measure(width: forwardWidth)
                }
            }
            listForward = ChatCompactForward.measure(listForwardSource, blockWidth: available)
            measureVisibilityBadge(available)
            var bubbleWidth = size.width + layout.additionInset
            if !isBubbled && kind == .sticker {
                bubbleWidth += 2 * inset
            }
            var extraHeight: CGFloat = 0
            if isBubbled && kind != .sticker {
                extraHeight = stampParts.size.height
            } else if !isBubbled && kind == .bigEmoji && showsAvatar {
                extraHeight = 2
            }
            var reactionsHeight: CGFloat = 0
            if let reactions = reactionsLayout {
                reactions.measure(for: isBubbled ? min(320, available) : max(size.width, available - stampParts.size.width))
                reactionsHeight = reactionsInset + reactions.size.height
            }
            geometry = ChatCompactStickerGeometry(chrome: geometryChrome, width: width, size: size, bubbleInset: inset,
                                                   bubbleWidth: bubbleWidth, extraHeight: extraHeight,
                                                   bigEmoji: kind == .bigEmoji, fullBleed: false, adjustsMediaInset: isBubbled && kind != .bigEmoji,
                                                   reply: compactReply, replyBlockWidth: available, authorHeight: (author?.layoutSize.height ?? 0) + visibilityBadgeInset + sideForwardReplyInset,
                                                   reactionsHeight: reactionsHeight, reactionsOutOfBounds: isBubbled || kind == .bigEmoji)
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private(set) lazy var parameters: ChatMediaLayoutParameters? = {
        guard let media else { return nil }
        let parameters = ChatMediaLayoutParameters(presentation: .make(for: parent, account: context.account, renderType: renderType, theme: presentation),
                                                   media: media, automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(parent),
                                                   autoplayMedia: entry.autoplayMedia, isRevealed: entry.isRevealed)
        parameters.feedInteraction = chatInteraction
        parameters.chatLocationInput = chatInteraction.chatLocationInput
        parameters.chatMode = chatInteraction.mode
        parameters.markDiceAsPlayed = { [weak chatInteraction] message in
            guard let context = chatInteraction?.interactionContext else { return }
            _ = ApplicationSpecificNotice.addPlayedMessageEffects(accountManager: context.sharedContext.accountManager, values: [message.id]).startStandalone()
        }
        parameters.dicePlayed = { [weak chatInteraction] message in
            chatInteraction?.presentation.playedMessageEffects.contains(message.id) ?? true
        }

        if let file = media as? TelegramMediaFile {
            let mirror = !isBubbled || isIncoming
            parameters.runEmojiScreenEffect = { [weak self] emoji in
                guard let self else { return }
                chatInteraction.runEmojiScreenEffect(emoji, parent, mirror, false)
            }
            parameters.runPremiumScreenEffect = { [weak chatInteraction] message in
                chatInteraction?.runPremiumScreenEffect(message, mirror, false)
            }
            parameters.mirror = mirror && file.isPremiumSticker
            if file.isCustomTemplateEmoji {
                parameters.colors = [.init(keyPath: "", color: presentation.colors.text)]
            }
        }
        return parameters
    }()

    func updateContent(_ content: ChatMediaContentView, animated: Bool) {
        guard let media else { return }
        let size = geometry.content.size
        content.update(with: media, size: size, context: context, parent: parent, loomHistory: owner as? ChatLoomHistoryModel,
                       parameters: parameters, animated: animated, positionFlags: positionFlags,
                       approximateSynchronousValue: approximateSynchronousValue)
        approximateSynchronousValue = false
    }

    override func activateMedia() -> Bool {
        if let file = staticSticker {
            return activateStaticSticker(file)
        }
        let content = ((owner as? ChatLoomHistoryModel)?.surface as? ChatLoomHistoryListHost)?.list.drawnStickerContent(for: self)
        guard let content, content.userInteractionEnabled else { return false }
        content.executeInteraction(false)
        return true
    }

    private func activateStaticSticker(_ file: TelegramMediaFile) -> Bool {
        if Self.pendingPremiumPacks.contains(self), let reference = file.stickerReference {
            Self.pendingPremiumPacks.remove(self)
            let title: String?
            if case let .name(name) = reference { title = name } else { title = nil }
            showModalText(for: context.window, text: L.sticker.premiumClickInfo, title: title, callback: { [weak self] _ in
                self?.openStaticStickerPack(file)
            })
            return true
        }
        if file.isPremiumSticker, !context.premiumIsBlocked {
            Self.pendingPremiumPacks.add(self)
            if !file.noPremium {
                parameters?.runPremiumScreenEffect(parent)
                return true
            }
        }
        return openStaticStickerPack(file)
    }

    @discardableResult
    private func openStaticStickerPack(_ file: TelegramMediaFile) -> Bool {
        if let reference = file.stickerReference {
            guard let preview = ChatMediaUIHooks.shared.makeStickerPackPreview(context, parent.id.peerId, [.stickers(reference)]) else { return false }
            showModal(with: preview, for: context.window)
            return true
        } else if let reference = file.emojiReference {
            guard let preview = ChatMediaUIHooks.shared.makeStickerPackPreview(context, parent.id.peerId, [.emoji(reference)]) else { return false }
            showModal(with: preview, for: context.window)
            return true
        } else {
            return false
        }
    }
}
