import LoomCore; import InputDataUI
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import InlineStickerLayer
import Foundation; import InputTextView
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import FoundationUtils; import Colors

public final class ChatCompactStickerItem: ChatCompactStickerLocationRow, ChatReactionsRow {
    public let kind: ChatLoomDrawnSticker.Kind
    public let media: Media?
    private let emojiText: ChatTextSpans.Paragraph?
    private var emojiWidth: CGFloat = 0
    public private(set) var emoji: TelegramTextLayout?
    private let reply: ChatCompactReply?
    public override var compactReply: ChatCompactReply? { reply }
    private var bubbleForwardWidth: CGFloat = 0
    public private(set) var bubbleForward: ChatHostSelectableText?
    private let bubbleForwardSource: ChatCompactForward.Source?
    private var bubbleForwardAvailable = false
    public var bubbleForwardHasLink: Bool { bubbleForwardSource?.hasLink == true }
    private let listForwardSource: ChatCompactForward.Source?
    public private(set) var listForward: ChatCompactForward.Header?
    public override var forwardInset: CGFloat { listForwardSource != nil ? 10 : 0 }
    public override var forwardHeight: CGFloat { bubbleForward?.layoutSize.height ?? listForward?.height ?? 0 }
    private var approximateSynchronousValue = Thread.isMainThread
    public let isLockdownPlaceholder: Bool
    private static let pendingPremiumPacks = NSHashTable<ChatCompactStickerItem>.weakObjects()

    public var staticSticker: TelegramMediaFile? {
        guard !isLockdownPlaceholder, let file = media as? TelegramMediaFile, file.isChatStaticSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm else { return nil }
        return file
    }

    public func consumeSynchronousValue() -> Bool {
        defer { approximateSynchronousValue = false }
        return approximateSynchronousValue
    }

