import AudioPlayerCore
import Cocoa
import CoreText
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import DateUtils
import FoundationUtils
import HTMLBubbles
import InputTextView
import InAppSettings
import Localization
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

final class ChatCompactAttachmentParameters: ChatMediaGalleryParameters {
    struct Voice {
        let waveform: AudioWaveform?
        let duration: Double
        let showPlayer: (APController) -> Void
        let transcribe: () -> Void
        let transcription: ChatMediaVoiceLayoutParameters.TranscribeData?
    }

    var voice: Voice?
    var waveformWidth: CGFloat = 0
    fileprivate(set) var fileThumb: CGImage?
}

final class ChatCompactAttachmentItem: HostedRowItem, ChatCompactMediaChromeRow, ChatCompactListRow, ChatReactionsRow {
    private struct FileLabels {
        let name: LoomHostTextLayout
        let download: ChatHostSelectableText
        let finder: ChatHostSelectableText
        let save: ChatHostSelectableText
    }

    private weak var audioLive: ChatLoomDrawnAudioLive?

    private struct Layout {
        let file: FileLabels?
        let duration: ChatHostSelectableText?
        let forward: ChatCompactForward.Header?
        let caption: LoomHostTextLayout?
        let captionFrame: CGRect?
        let header: ChatCompactChrome.Header?
        let content: CGRect
        let bubble: CGRect
        let stamp: CGRect
        let right: ChatCompactRowGeometry.RightFrames
        var listHeader: ChatCompactChrome.List.Header? = nil
        var reactions: CGRect? = nil
        let markup: ChatCompactChrome.Markup?
        let height: CGFloat
    }

