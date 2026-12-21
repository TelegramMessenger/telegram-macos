import AppAnalytics
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import HostedRows
import InAppSettings
import Postbox
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import InputView
import TelegramContext
import TelegramCore
import TelegramTheme

public protocol ChatCompactServicePayload {
    var suggestPostHeader: ChatServicePayloads.SuggestpostHeader? { get }
    var imageArguments: TransformImageArguments? { get }
    var suggestPhotoData: ChatServicePayloads.SuggestPhotoData? { get }
    var wallpaperData: ChatServicePayloads.WallpaperData? { get }
    var setThemeData: ChatServicePayloads.SetThemeData? { get }
    var communityChangedData: ChatServicePayloads.CommunityChangedData? { get }
    var giftData: ChatServicePayloads.GiftData? { get }
}

public struct ChatCompactRowsHooks {
    public static var shared = ChatCompactRowsHooks()

    public var chatMenuItems: (Message, ChatHistoryEntry?, (ChatDrawnSelectableText?, LinkType?)?, ChatInteraction) -> Signal<[ContextMenuItem], NoError> = { _, _, _, _ in .complete() }
    public var showChatGallery: (any AccountContextProtocol, Message, ChatLoomHistoryModel?, ChatMediaLayoutParameters?, ChatGalleryAppearType, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>?, CachedPeerData?, AnalyticsContext?) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
    public var openLocationPreview: (any AccountContextProtocol, TelegramMediaMap, Peer?, MessageId) -> Void = { _, _, _, _ in }
    public var contentSize: (Media, CGFloat) -> NSSize = { _, _ in .zero }
    public var audioMediaKind: (TelegramMediaFile) -> ChatLoomDrawnAudio.Kind? = { _ in nil }
    public var activateSticker: (ChatCompactStickerItem) -> Bool = { _ in false }
    public var bigEmojiMessage: (BaseApplicationSettings, Message) -> Bool = { _, _ in false }
    public var restrictCopyingWhen: (TextViewInteractions, Message, ChatInteraction, @escaping () -> Bool) -> Void = { _, _, _, _ in }
    public var isRichShowMoreExpanded: (MessageId) -> Bool = { _ in false }
    public var historyListItem: (AnyObject, Int) -> HostedRowItem? = { _, _ in nil }
    public var serviceAction: (ChatHistoryEntry) -> TelegramMediaAction? = { _ in nil }
    public var makeServiceContent: (Message, TelegramMediaAction, ChatInteraction, any AccountContextProtocol, ChatHistoryEntry, TelegramPresentationTheme, ChatTextComposer) -> (any ChatCompactServicePayload)? = { _, _, _, _, _, _, _ in nil }
    public var applyBoldMarkup: (ChatTextComposer) -> Void = { _ in }
    public var makeReactionPeerMenuItem: (String, @escaping () -> Void, Peer, any AccountContextProtocol, ChatReactionsLayout.Reaction.Source, Int32?, Message, MessageReaction.Reaction, AnalyticsContext) -> ContextMenuItem = { title, handler, _, _, _, _, _, _, _ in ContextMenuItem(title, handler: handler) }
    public var makeMessageContainsPacksMenuItem: (String, @escaping () -> Void, [StickerPackReference], any AccountContextProtocol) -> ContextMenuItem = { title, handler, _, _ in ContextMenuItem(title, handler: handler) }
    public var localVoiceTranscription: (Message, ChatHistoryEntry, ChatInteraction, TelegramPresentationTheme, NSColor, Bool, Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData? = { _, _, _, _, _, _, _ in nil }
    public var localVoiceTranscriptionState: (Message, ChatHistoryEntry) -> (state: ChatMediaVoiceLayoutParameters.TranscribeState, pending: Bool) = { _, _ in (.state(.collapsed(false)), false) }
    public var scrambleSymbols: [String] = []
    public var scrambleAllSymbols: [String] = []
    public var scrambleDuration: Double = 0.25
    public var symbolImage: (String, NSColor, CGFloat, NSFont.Weight) -> CGImage? = { _, _, _, _ in nil }

    public init() {}
}

public enum ChatCompactRowHelpers {
    public static func addStatus(_ status: ChatCompactChrome.Header.Status, frame: CGRect, message: Message?, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(frame) else { return false }
        if let image = status.image {
            var rect = CGRect(origin: .zero, size: frame.size).focus(image.backingSize)
            rect.origin.x = 0
            chrome.marks.append(ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: frame.minX, dy: frame.minY)))
        } else if let fileId = status.peer.emojiStatus?.fileId {
            let file = ChatLoomDrawnRowChrome.statusFile(fileId, message: message)
            chrome.badges.append(.init(region: .status, frame: frame, artwork: .status(fileId: fileId, file: file, color: status.color)))
        }
        chrome.regions.append((.status, frame))
        chrome.families.insert(.authorStatus)
        return true
    }

    public static func pin(_ messages: [Message], look: ChatHistoryStatus.Look) -> (icon: CGImage, frame: CGRect)? {
        guard messages.contains(where: { $0.tags.contains(.pinned) }), let icon = look.icon("pinIcon") else { return nil }
        return (icon, ChatCompactRowGeometry.pinFrame(icon.backingSize))
    }

    public static func mediaProtected(_ message: Message, cachedData: CachedPeerData?) -> Bool {
        message.containsSecretMedia || message.isCopyProtected(cachedData: cachedData)
    }

    public static func mediaRevision(_ id: MediaId?) -> String {
        id.map { "\($0.namespace)_\($0.id)" } ?? "none"
    }

    private static let preparation = DispatchQueue(label: "org.telegram.ChatCompactMedia.prepare", qos: .userInitiated)

    public static func prepareMedia<T>(_ body: @escaping () -> T) -> T {
        prepareMedia(body, on: preparation)
    }

    static func prepareMedia<T>(_ body: @escaping () -> T, on queue: DispatchQueue) -> T {
        guard Thread.isMainThread else { return body() }
        var result: T?
        let work = DispatchWorkItem { result = body() }
        queue.async(execute: work)
        work.wait()
        return result!
    }

    static func admitsServiceCard(_ message: Message) -> Bool {
        message.forwardInfo == nil && message.adAttribute == nil && message.htmlBubbleState == nil
            && !message.flags.contains(.Unsent) && !message.flags.contains(.Failed)
            && message.activeEphemeralReplacementMessage == nil && message.scheduleRepeatPeriod == nil
    }

    public static func mediaEligible(_ message: Message, data: ChatHistoryEntryData, interaction: ChatInteraction, allowsPrivateContent: Bool = false, allowsViewOnce: Bool = false) -> Bool {
        message.media.count == 1 && ChatCompactForward.supports(message)
            && admitsMedia(message, data: data, interaction: interaction, allowsPrivateContent: allowsPrivateContent, allowsViewOnce: allowsViewOnce)
    }

    static func admitsMedia(_ message: Message, data: ChatHistoryEntryData, interaction: ChatInteraction, allowsPrivateContent: Bool, allowsViewOnce: Bool = false) -> Bool {
        !interaction.isMemberTagPreview && !data.isFakeMessage
            && (message.autoclearTimeout == nil || allowsViewOnce)
            && (allowsPrivateContent || message.activeEphemeralReplacementMessage == nil)
            && !ChatCompactChrome.hidesSecretMediaTimer(message)
            && ChatCompactChrome.admitsMediaMessage(message, mode: interaction.mode, allowsPrivateContent: allowsPrivateContent)
            && ChatCompactChrome.chat(message, interaction: interaction) != nil
            && ChatCompactChrome.admitsLog(data.additionData, interaction: interaction)
            && message.restrictedText(interaction.interactionContext.contentSettings) == nil
    }
}

extension TelegramMediaFile {
    var isChatStaticSticker: Bool {
        guard mimeType == "image/webp", isSticker, !isAnimated, !isVideo, !isVoice, !isMusic else {
            return isStaticSticker
        }
        return elapsedSize <= 512 * 1024
    }
}