    public static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction,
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
            guard !message.text.isEmpty, ChatCompactRowsHooks.shared.bigEmojiMessage(interaction.interactionContext.sharedContext.baseSettings, message) else { return nil }
            kind = .bigEmoji
        }
        guard let data = Entry(entry, interaction: interaction, allowsPrivateContent: true) else { return nil }
        let lockdown = LockdownContentPolicy.restricts(message)
        guard !lockdown || kind == .sticker else { return nil }
        return ChatCompactStickerItem(size, entry: entry, data: data, interaction: interaction, presentation: presentation, kind: kind, lockdown: lockdown)
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, data: Entry, interaction: ChatInteraction,
                 presentation: TelegramPresentationTheme, kind: ChatLoomDrawnSticker.Kind, lockdown: Bool) {
        self.kind = kind
        self.isLockdownPlaceholder = lockdown
        let media = data.message.media.first
        self.media = media
        if kind == .sticker, !lockdown, let file = media as? TelegramMediaFile {
            InlineStickerResourceState.prepare(file.resource, mediaBox: interaction.interactionContext.account.postbox.mediaBox)
        }
        let bubbled = data.render == .bubble
        if kind == .bigEmoji {
            let incoming = data.message.isIncoming(interaction.interactionContext.account, bubbled)
            let font = LoomFont.normal(presentation.fontSize * CGFloat(max(2, 9 - data.message.text.count)))
            emojiText = Self.bigEmojiText(data.message, color: presentation.chat.bubble(incoming, bubbled).text, font: font)
        } else {
            emojiText = nil
        }
        if data.message.forwardInfo != nil, bubbled {
            guard let source = ChatCompactForward.source(data.message, entry: entry, interaction: interaction, presentation: presentation, incoming: true, hasBubble: false) else { return nil }
            bubbleForwardSource = source
            listForwardSource = nil
        } else if data.message.forwardInfo != nil, !bubbled {
            guard let source = ChatCompactForward.source(data.message, entry: entry, interaction: interaction, presentation: presentation,
                                                         incoming: data.message.isIncoming(interaction.interactionContext.account, false)) else { return nil }
            bubbleForwardSource = nil
            listForwardSource = source
        } else {
            guard data.message.forwardInfo == nil else { return nil }
            bubbleForwardSource = nil
            listForwardSource = nil
        }
        reply = ChatCompactReply(data.message, entry: entry, interaction: interaction, presentation: presentation,
                                        incoming: data.message.isIncoming(interaction.interactionContext.account, bubbled),
                                        bubbled: bubbled, hasBubble: false)
        super.init(size, entry: entry, data: data, interaction: interaction, presentation: presentation, hasBubble: false,
                   overlay: bubbled, interactiveMedia: media?.isInteractiveMedia == true)
    }

    public static func bigEmojiText(_ message: Message, color: PlatformColor, font: LoomFont) -> ChatTextSpans.Paragraph {
        let emoji = message.entities.filter { if case .CustomEmoji = $0.type { return true } else { return false } }
        let spans = emoji.isEmpty ? nil : ChatTextSpans(message: message.text, entities: emoji, fontSize: font.pointSize, color: color,
                                                        emoji: .embedded(message.associatedMedia))
        return (spans ?? ChatTextSpans(message.text, color: color, font: font)).paragraph
    }

    public var bubbleForwardFrame: CGRect? {
        guard bubbleForwardAvailable, let bubbleForward, bubbleForward.layoutSize.width > 0, bubbleForward.layoutSize.height > 0 else { return nil }
        let padding = ChatLoomDrawnSticker.accessoryPadding
        let size = CGSize(width: bubbleForward.layoutSize.width + padding, height: bubbleForward.layoutSize.height + padding)
        let content = geometry.content
        return CGRect(origin: CGPoint(x: leading ? content.maxX : content.minX - size.width, y: contentTop - 1), size: size)
    }

    private var sideForwardReplyInset: CGFloat {
        guard isBubbled, bubbleForwardAvailable, let bubbleForward, bubbleForward.layoutSize.height > 0 else { return 0 }
        return bubbleForward.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset
    }

    public var bubbleForwardPhoto: (peer: Peer, offset: CGPoint)? {
        guard let bubbleForward, let photo = bubbleForwardSource?.photo, bubbleForward.layoutSize.width > 0,
              let offset = ChatCompactForward.photoOffset(bubbleForward.host, range: photo.range) else { return nil }
        return (photo.peer, offset)
    }

    public override var menuText: ChatDrawnSelectableText? { emoji }

    public private(set) lazy var reactionsLayout: ChatReactionsLayout? = ChatCompactReactions.layout(
        parent, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: !isBubbled,
        isOutOfBounds: true,
        canApply: { [weak self] in self != nil })

    public var reactionsFrame: CGRect? { geometry.reactions }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != self.oldWidth || geometry.height == 0 {
            let layout = ChatCompactRowGeometry.self
            let inset = isBubbled && kind == .bigEmoji ? 0 : layout.bubbleInset
            let available = max(1, blockWidth(width, bubbleInset: inset))
            measureEmoji(available)
            let size = media.map { ChatCompactRowsHooks.shared.contentSize($0, available) } ?? emoji?.layoutSize ?? .zero
            measureAuthor(isBubbled ? size.width : available)
            if let bubbleForwardSource {
                let forwardWidth = min(width - size.width - 85 - (entry.additionalData.monoforumState == .vertical ? 80 : 0), 250)
                bubbleForwardAvailable = forwardWidth > 0
                if bubbleForwardAvailable, forwardWidth != bubbleForwardWidth {
                    bubbleForwardWidth = forwardWidth
                    bubbleForward = ChatHostSelectableText(bubbleForwardSource.text, width: forwardWidth, lines: 2, mode: .textView,
                                                           interactions: LinkHooks.shared.globalLinkExecutor(), alwaysStaticItems: true)
                }
            }
            listForward = ChatCompactForward.measure(listForwardSource, blockWidth: available)
            measureVisibilityBadge(available)
            measureLockdownPlaceholder(size)
            geometry = ChatCompactStickerGeometry(self, width: width, size: size, inset: inset, block: available,
                author: (author?.layoutSize.height ?? 0) + visibilityBadgeInset + sideForwardReplyInset, reactions: reactionsLayout,
                details: ["sticker": .bool(kind == .sticker), "emoji": .bool(kind == .bigEmoji)])
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private func measureEmoji(_ width: CGFloat) {
        guard let emojiText, width != emojiWidth else { return }
        emojiWidth = width
        emoji = emojiText.layout(width: width, isBigEmoji: true).selectable(alwaysStaticItems: true, selectText: presentation.chat.bubble(isIncoming, isBubbled).selectText, replacing: emoji)
    }

    public private(set) lazy var parameters: ChatMediaLayoutParameters? = {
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

    public override func activateMedia() -> Bool {
        if let file = staticSticker {
            return activateStaticSticker(file)
        }
        guard media != nil else { return false }
        return ChatCompactRowsHooks.shared.activateSticker(self)
    }

    public private(set) var lockdownPlaceholder: ChatHostSelectableText?

    private func measureLockdownPlaceholder(_ size: CGSize) {
        guard isLockdownPlaceholder else { return }
        let emoji = (media as? TelegramMediaFile)?.stickerText.flatMap { $0.isEmpty ? nil : $0 } ?? "🖼"
        let font = LoomFont.normal(min(48, max(18, size.height * 0.3)))
        let subtitle = LockdownContentPolicy.canRevealMedia ? L.lockdown.stickerPlaceholderViewTapToShow : L.lockdown.stickerPlaceholderViewBlocked
        let text = ChatTextSpans(segments: [.init(emoji), .init("\n" + subtitle, color: presentation.colors.grayText, font: .normal(.short))],
                                 color: presentation.colors.text, font: font)
        lockdownPlaceholder = ChatHostSelectableText(text, width: max(10, size.width - 12), alignment: .center, mode: .textView, mayItems: true, alwaysStaticItems: true)
    }

    public var lockdownPlaceholderAccessibility: String? {
        guard isLockdownPlaceholder else { return nil }
        let emoji = (media as? TelegramMediaFile)?.stickerText.flatMap { $0.isEmpty ? nil : $0 } ?? "🖼"
        return LockdownContentPolicy.canRevealMedia ? L.lockdown.stickerPlaceholderViewHiddenAccessibility(emoji)
            : L.lockdown.stickerPlaceholderViewBlockedAccessibility(emoji)
    }

    public override var accessibilityValue: String? {
        guard let lockdown = lockdownPlaceholderAccessibility else { return super.accessibilityValue }
        return [super.accessibilityValue, lockdown].compactMap { $0 }.joined(separator: "\n")
    }

    private func activateStaticSticker(_ file: TelegramMediaFile) -> Bool {
        if Self.pendingPremiumPacks.contains(self), let reference = file.stickerReference {
            Self.pendingPremiumPacks.remove(self)
            let title: String?
            if case let .name(name) = reference { title = name } else { title = nil }
            LoomAppUI.toast(L.sticker.premiumClickInfo, title: title, for: context.window, callback: { [weak self] _ in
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
            return ChatMediaUIHooks.shared.showStickerPack(context, parent.id.peerId, [.stickers(reference)])
        } else if let reference = file.emojiReference {
            return ChatMediaUIHooks.shared.showStickerPack(context, parent.id.peerId, [.emoji(reference)])
        } else {
            return false
        }
    }
}