    private static let preparationQueue = DispatchQueue(label: "chat.history.attachments", qos: .userInitiated)

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let attachment: Message
    let file: TelegramMediaFile
    let kind: ChatLoomDrawnAudio.Kind
    let isIncoming: Bool
    let itemType: ChatItemType
    let listChrome: ChatCompactChrome.List?
    let parameters: ChatCompactAttachmentParameters
    let compactReply: ChatCompactReply?
    private let mask: (CGImage, NSEdgeInsets)
    private let date: ChatHostSelectableText
    private let state: CGImage?
    private let read: CGImage?
    let sending: Bool
    let isFailed: Bool
    private let isCopyProtected: Bool
    private let voiceDuration: NSAttributedString?
    private let fileName: String
    private let captionString: NSAttributedString?
    private let captionDecorations: ChatCompactTextLayout.Decorations?
    private let markupSource: ChatCompactChrome.MarkupSource?
    private var captionRich: ChatCompactCaption.Rich?
    private var captionRichBody: ChatCompactRichBody?
    private let captionInteractions = TextViewInteractions()
    private(set) var caption: ChatHostSelectableText?
    private var hasThumb: Bool { kind == .file && !file.previewRepresentations.isEmpty }
    private var layout: Layout!
    private var layoutWidth: CGFloat = 0
    var draftLiftAnchor: HostedRowResizeAnchor?
    private(set) lazy var reactionsLayout: ChatReactionsLayout? = ChatCompactReactions.layout(attachment, entry: entry, interaction: chatInteraction,
                                                                                            presentation: presentation, isIncoming: isIncoming, isList: false,
                                                                                            canApply: { [weak self] in self != nil })

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    var message: Message? { attachment }
    var messages: [Message] { [attachment] }
    var firstMessage: Message? { attachment }
    var lastMessage: Message? { attachment }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { isBubbled }
    let mediaChrome: ChatCompactChrome.Layout?
    let comments: ChatCompactChrome.Comments?
    var compactComments: ChatCompactChrome.Comments? { comments }
    var chromeBubble: CGRect { layout.bubble }
    var chromeContent: CGRect { layout.content }
    var chromeStamp: CGRect { layout.stamp }
    var forwardHeader: ChatCompactForward.Header? { layout.forward }
    var mediaHeader: ChatCompactChrome.Header? { layout.header }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true) }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (listChrome.map { isIncoming && $0.showsAvatar } ?? ((mediaChrome?.avatarInset ?? 0) > 0)) }
    var peer: Peer? { listChrome?.peer ?? mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer, let message = attachment as Message? else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }
    var historyChannelCommentButton: Bool? { nil }
    override var height: CGFloat { layout.height }
    var isSelectedMessage: Bool { chatInteraction.presentation.isSelectedMessageId(attachment.id) }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != attachment.id }
    override var instantlyResize: Bool { kind == .voice }
    override var backdorColor: NSColor { .clear }
    override var accessibilityLabel: String? {
        let name = kind == .file ? fileName : L.audioController.voiceMessage
        guard case let .from(sender)? = ChatCompactForward.accessibility(attachment) else { return name }
        return L.voiceOver.chatForwardedFrom(sender) + ". " + name
    }
    var finderLabel: NSAttributedString? { layout.file?.finder.attributedString }
    override var accessibilityValue: String? { layout.duration?.attributedString.string ?? layout.file?.download.attributedString.string }
    override var accessibilityIsSelected: Bool { chatInteraction.presentation.isSelectedMessageId(attachment.id) }
    var fullDate: String {
        if attachment.timestamp == scheduleWhenOnlineTimestamp { return L.chat.dateScheduledUntilOnline }
        let prefix: String = (listChrome?.channel ?? mediaChrome?.channel)?.fullDatePrefix ?? ""
        let date = Date(timeIntervalSince1970: TimeInterval(attachment.timestamp) - context.timeDifference)
        let suffix: String = (listChrome?.edit ?? mediaChrome?.edit)?.fullDateSuffix ?? ""
        return prefix + DateSelectorUtil.chatFullDateFormatter.string(from: date) + suffix + ChatCompactForward.dateSuffix(attachment)
    }

    private enum Media {
        case file
        case voice(AudioWaveform?, Double)
    }

    static func isAttachmentEntry(_ entry: ChatHistoryEntry) -> Bool {
        guard case let .MessageEntry(message, _, _, render, _, _, _) = entry,
              message.media.count == 1, let file = message.media.first as? TelegramMediaFile else { return false }
        return render == .bubble || (!file.isInstantVideo && !file.isVideo && !file.isMusic && !file.isAnimated && !ChatCompactChrome.showsSticker(file, in: message))
    }

    private static let roundTranscriptionWaveform = "DAAOAAkACQAGAAwADwAMABAADQAPABsAGAALAA0AGAAfABoAHgATABgAGQAYABQADAAVABEAHwANAA0ACQAWABkACQAOAAwACQAfAAAAGQAVAAAAEwATAAAACAAfAAAAHAAAABwAHwAAABcAGQAAABQADgAAABQAHwAAAB8AHwAAAAwADwAAAB8AEwAAABoAFwAAAB8AFAAAAAAAHwAAAAAAHgAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAAAA="

    private static func eligibleMedia(_ entry: ChatHistoryEntry, interaction: ChatInteraction) -> Media? {
        guard case let .MessageEntry(message, _, _, render, _, _, data) = entry,
              message.media.count == 1, let file = message.media.first as? TelegramMediaFile,
              ChatCompactChrome.historyMode(interaction) || interaction.mode == .scheduled || ChatCompactTextEntry.businessInput(interaction.mode),
              !interaction.isMemberTagPreview,
              ChatCompactChrome.admitsMediaMessage(message, mode: interaction.mode, delivery: true, allowsPrivateContent: false),
              render == .list ? ChatCompactForward.supports(message) : ChatCompactForward.supportsHiddenName(message) || ChatCompactForward.supports(message),
              message.autoclearTimeout == nil || file.isVoice,
              message.activeEphemeralReplacementMessage == nil,
              !ChatCompactChrome.hidesSecretMediaTimer(message),
              let chat = ChatCompactChrome.chat(message, interaction: interaction, isIncoming: message.isIncoming(interaction.interactionContext.account, render == .bubble), verified: true, status: true),
              !data.isFakeMessage else { return nil }
        let additional = data.additionData
        guard ChatCompactChrome.admitsLog(additional, interaction: interaction),
              additional.transcribeTranslate == nil, !additional.transcribeTranslateLoading,
              message.restrictedText(interaction.interactionContext.contentSettings) == nil else { return nil }
        for attribute in message.attributes {
            switch attribute {
            case _ where chat == .channel && ChatCompactChrome.isChannelMetadata(attribute):
                break
            case _ where ChatCompactChrome.acceptsGroupHeader(attribute, chat: chat) || ChatCompactChrome.isBookkeeping(attribute):
                break
            case _ where ChatHistoryReply.acceptsCompact(attribute):
                break
            case let entities as TextEntitiesMessageAttribute where ChatCompactCaption.supports(entities, rich: true):
                break
            case let reactions as ReactionsMessageAttribute where (render == .bubble && message.text.isEmpty) || (reactions.reactions.isEmpty && reactions.topPeers.isEmpty):
                break
            case is PendingReactionsMessageAttribute where render == .bubble && message.text.isEmpty, is PendingStarsReactionsMessageAttribute where render == .bubble && message.text.isEmpty:
                break
            case let attribute where chat == .channel && (ChatCompactChrome.isChannelMetadata(attribute) || attribute is ReplyThreadMessageAttribute):
                break
            case is OutgoingMessageInfoAttribute, is NotificationInfoMessageAttribute, is ChannelMessageStateVersionAttribute,
                 is ConsumablePersonalMentionMessageAttribute, is ConsumableContentMessageAttribute, is NonPremiumMessageAttribute, is InlineBotMessageAttribute:
                break
            case is AudioTranscriptionMessageAttribute where file.isVoice:
                break
            case is EditedMessageAttribute where ChatCompactChrome.supportsEdit(message, interaction: interaction):
                break
            default:
                break
            }
        }
        let transcribesRound: Bool
        if file.isInstantVideo, let state = additional.transribeState {
            switch state {
            case .loading, .revealed: transcribesRound = true
            default: transcribesRound = false
            }
        } else {
            transcribesRound = false
        }
        guard additional.transribeState == nil || file.isVoice || transcribesRound else { return nil }

        if transcribesRound {
            return .voice(AudioWaveform(bitstream: Data(base64Encoded: roundTranscriptionWaveform) ?? Data(), bitsPerSample: 5), file.duration ?? 0)
        }
        if file.isVoice, !file.isInstantVideo {
            for case let .Audio(isVoice, duration, _, _, waveform) in file.attributes where isVoice && duration >= 0 {
                let samples = waveform.flatMap { $0.isEmpty ? nil : AudioWaveform(bitstream: $0, bitsPerSample: 5) }
                return .voice(samples, Double(duration))
            }
            return nil
        }
        guard !file.isMusic, !file.isVideo, !file.isAnimated, !ChatCompactChrome.showsSticker(file, in: message),
              !(file.resource is LocalFileArchiveMediaResource), !ChatModelPreviewHooks.canPreview(file),
              HTMLDocumentBubbles.document(in: message) == nil,
              file.fileName?.isEmpty != true else { return nil }
        return .file
    }

    #if LOOM_BENCH
    private static let legacyForBenchmark = ProcessInfo.processInfo.environment["SCREENLAB_LEGACY_ATTACHMENTS"] != nil
    #endif

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactAttachmentItem? {
        #if LOOM_BENCH
        guard !legacyForBenchmark, entry.renderType != .list || !ChatCompactListBench.legacy else { return nil }
        #endif
        guard let media = eligibleMedia(entry, interaction: interaction),
              case let .MessageEntry(message, _, read, _, type, _, _) = entry,
              let file = message.media.first as? TelegramMediaFile else { return nil }
        return prepare {
            ChatCompactAttachmentItem(size, entry: entry, interaction: interaction, presentation: presentation,
                                      attachment: message, file: file, media: media, isRead: read, itemType: type)
        }
    }

    static func prepare<T>(_ work: @escaping () -> T) -> T {
        guard Thread.isMainThread else { return work() }
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.compactMainWaits)
        #endif
        var result: T!
        let task = DispatchWorkItem { result = work() }
        preparationQueue.async(execute: task)
        task.wait()
        return result
    }

    private static func transcription(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                      grayText: NSColor, incoming: Bool, bubbled: Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData? {
        if entry.additionalData.usesLocalVoiceTranscription {
            return .local(message, entry: entry, interaction: interaction, theme: presentation, grayText: grayText, incoming: incoming, bubbled: bubbled)
        }
        let context = interaction.interactionContext
        guard interaction.mode.customChatContents?.kind.isAIAssistant != true, canTranscribeMessage(message, context: context) else { return nil }
        var pending = message.audioTranscription?.isPending ?? false
        let background = (incoming || !bubbled ? presentation.colors.accent : presentation.chat.grayText(false, true)).withAlphaComponent(0.1)
        var color = presentation.chat.textColor(incoming, bubbled)
        guard let state = entry.additionalData.transribeState else {
            if message.audioTranscription != nil {
                return .init(state: .state(.collapsed(true)), text: nil, isPending: false, fontColor: color, backgroundColor: background)
            }
            let locked = context.audioTranscriptionTrial.cooldownUntilTime.map { $0 > Int32(Date().timeIntervalSince1970) } ?? false
            return .init(state: locked ? .locked : .possible, text: nil, isPending: pending, fontColor: color, backgroundColor: background)
        }
        var transcribed: String?
        switch state {
        case let .revealed(success):
            if !success {
                transcribed = L.chat.voiceTransribeError
                color = grayText
            } else if let result = message.audioTranscription, !result.text.isEmpty {
                transcribed = result.text
            }
        case .loading:
            pending = true
        default:
            break
        }
        let mayItems = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        let text = transcribed.map { transcribed in
            FoldingTextLayout.make(.initialize(string: transcribed, color: color, font: .normal(presentation.fontSize)), context: context, revealed: Set(), takeLayout: { [weak interaction] attr in
                let layout = TextViewLayout(attr, alignment: .left, selectText: presentation.chat.selectText(incoming, bubbled), strokeLinks: presentation.chat.strokeLinks(incoming, bubbled),
                                            alwaysStaticItems: true, disableTooltips: false, mayItems: mayItems)
                if let interaction { restrictCopying(layout.interactions, message: message, layout: layout, chatInteraction: interaction) }
                return layout
            })
        }
        return .init(state: .state(state), text: text, isPending: pending, fontColor: color, backgroundColor: background)
    }

    static func text(_ source: NSAttributedString, width: CGFloat) -> ChatHostSelectableText? {
        guard let host = TextSystem.prepareSingleLine(source, maxWidth: width, centered: false) else { return nil }
        return ChatHostSelectableText(host: host, string: source, interactions: TextViewInteractions(), mayItems: false, alwaysStaticItems: true)
    }

    static func prepareFileName(_ text: String, color: NSColor, width: CGFloat) -> LoomHostTextLayout? {
        let font = NSFont.medium(.text)
        let source = NSAttributedString.initialize(string: text, color: color, font: font)
        guard let layout = TextSystem.prepareSingleLine(source, maxWidth: .greatestFiniteMagnitude, centered: false),
              let line = layout.lines.first else { return nil }
        let lineWidth = line.chatRawTrimmedWidth
        guard lineWidth >= width else { return layout }
        let token = NSAttributedString(string: "…", attributes: [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
        let ellipsis = CTLineCreateWithAttributedString(token)
        let truncated = CTLineCreateTruncatedLine(line, Double(width), .middle, ellipsis) ?? ellipsis
        let size = CGSize(width: truncated.chatTrimmedWidth,
                          height: layout.size.height)
        return LoomHostTextLayout(lines: [truncated], origins: layout.origins, size: size, lineHeight: layout.lineHeight,
                                  string: source, paletteIdentity: 0, supported: true)
    }

    private init?(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  attachment: Message, file: TelegramMediaFile, media: Media, isRead: Bool, itemType: ChatItemType) {
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let incoming = attachment.isIncoming(context.account, bubbled)
        let delivery = ChatCompactChrome.Delivery.state([attachment], updating: entry.additionalData.updatingMedia != nil)
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        self.isCopyProtected = attachment.isCopyProtected(cachedData: interaction.presentation.cachedData)
        if bubbled {
            guard var chrome = ChatCompactChrome.layout(attachment, itemType: itemType, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, status: true) else { return nil }
            chrome.forward = ChatCompactForward.source(attachment, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
            chrome.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(entry)
            chrome.pin = ChatCompactMediaItem.pin([attachment], overlay: false, incoming: incoming, presentation: presentation)
            guard chrome.attachEdit([attachment], interaction: interaction, presentation: presentation, isIncoming: incoming),
                  let paid = ChatCompactChrome.paid(attachment, presentation: presentation, isIncoming: incoming, lead: chrome.insets.rightLead) else { return nil }
            chrome.paid = paid
            chrome.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
            self.mediaChrome = chrome
            self.listChrome = nil
        } else {
            guard var list = ChatCompactChrome.List(attachment, itemType: itemType, interaction: interaction, presentation: presentation,
                                                    incoming: incoming, read: isRead, storyAvatar: entry.additionalData.authorStoryStats != nil,
                                                    delivery: delivery),
                  list.attach(attachment, entry: entry, interaction: interaction, presentation: presentation) else { return nil }
            self.listChrome = list
            self.mediaChrome = nil
        }
        guard let comments = ChatCompactChrome.media(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                                     chat: listChrome?.chat ?? mediaChrome?.chat) else { return nil }
        self.comments = comments
        let time = Date(timeIntervalSince1970: TimeInterval(attachment.timestamp) - context.timeDifference)
        let stamp = NSAttributedString.initialize(string: ChatCompactChrome.stampTime(attachment, interaction: interaction, date: time),
                                                  color: presentation.chat.grayText(incoming, true), font: .normal(.small))
        guard let date = listChrome?.date ?? Self.text(stamp, width: 500) else { return nil }
        let above: Bool
        let below: Bool
        switch itemType {
        case let .Short(_, _, header):
            above = header == .short
            below = true
        case let .Full(_, _, header):
            above = header == .short
            below = false
        }
        let neighbors = ChatHistoryMetrics.bubbleNeighbors(mergedAbove: above, mergedBelow: below, side: false)
        let mediaPresentation = ChatMediaPresentation.make(for: attachment, account: context.account, renderType: entry.renderType, theme: presentation)
        let parameters = ChatCompactAttachmentParameters(isWebpage: false, presentation: mediaPresentation, media: file,
                                                          automaticDownload: entry.additionalData.automaticDownload.isDownloable(attachment),
                                                          autoplayMedia: entry.autoplayMedia)
        parameters.chatLocationInput = interaction.chatLocationInput
        parameters.chatMode = interaction.mode
        parameters.feedInteraction = interaction
        parameters.isProtected = isCopyProtected
        let updatingMedia = entry.additionalData.updatingMedia
        parameters.getUpdatingMediaProgress = { _ in
            if let updatingMedia, case .update = updatingMedia.media {
                return .single(updatingMedia.progress)
            }
            return .single(nil)
        }
        parameters.cancelOperation = { [weak interaction] message, media in
            guard let interaction else { return }
            if updatingMedia != nil {
                interaction.interactionContext.account.pendingUpdateMessageManager.cancel(messageId: message.id)
            } else if let file = media as? TelegramMediaFile {
                messageMediaFileCancelInteractiveFetch(context: interaction.interactionContext, messageId: message.id, file: file)
            }
        }
        switch media {
        case .file:
            kind = .file
            voiceDuration = nil
            parameters.fileThumb = mediaPresentation.fileThumb
        case let .voice(waveform, duration):
            kind = .voice
            voiceDuration = .initialize(string: .durationTransformed(elapsed: duration), color: mediaPresentation.grayText, font: .normal(.text))
            let transcription = Self.transcription(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                                   grayText: mediaPresentation.grayText, incoming: incoming, bubbled: bubbled)
            parameters.voice = .init(waveform: waveform, duration: duration, showPlayer: interaction.inlineAudioPlayer,
                                     transcribe: { [weak interaction] in interaction?.transcribeAudio(attachment) }, transcription: transcription)
        }
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.attachment = attachment
        self.compactReply = !bubbled ? listChrome?.reply : ChatCompactReply(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                             incoming: incoming, bubbled: true, hasBubble: true)
        self.file = file
        self.itemType = itemType
        self.isIncoming = incoming
        self.parameters = parameters
        self.fileName = file.fileName ?? "Unknown.file"
        self.captionString = attachment.text.isEmpty ? nil : ChatCompactCaption.string(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                                                                       incoming: incoming, bubbled: bubbled)
        self.captionDecorations = ChatCompactCaption.decorations(captionString, presentation: presentation, incoming: incoming, bubbled: bubbled, interactions: captionInteractions,
                                                                  searchQuery: entry.additionalData.highlightFoundText?.query)
        self.captionRich = ChatCompactCaption.Rich.make(captionString, message: attachment, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled)
        self.markupSource = ChatCompactChrome.markupSource(attachment, entry: entry, presentation: presentation, isIncoming: incoming).source
        self.mask = messageBubbleMaskImage(incoming: incoming, neighbors: neighbors)
        self.date = date
        self.state = bubbled ? (incoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : presentation.icons.chatReadMarkInBubble1_outgoing) : listChrome?.state
        self.read = bubbled ? (!incoming && !interaction.isLogInteraction && isRead && !delivery.sending && !delivery.failed ? presentation.icons.chatReadMarkInBubble2_outgoing : nil) : listChrome?.read
        super.init(size, stableId: entry.stableId)
        parameters.showMedia = { [weak self] message in self?.openGallery(message) }
        guard makeSize(size.width, oldWidth: 0), captionString == nil || layout.caption != nil else { return nil }
        captionInteractions.menuItems = { [weak self] type in
            guard let self else { return .single([]) }
            return chatMenuItems(for: self.attachment, entry: self.entry, textLayout: (self.caption, type), chatInteraction: self.chatInteraction)
        }
        captionInteractions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
        captionInteractions.processURL = { [weak self] link in
            guard let self else { return }
            self.chatInteraction.processMessageLink(link, messageId: self.attachment.id)
        }
        captionInteractions.copyToClipboard = { text in
            copyToClipboard(text)
        }
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if layout != nil, layoutWidth == width { return super.makeSize(width, oldWidth: oldWidth) }
        guard let prepared = Self.prepare({ self.measure(width) }) else {
            return layout != nil && super.makeSize(width, oldWidth: oldWidth)
        }
        parameters.waveformWidth = kind == .voice ? prepared.content.width - 50 - (parameters.voice?.transcription == nil ? 0 : 35) : 0
        layout = prepared
        layoutWidth = width
        if let text = prepared.caption, let captionString {
            let selected = caption?.selectedRange
            caption = ChatHostSelectableText(host: text, string: captionString, interactions: captionInteractions, alwaysStaticItems: true, selectText: presentation.chat.selectText(isIncoming, isBubbled))
            if let selected { caption?.selectedRange = selected }
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private func captionBody(_ caption: NSAttributedString, width: CGFloat) -> LoomHostTextLayout? {
        guard let captionRich else { return ChatCompactTextLayout.body(caption, maxWidth: width, decorations: captionDecorations) }
        captionRichBody = captionRich.body(caption, width: width)
        return captionRichBody?.host
    }

    private func measure(_ width: CGFloat) -> Layout? {
        typealias Geometry = ChatCompactRowGeometry
        let commentsHeight = comments == nil ? 0 : ChatCompactChrome.Comments.height
        let available = listChrome?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: mediaChrome?.insets ?? .none)
        let forward = ChatCompactForward.measure(mediaChrome?.forward, blockWidth: available)
        let header = mediaChrome?.header?.measured(blockWidth: available)
        var insets = mediaChrome?.insets(forward: forward) ?? .none
        insets.nameWidth = header?.nameWidth ?? 0
        let block = kind == .voice && isBubbled ? min(max(64, available), 200) : max(64, available)
        let rightHeight = Geometry.rightHeight
        let right = listChrome?.right ?? Geometry.rightFrames(.init(date: date.layoutSize, state: state?.backingSize, read: read?.backingSize, sending: sending,
                                                                    failed: isFailed ? presentation.icons.sentFailed.backingSize : nil), isIncoming: isIncoming, leading: insets.rightLead)
        let rightSize = CGSize(width: right.width, height: rightHeight)
        let fileLabels: FileLabels?
        var voiceExtra: CGFloat = 0
        var caption: LoomHostTextLayout?
        var captionLast: (width: CGFloat, single: Bool)?
        let duration: ChatHostSelectableText?
        let contentWidth: CGFloat
        var dateBelow: Bool
        let reactionsWidth: CGFloat
        if let voiceDuration {
            let label = Self.text(voiceDuration, width: block - 50)
            let reserve: CGFloat = parameters.voice?.transcription == nil ? 0 : 35
            contentWidth = isBubbled ? max(reserve + 51, block) : min(250 + reserve + 50, block)
            dateBelow = (label?.layoutSize.width ?? 0) + 50 + right.width + Geometry.dateGap > contentWidth
            if let height = parameters.voice?.transcription?.makeSize(contentWidth)?.height {
                voiceExtra = height + 5 + (captionString == nil ? rightHeight : 0)
            }
            duration = label
            fileLabels = nil
            reactionsWidth = block
        } else {
            let left: CGFloat = hasThumb ? 80 : 50
            let labelWidth = block - left
            let labels = ChatFileLayoutParameters.labels(file: file, presentation: parameters.presentation, isIncoming: isIncoming, isChatRelated: true, isCopyProtected: isCopyProtected)
            guard let download = Self.text(labels.download, width: labelWidth),
                  let finder = Self.text(labels.finder, width: labelWidth),
                  let save = Self.text(labels.save, width: labelWidth),
                  let uploading = ChatCompactTextLayout.body(labels.uploading, maxWidth: labelWidth),
                  let downloading = ChatCompactTextLayout.body(labels.downloading, maxWidth: labelWidth),
                  let name = Self.prepareFileName(fileName, color: parameters.presentation.text, width: labelWidth) else { return nil }
            let statusWidth = max(uploading.size.width, downloading.size.width, finder.layoutSize.width, save.layoutSize.width) + left
            contentWidth = min(block, max(statusWidth, name.size.width + left, download.layoutSize.width + left))
            dateBelow = !hasThumb && contentWidth < statusWidth + right.width + Geometry.dateGap
            reactionsWidth = block
            duration = nil
            fileLabels = .init(name: name, download: download, finder: finder, save: save)
        }
        if let captionString, listChrome != nil {
            guard let text = captionBody(captionString, width: max(1, contentWidth - ChatHistoryMetrics.defaultContentInnerInset)) else { return nil }
            caption = text
            dateBelow = false
        } else if let captionString {
            guard let text = captionBody(captionString, width: max(1, contentWidth - Geometry.innerInset - ChatHistoryMetrics.defaultContentInnerInset)) else { return nil }
            caption = text
            if let last = Geometry.lastLine(text) {
                captionLast = last
                if last.single {
                    dateBelow = Geometry.leftInset + insets.avatarInset + last.width + right.width + Geometry.dateGap > available
                } else {
                    dateBelow = max(contentWidth, insets.nameWidth - 8, insets.forwardWidth) < last.width + right.width + Geometry.dateGap
                }
            } else {
                dateBelow = true
            }
        }

        if let listChrome {
            let header = listChrome.header(width: kind == .voice ? block : listChrome.blockWidth(width))
            let content = listChrome.contentFrame(size: CGSize(width: contentWidth, height: hasThumb ? 70 : 40), header: header, media: true)
            let inset = ChatHistoryMetrics.defaultContentInnerInset
            let captionFrame = caption.map {
                ChatRowGeometry.captionFrame(contentFrame: content, size: $0.size, offset: 0, invertedOffset: 0, contentInset: inset,
                                             innerInset: inset, elementsInset: 0, invertMedia: false, isBubbled: false)
            }
            var listReactions: CGRect?
            if let reactions = reactionsLayout {
                reactions.measure(for: listChrome.blockWidth(width))
                listReactions = CGRect(x: content.minX, y: max(content.maxY, captionFrame?.maxY ?? 0) + Geometry.reactionsInset, width: reactions.size.width, height: reactions.size.height)
            }
            let markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: content.width, scale: System.backingScale) }
            let extra = (caption.map { $0.size.height + inset } ?? 0) + commentsHeight
                + (listReactions.map { Geometry.reactionsInset + $0.height } ?? 0) + (markup.map { inset + $0.source.height } ?? 0)
            return Layout(file: fileLabels, duration: duration, forward: nil, caption: caption, captionFrame: captionFrame, header: nil, content: content, bubble: .zero, stamp: listChrome.stamp(width: width),
                          right: right, listHeader: header, reactions: listReactions, markup: markup, height: listChrome.height(content: content, extra: extra))
        }

        var bubbleWidth = contentWidth + Geometry.innerInset
        var reactionsSize: CGSize?
        if let reactions = reactionsLayout {
            reactions.measure(for: reactionsWidth)
            reactionsSize = reactions.size
            let last = reactions.lastLineSize.width
            let titleWidth = max(insets.forwardWidth, insets.nameWidth - 8)
            if reactions.oneLine {
                dateBelow = Geometry.leftInset + insets.avatarInset + insets.forwardInset + last + right.width + Geometry.dateGap > reactionsWidth
            } else {
                dateBelow = max(contentWidth, titleWidth) < last + right.width + Geometry.dateGap
            }
            if !dateBelow, right.width > 0, reactions.oneLine {
                var w = max(contentWidth, last)
                if w + right.width < reactionsWidth {
                    w += last + right.width > contentWidth ? right.width + Geometry.dateGap + Geometry.bubbleInset * 2 : Geometry.innerInset
                } else {
                    w += max(0, last + right.width + Geometry.dateGap - w) + Geometry.innerInset
                }
                bubbleWidth = w
            }
            bubbleWidth = max(bubbleWidth, reactions.size.width + Geometry.innerInset)
        }
        compactReply?.measureBubble(blockWidth: block, fillWidth: max(contentWidth, insets.nameWidth, insets.forwardWidth))
        let hasHeader = compactReply != nil || insets.headerHeight > 0
        let headerHeight = insets.headerHeight + (compactReply?.contentInset ?? 0) + (hasHeader ? ChatHistoryMetrics.defaultContentInnerInset : 0)
        let rowHeight: CGFloat = (hasThumb ? 70 : 40) + voiceExtra
        let captionHeight = caption.map { $0.size.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
        let height = rowHeight + 2 * Geometry.topOffset + headerHeight + captionHeight + (dateBelow ? rightHeight : 0)
            + (reactionsSize.map { Geometry.reactionsInset + $0.height } ?? 0) + commentsHeight
        if let last = captionLast, last.single, !dateBelow {
            var w = max(contentWidth, last.width)
            if w + right.width < available {
                w += last.width + right.width > contentWidth ? right.width + Geometry.dateGap + Geometry.bubbleInset * 2 : Geometry.innerInset
            } else {
                w += max(0, last.width + right.width + Geometry.dateGap - w) + Geometry.innerInset
            }
            bubbleWidth = w
        }
        bubbleWidth = max(bubbleWidth, max(insets.nameWidth, insets.forwardWidth, compactReply?.model.size.width ?? 0) + Geometry.innerInset, comments?.width ?? 0)
        let bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: width,
                                                      layoutFrame: CGRect(x: Geometry.leftInset + insets.avatarInset, y: 2, width: bubbleWidth, height: height - 4),
                                                      leftInset: isIncoming ? 0 : Geometry.leftInset, isIncoming: isIncoming, isCenteredThread: false))
        let content = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: Geometry.leftInset, y: Geometry.topOffset + headerHeight),
                                                         size: CGSize(width: contentWidth, height: rowHeight), bubbleFrame: bubble, isBubbled: true,
                                                         isIncoming: isIncoming, bubbleInset: Geometry.bubbleInset, additionInset: Geometry.additionInset))
        compactReply?.place(content: content, incoming: isIncoming, bubbled: true, headerHeight: insets.headerHeight, top: Geometry.topOffset)
        var stamp = ChatRowGeometry.Timestamp()
        stamp.rowWidth = width
        stamp.size = rightSize
        stamp.rightInset = Geometry.rightInset
        stamp.topOffset = Geometry.topOffset
        stamp.bubbleFrame = bubble
        stamp.contentFrame = content
        stamp.isBubbled = true
        stamp.hasBubble = true
        stamp.isIncoming = isIncoming
        stamp.bubbleInset = Geometry.bubbleInset
        stamp.additionInset = Geometry.additionInset
        stamp.commentsHeight = commentsHeight
        let captionFrame = caption.map {
            ChatRowGeometry.captionFrame(contentFrame: content, size: $0.size, offset: 0, invertedOffset: 0, contentInset: ChatHistoryMetrics.defaultContentInnerInset,
                                         innerInset: ChatHistoryMetrics.defaultContentInnerInset, elementsInset: 0, invertMedia: false, isBubbled: true)
        }
        let reactionsTop = max(content.maxY, captionFrame?.maxY ?? 0)
        let reactions = reactionsSize.map { CGRect(x: content.minX, y: reactionsTop + Geometry.reactionsInset, width: $0.width, height: $0.height) }
        let markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: bubble.width - Geometry.additionInset, scale: System.backingScale) }
        let markupHeight = markup.map { ChatCompactChrome.markupInset + $0.source.height } ?? 0
        return Layout(file: fileLabels, duration: duration, forward: forward, caption: caption, captionFrame: captionFrame, header: header, content: content, bubble: bubble, stamp: ChatRowGeometry.timestampFrame(stamp), right: right, reactions: reactions, markup: markup, height: height + markupHeight)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { layout.bubble }
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    func activate(_ anchor: String) -> Bool {
        ChatCompactChrome.activateMarkup(anchor, markup: layout.markup, message: attachment, interaction: chatInteraction) ?? false
    }

    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard width == layoutWidth else { return nil }
        audioLive = live
        var backdrop = self.backdrop
        guard !isBubbled || backdrop != nil else { return nil }
        var fillMode = ChatLoomTextBubble.stretchFill
        var families = kind.family
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        backdrop = outgoingFill.apply(backdrop)
        fillMode = outgoingFill.mode
        if outgoingFill.isGradient { families.insert(.gradient) }
        var drawn = ChatLoomDrawnAudio(kind: kind, item: self, message: attachment, file: file, live: live, messageId: attachment.id,
                                       stableId: attachment.stableId, backdrop: backdrop, fillMode: fillMode, content: layout.content)
        drawn.families = kind == .file ? families.union(.links) : families
        drawn.stampFrame = stampFrame
        if let listChrome {
            let chrome = listChrome.drawing(row: self, header: layout.listHeader, stamp: stampFrame)
            drawn.chrome = chrome
            drawn.families.formUnion(chrome.families)
        } else {
            let chrome = drawnMediaChrome
            drawn.chrome = chrome
            drawn.families.formUnion(chrome.families)
        }
        if let frame = layout.right.date {
            guard drawn.add("d", date, at: frame.offsetBy(dx: stampFrame.minX, dy: stampFrame.minY).origin) != nil else { return nil }
        }
        drawn.marks = statusMarks
        if let caption, let frame = layout.captionFrame {
            guard let rect = drawn.add("t", caption, at: frame.origin) else { return nil }
            drawn.mediaRegions.append((.caption, rect))
            if let rich = captionRichBody {
                let runs = rich.runs(origin: frame.origin)
                drawn.textRuns += runs
                drawn.regions += runs.map { (region: $0.region, frame: $0.frame) }
                drawn.families.insert(.richText)
            }
        }
        if let labels = layout.file {
            guard drawn.addFile(self, presentation: parameters.presentation, name: .prepared(labels.name, parameters.presentation.text), fileName: fileName, download: labels.download,
                                finder: labels.finder, save: labels.save, hasThumb: hasThumb, hasModelPreview: false, size: layout.content.size,
                                file: file, message: attachment, live: live) else { return nil }
        } else if let voice = parameters.voice, let duration = layout.duration {
            guard drawn.addVoice(scale: presentation.scaleFactor, presentation: parameters.presentation, waveform: voice.waveform,
                                 waveformWidth: parameters.waveformWidth, duration: duration, transcription: voice.transcription,
                                 size: layout.content.size, message: attachment, live: live) else { return nil }
        } else {
            return nil
        }
        if let reactions = layout.reactions {
            guard ChatLoomTextBubble.valid(reactions) else { return nil }
            drawn.families.insert(.reactions)
            drawn.reactions = reactions
            drawn.regions.append((.reactions, reactions))
        }
        if let markup = layout.markup {
            let origin: CGPoint
            if isBubbled {
                origin = CGPoint(x: layout.bubble.minX + (isIncoming ? ChatCompactRowGeometry.additionInset : 0), y: layout.bubble.maxY + ChatCompactChrome.markupInset)
            } else {
                let bottom = max(layout.content.maxY, layout.captionFrame?.maxY ?? 0, layout.reactions?.maxY ?? 0)
                origin = CGPoint(x: layout.content.minX, y: bottom + ChatHistoryMetrics.defaultContentInnerInset)
            }
            drawn.addMarkup(markup, origin: origin, outer: isBubbled ? 12 : .cornerRadius)
        }
        drawn.tracks = [.init(slot: "", kind: kind, message: attachment, file: file, parameters: parameters)]
        if let live {
            drawn.body["l"] = .record(live.initial(kind: kind, parameters: parameters, item: self, message: attachment, file: file))
        }
        return drawn
    }

    fileprivate var statusMarks: [ChatLoomTextBubble.Check] {
        [(state, layout.right.state), (read, layout.right.read)].compactMap { image, frame in
            guard let image, let frame else { return nil }
            return .init(image: image, frame: frame.offsetBy(dx: stampFrame.minX, dy: stampFrame.minY))
        }
    }

    fileprivate var backdrop: ChatLoomBubbleBackdrop? {
        guard isBubbled else { return nil }
        return ChatLoomBubbleBackdrop.make(mask: mask.0, insets: mask.1, frame: layout.bubble, incoming: isIncoming, presentation: presentation)
    }

    var contentFrame: CGRect { layout.content }
    var stampFrame: CGRect { layout.stamp.offsetBy(dx: listStampShift, dy: 0) }

    private func openGallery(_ message: Message) {
        showChatGallery(context: context, message: message, interactionDelegate, parameters, type: message.containsSecretMedia ? .secret : .history,
                        chatMode: chatInteraction.mode, chatLocation: chatInteraction.chatLocation, contextHolder: chatInteraction.contextHolder(),
                        cachedPeerData: chatInteraction.presentation.cachedData, analyticsContext: chatInteraction.captureAnalyticsContext())
    }

    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return true
        }
        return super.accessibilityPerformPress()
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = [NSAccessibilityCustomAction(name: L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
            self?.view?.accessibilityPerformShowMenu() ?? false
        }]
        if chatInteraction.presentation.canReplyInRestrictedMode {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        if layout.file != nil, !isCopyProtected, let needsSave = audioLive?.localFileNeedsSave(message: attachment.id, file: file) {
            actions.insert(NSAccessibilityCustomAction(name: needsSave ? L.messages.fileStateSave : L.messages.fileStateLocal) { [weak self] in
                guard let self, self.audioLive?.localFileNeedsSave(message: self.attachment.id, file: self.file) == needsSave else { return false }
                if needsSave {
                    saveToDownloadFolder(self.file, messageId: self.attachment.id, account: self.context.account, window: self.context.window)
                } else {
                    showInFinder(self.file, account: self.context.account)
                }
                return true
            }, at: 0)
        }
        return actions
    }

    func toggleSelect() {
        historyRowActions.selectMessage(in: self)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: attachment, entry: entry, textLayout: caption.map { ($0, nil) }, chatInteraction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        .attachment(self, message: attachment)
    }

    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled, layout != nil else { return nil }
        return ChatCompactChrome.Delivery.make(sending: layout.right.sending?.offsetBy(dx: stampFrame.minX, dy: stampFrame.minY),
                                               failed: layout.right.failed?.offsetBy(dx: stampFrame.minX, dy: stampFrame.minY),
                                               clock: ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: true, incoming: isIncoming),
                                               presentation: presentation)
    }
}
