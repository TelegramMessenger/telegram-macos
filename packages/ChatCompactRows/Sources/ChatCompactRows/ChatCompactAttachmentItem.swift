import TelegramMedia
import ChatCore
import ChatDrawnRows
import Cocoa
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import HTMLBubbles
import InputTextView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import Colors
import InputView
import Quartz.ImageKit

public final class ChatCompactAttachmentParameters: ChatMediaGalleryParameters {
    public struct Voice {
        public let waveform: AudioWaveform?
        public let showPlayer: (APController) -> Void
        public let transcribe: () -> Void
        public let transcription: ChatMediaVoiceLayoutParameters.TranscribeData?
    }

    public var voice: Voice?
    public var waveformWidth: CGFloat = 0
    fileprivate(set) var fileThumb: CGImage?
}

public final class ChatCompactAttachmentItem: HostedRowItem, ChatCompactMediaChromeRow, ChatCompactListRow, ChatReactionsRow {
    struct FileLabels {
        let name: LoomHostTextLayout
        let download: ChatHostSelectableText
        let finder: ChatHostSelectableText

        init?(file: TelegramMediaFile, width: CGFloat, download: ChatTextSpans, finder: ChatTextSpans, color: NSColor) {
            let title = ChatTextSpans(file.fileName ?? "Unknown.file", color: color, font: .medium(.text))
            guard let name = title.layout(width: width, lines: 1, alignment: .leading, mode: .standard, truncation: .middle)?.host,
                  let download = ChatCompactAttachmentItem.text(download, width: width),
                  let finder = ChatCompactAttachmentItem.text(finder, width: width) else { return nil }
            self.name = name
            self.download = download
            self.finder = finder
        }
    }

    private struct Layout {
        let file: FileLabels?
        let duration: ChatHostSelectableText?
        let forward: ChatCompactForward.Header?
        let caption: ChatCompactCaption.Layout?
        let captionFrame: CGRect?
        let header: ChatCompactChrome.Header?
        let content, bubble, stamp: CGRect
        let right: ChatCompactRowGeometry.RightFrames
        var listHeader: ChatCompactChrome.List.Header? = nil
        var reactions: CGRect? = nil
        let markup: ChatCompactChrome.Markup?
        let height: CGFloat
        var leading = false
    }

    private static let preparationQueue = DispatchQueue(label: "chat.history.attachments", qos: .userInitiated)

    public let entry: ChatHistoryEntry
    public let chatInteraction: ChatInteraction
    public let presentation: TelegramPresentationTheme
    public let attachment: Message
    public var parent: Message { attachment }
    public let file: TelegramMediaFile
    public let kind: ChatLoomDrawnAudio.Kind
    public let isIncoming: Bool
    public let itemType: ChatItemType
    public let listChrome: ChatCompactChrome.List?
    public let parameters: ChatCompactAttachmentParameters
    public let compactReply: ChatCompactReply?
    private let neighbors: MessageBubbleImageNeighbors
    private var mask: (CGImage, NSEdgeInsets) { messageBubbleMaskImage(incoming: leading, neighbors: neighbors) }
    public var leading: Bool { layout?.leading ?? isIncoming }
    private let date: ChatHostSelectableText
    private let state, read: CGImage?
    private let statusLook: ChatHistoryStatus.Look
    public let sending, isFailed: Bool
    private let isCopyProtected: Bool
    private let voiceDuration: ChatTextSpans?
    private let captionString: ChatCompactCaption.Text?
    private let captionDecorations: ChatCompactTextLayout.Decorations?
    private let markupSource: ChatCompactChrome.MarkupSource?
    private var captionRich: ChatCompactCaption.Rich?
    private let captionInteractions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
    public private(set) var caption: ChatHostSelectableText?
    private var hasThumb: Bool { kind == .file && !file.previewRepresentations.isEmpty }
    private var layout: Layout!
    private var layoutWidth: CGFloat = 0
    public private(set) lazy var reactionsLayout: ChatReactionsLayout? = ChatCompactReactions.layout(attachment, entry: entry, interaction: chatInteraction,
                                                                                            presentation: presentation, isIncoming: isIncoming, isList: false,
                                                                                            canApply: { [weak self] in self != nil })

    public override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        let anchor = historyResizeAnchor(previous: previous)
        return anchor != nil && kind == .voice && parameters.voice?.transcription != nil ? .top : anchor
    }

    public var renderType: ChatItemRenderType { entry.renderType }
    public var hasBubble: Bool { isBubbled }
    public let mediaChrome: ChatCompactChrome.Layout?
    public let comments: ChatCompactChrome.Comments?
    public var chromeBubble: CGRect { layout.bubble }
    public var chromeContent: CGRect { layout.content }
    public var chromeStamp: CGRect { layout.stamp }
    public var forwardHeader: ChatCompactForward.Header? { layout.forward }
    public var mediaHeader: ChatCompactChrome.Header? { layout.header }
    public var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true) }
    public override var height: CGFloat { layout.height + bubbleGapDelta }
    public override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != attachment.id }
    public override var instantlyResize: Bool { kind == .voice }
    public override var backdorColor: NSColor { .clear }
    public override var accessibilityLabel: String? {
        let forward: Value = if case let .from(sender)? = ChatCompactForward.accessibility(attachment) { .string(sender) } else { .null }
        return Self.accessibility.value("describeAttachment", [["file": .bool(kind == .file), "fileName": .string(file.fileName ?? "Unknown.file"), "forwardedFrom": forward]], slot: "attachmentLabel")?.asString
    }
    private static let accessibility = ChatPresentationDocument("chat.history.accessibility", bundle: .module)
    public var finderLabel: ChatTextValue? { layout.file?.finder.value }
    public override var accessibilityValue: String? { layout.duration?.value.string ?? layout.file?.download.value.string }
    public override var accessibilityIsSelected: Bool { chatInteraction.presentation.isSelectedMessageId(attachment.id) }
    public var fullDate: String {
        ChatMessageFullDate(attachment, timeDifference: context.timeDifference, untilOnline: .replacesText,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.edit ?? mediaChrome?.edit)?.date).text
    }

    private enum Media {
        case file
        case voice(AudioWaveform?, Double)
    }

    public static func isAttachmentEntry(_ entry: ChatHistoryEntry) -> Bool {
        guard case let .MessageEntry(message, _, _, render, _, _, _) = entry,
              message.media.count == 1, let file = message.media.first as? TelegramMediaFile else { return false }
        return render == .bubble || (!file.isInstantVideo && !file.isVideo && !file.isMusic && !file.isAnimated && !ChatCompactChrome.showsSticker(file, in: message))
    }

    public static let roundTranscriptionWaveform = "DAAOAAkACQAGAAwADwAMABAADQAPABsAGAALAA0AGAAfABoAHgATABgAGQAYABQADAAVABEAHwANAA0ACQAWABkACQAOAAwACQAfAAAAGQAVAAAAEwATAAAACAAfAAAAHAAAABwAHwAAABcAGQAAABQADgAAABQAHwAAAB8AHwAAAAwADwAAAB8AEwAAABoAFwAAAB8AFAAAAAAAHwAAAAAAHgAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAAAA="

    private static func eligibleMedia(_ entry: ChatHistoryEntry, interaction: ChatInteraction) -> Media? {
        guard case let .MessageEntry(message, _, _, _, _, _, data) = entry, let file = message.media.first as? TelegramMediaFile,
              ChatCompactChrome.historyMode(interaction) || interaction.mode == .scheduled || ChatCompactTextEntry.businessInput(interaction.mode),
              ChatCompactRowHelpers.mediaEligible(message, data: data, interaction: interaction, allowsViewOnce: file.isVoice) else { return nil }
        let additional = data.additionData
        guard file.isVoice || (additional.transcribeTranslate == nil && !additional.transcribeTranslateLoading) else { return nil }
        let transcribesRound = file.isInstantVideo && additional.showsTranscript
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

    public static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactAttachmentItem? {
        guard let media = eligibleMedia(entry, interaction: interaction),
              case let .MessageEntry(message, _, read, _, type, _, _) = entry,
              let file = message.media.first as? TelegramMediaFile else { return nil }
        return prepare {
            ChatCompactAttachmentItem(size, entry: entry, interaction: interaction, presentation: presentation,
                                      attachment: message, file: file, media: media, isRead: read, itemType: type)
        }
    }

    public static func prepare<T>(_ work: @escaping () -> T) -> T {
        ChatCompactRowHelpers.prepareMedia(work, on: preparationQueue)
    }

    private static func transcription(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                      grayText: NSColor, incoming: Bool, bubbled: Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData? {
        if entry.additionalData.usesLocalVoiceTranscription {
            return ChatCompactRowsHooks.shared.localVoiceTranscription(message, entry, interaction, presentation, grayText, incoming, bubbled)
        }
        let context = interaction.interactionContext
        guard interaction.mode.customChatContents?.kind.isAIAssistant != true, canTranscribeMessage(message, context: context) else { return nil }
        let background = (incoming || !bubbled ? presentation.colors.accent : presentation.chat.bubble(false, true).grayText).withAlphaComponent(0.1)
        let result = message.audioTranscription, query = entry.additionalData.highlightFoundText?.query
        let finished = result.map { !$0.isPending && $0.error == nil && !$0.text.isEmpty } == true
        let explicit = entry.additionalData.transribeState
        let color = explicit == .revealed(false) ? grayText : presentation.chat.bubble(incoming, bubbled).text
        let pending = explicit == .loading || result?.isPending == true
        guard let state = finished && (explicit == nil || query != nil) ? TranscribeAudioState.revealed(true) : explicit else {
            let locked = context.audioTranscriptionTrial.cooldownUntilTime.map { $0 > Int32(Date().timeIntervalSince1970) } ?? false
            return .init(state: result != nil ? .state(.collapsed(true)) : locked ? .locked : .possible, transcript: nil, isPending: pending, fontColor: color, backgroundColor: background)
        }
        let translation = entry.additionalData.transcribeTranslate.flatMap { $0.isEmpty ? nil : $0 }
        let transcribed = state == .revealed(false) ? L.chat.voiceTransribeError : state == .revealed(true) ? (translation ?? result?.text) : nil
        let transcript = transcribed.map {
            Self.transcript($0, color: color, message: message, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled, query: query)
        }
        let words = state == .revealed(true) && finished && translation == nil ? result.map(LocalVoiceTranscript.cloudWords) ?? [] : []
        return .init(state: .state(state), transcript: transcript, isPending: pending, isTranslateLoading: entry.additionalData.transcribeTranslateLoading, fontColor: color, backgroundColor: background,
                     timedWords: words, preview: explicit == nil && query == nil)
    }

    public static func transcript(_ text: String, color: NSColor, message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                                  incoming: Bool, bubbled: Bool, query: String? = nil) -> ChatMediaVoiceLayoutParameters.Transcript {
        let mayItems = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        let interactions = TextViewInteractions()
        ChatCompactRowsHooks.shared.restrictCopyingWhen(interactions, message, interaction, { !mayItems })
        let bubble = presentation.chat.bubble(incoming, bubbled)
        if let query, !query.isEmpty {
            let source = text.hasPrefix("\n") ? String(text.dropFirst()) : text
            let terms = query.lowercased().split { !$0.isLetter && !$0.isNumber }
            var styles: [(NSRange, NSColor?, NSFont?, Any?)] = []
            source.enumerateSubstrings(in: source.startIndex..<source.endIndex, options: .byWords) { value, range, _, _ in
                guard let word = value?.lowercased(), terms.contains(where: {
                    Double(word.commonPrefix(with: String($0)).count) > 0.63 * Double(max(word.count, $0.count))
                }) else { return }
                styles.append((NSRange(range, in: source), bubble.link, .bold(presentation.fontSize), nil))
            }
            let spans = ChatTextSpans(source, color: color, font: .normal(presentation.fontSize), styles: styles)
            return .init(spans, range: NSRange(location: text.utf16.count - source.utf16.count, length: source.utf16.count),
                         interactions: interactions, mayItems: mayItems, selectText: bubble.selectText, strokeLinks: bubble.strokeLinks)
        }
        return .init(text, color: color, font: .normal(presentation.fontSize), interactions: interactions, mayItems: mayItems,
                     selectText: bubble.selectText, strokeLinks: bubble.strokeLinks)
    }

    public static func text(_ source: ChatTextSpans, width: CGFloat) -> ChatHostSelectableText? {
        guard let layout = source.layout(width: width, lines: 1, alignment: .leading, mode: .singleLine) else { return nil }
        return ChatHostSelectableText(host: layout.host, value: source, interactions: TextViewInteractions(), mayItems: false, alwaysStaticItems: true)
    }

    private init?(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  attachment: Message, file: TelegramMediaFile, media: Media, isRead: Bool, itemType: ChatItemType) {
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let incoming = attachment.isIncoming(context.account, bubbled)
        let delivery = ChatCompactChrome.Delivery.state([attachment], updating: entry.additionalData.updatingMedia != nil)
        guard let statusLook = ChatHistoryStatus.look(.init(incoming: incoming), presentation: presentation) else { return nil }
        self.statusLook = statusLook
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        self.isCopyProtected = attachment.isCopyProtected(cachedData: interaction.presentation.cachedData)
        if bubbled {
            guard var chrome = ChatCompactChrome.layout(attachment, itemType: itemType, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming) else { return nil }
            chrome.forward = ChatCompactForward.source(attachment, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
            chrome.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(entry)
            chrome.pin = ChatCompactRowHelpers.pin([attachment], look: statusLook)
            guard chrome.attachEdit([attachment], interaction: interaction, look: statusLook),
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
        let stamp = ChatTextSpans(ChatCompactChrome.stampTime(attachment, interaction: interaction, date: time),
                                                  color: statusLook.ink, font: statusLook.font)
        guard let date = listChrome?.date ?? ChatHostSelectableText(stamp, width: 500, alignment: .leading, mode: .singleLine, alwaysStaticItems: true) else { return nil }
        let neighbors = ChatCompactChrome.neighbors(attachment, interaction: interaction, itemType: itemType)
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
            voiceDuration = .init(.durationTransformed(elapsed: duration), color: mediaPresentation.grayText, font: .normal(.text))
            let transcription = Self.transcription(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                                   grayText: mediaPresentation.grayText, incoming: incoming, bubbled: bubbled)
            parameters.voice = .init(waveform: waveform, showPlayer: interaction.inlineAudioPlayer,
                                     transcribe: { [weak interaction] in interaction?.transcribeAudio(attachment, .button) }, transcription: transcription)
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
        self.captionString = attachment.text.isEmpty ? nil : ChatCompactCaption.text(attachment, entry: entry, interaction: interaction, presentation: presentation,
                                                                                       incoming: incoming, bubbled: bubbled)
        self.captionDecorations = ChatCompactCaption.decorations(captionString, presentation: presentation, incoming: incoming, bubbled: bubbled, interactions: captionInteractions,
                                                                  searchQuery: entry.additionalData.highlightFoundText?.query)
        self.captionRich = ChatCompactCaption.Rich.make(captionString, message: attachment, entry: entry, interaction: interaction,
                                                       presentation: presentation, incoming: incoming, bubbled: bubbled, interactions: captionInteractions)
        self.markupSource = ChatCompactChrome.markupSource(attachment, entry: entry, presentation: presentation, isIncoming: incoming).source
        self.neighbors = neighbors
        self.date = date
        self.state = bubbled ? (incoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : statusLook.icon("stateIcon")) : listChrome?.state
        self.read = bubbled ? (!incoming && !interaction.isLogInteraction && isRead && !delivery.sending && !delivery.failed ? statusLook.icon("readIcon") : nil) : listChrome?.read
        super.init(size, stableId: entry.stableId)
        parameters.showMedia = { [weak self] message in self?.openGallery(message) }
        guard makeSize(size.width, oldWidth: 0), captionString == nil || layout.caption != nil else { return nil }
        captionInteractions.menuItems = { [weak self] type in
            guard let self else { return .single([]) }
            return ChatCompactRowsHooks.shared.chatMenuItems(self.attachment, self.entry, (self.captionMenuText, type), self.chatInteraction)
        }
        captionInteractions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
        captionInteractions.processURL = { [weak self] link in
            guard let self else { return }
            self.chatInteraction.processMessageLink(link, messageId: self.attachment.id)
        }
        captionInteractions.copyToClipboard = { text in
            Platform.current.pasteboard.copy(text)
        }
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if layout != nil, layoutWidth == width { return super.makeSize(width, oldWidth: oldWidth) }
        guard let prepared = Self.prepare({ self.measure(width) }) else {
            return layout != nil && super.makeSize(width, oldWidth: oldWidth)
        }
        parameters.waveformWidth = kind == .voice ? prepared.content.width - ChatHistoryMetrics.current.fileTextInset - (parameters.voice?.transcription == nil ? 0 : 35) : 0
        prepared.caption?.preserveFoldedSelection(from: layout?.caption)
        layout = prepared
        layoutWidth = width
        caption = prepared.caption?.selectable(interactions: captionInteractions, mayItems: !isCopyProtected && !attachment.containsSecretMedia,
                                               selectText: presentation.chat.bubble(isIncoming, isBubbled).selectText, replacing: caption)
        return super.makeSize(width, oldWidth: oldWidth)
    }

    private func captionBody(_ caption: ChatCompactCaption.Text, width: CGFloat) -> ChatCompactCaption.Layout? {
        ChatCompactCaption.layout(caption, width: width, decorations: captionDecorations, rich: captionRich)
    }

    private func measure(_ width: CGFloat) -> Layout? {
        typealias Geometry = ChatCompactRowGeometry
        let metrics = ChatHistoryMetrics.current
        let commentsHeight = comments == nil ? 0 : ChatCompactChrome.Comments.height
        let available = listChrome?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: mediaChrome?.insets ?? .none)
        let forward = ChatCompactForward.measure(mediaChrome?.forward, blockWidth: available)
        let header = mediaChrome?.header?.measured(blockWidth: available)
        var insets = mediaChrome?.insets(forward: forward) ?? .none
        insets.nameWidth = header?.nameWidth ?? 0
        let block = kind == .voice && isBubbled ? min(max(64, available), 200) : max(64, available)
        let rightHeight = Geometry.rightHeight
        let right = listChrome?.right ?? Geometry.rightFrames(.init(date: date.layoutSize, state: state?.backingSize, read: read?.backingSize, sending: sending,
                                                                    failed: isFailed ? statusLook.icon("failedIcon")?.backingSize : nil), isIncoming: isIncoming, leading: insets.rightLead)
        let rightSize = CGSize(width: right.width, height: rightHeight)
        let fileLabels: FileLabels?
        var voiceExtra: CGFloat = 0
        var listVoiceExtra: CGFloat = 0
        var caption: ChatCompactCaption.Layout?
        let duration: ChatHostSelectableText?
        var contentWidth: CGFloat
        var dateBelow: Bool
        var previewStatusHeight: Value = .null
        if let voiceDuration {
            let label = ChatHostSelectableText(voiceDuration, width: block - metrics.fileTextInset, alignment: .leading, mode: .singleLine, alwaysStaticItems: true)
            let reserve: CGFloat = parameters.voice?.transcription == nil ? 0 : 35
            contentWidth = isBubbled ? max(reserve + metrics.fileTextInset + 1, block) : min(250 + reserve + metrics.fileTextInset, block)
            dateBelow = (label?.layoutSize.width ?? 0) + metrics.fileTextInset + right.width + Geometry.dateGap > contentWidth
            if let height = parameters.voice?.transcription?.makeSize(contentWidth)?.height {
                voiceExtra = height + 5 + (captionString == nil ? rightHeight : 0)
                listVoiceExtra = height + 5
            }
            duration = label
            fileLabels = nil
        } else {
            let left: CGFloat = hasThumb ? 80 : metrics.fileTextInset
            let labelWidth = block - left
            let labels = ChatFileLayoutParameters.labels(file: file, presentation: parameters.presentation, isIncoming: isIncoming, isChatRelated: true, isCopyProtected: isCopyProtected)
            guard let text = FileLabels(file: file, width: labelWidth, download: labels.download, finder: labels.finder, color: parameters.presentation.text),
                  let uploading = labels.uploading.layout(width: labelWidth)?.host,
                  let downloading = labels.downloading.layout(width: labelWidth)?.host else { return nil }
            let statusWidth = max(uploading.size.width, downloading.size.width, text.finder.layoutSize.width, hasThumb ? text.download.layoutSize.width : 0) + left
            contentWidth = min(block, max(statusWidth, text.name.size.width + left, text.download.layoutSize.width + left))
            dateBelow = contentWidth < statusWidth + right.width + Geometry.dateGap
            if hasThumb { previewStatusHeight = .double(Double(max(uploading.size.height, downloading.size.height, text.finder.layoutSize.height, text.download.layoutSize.height))) }
            duration = nil
            fileLabels = text
        }
        if let captionString, listChrome != nil {
            guard let text = captionBody(captionString, width: max(1, contentWidth - ChatHistoryMetrics.defaultContentInnerInset)) else { return nil }
            caption = text
            dateBelow = false
        } else if let captionString {
            let captionWidth = kind == .file ? max(contentWidth, block - Geometry.innerInset) : max(1, contentWidth - Geometry.innerInset - ChatHistoryMetrics.defaultContentInnerInset)
            guard let text = captionBody(captionString, width: max(1, captionWidth)) else { return nil }
            caption = text
            if kind == .file { contentWidth = min(block, max(contentWidth, text.size.width)) }
            dateBelow = text.lastLine == nil
        }

        if let listChrome {
            let header = listChrome.header(width: kind == .voice ? block : listChrome.blockWidth(width))
            let size = CGSize(width: contentWidth, height: (hasThumb ? 70 : metrics.fileButton) + listVoiceExtra)
            reactionsLayout?.measure(for: listChrome.blockWidth(width))
            let markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: contentWidth, scale: System.backingScale) }
            let plan = listChrome.contentPlan(size: size, header: header, media: true, width: width, details: [
                "caption": ChatHistoryStatus.size(caption?.size), "comments": .double(commentsHeight),
                "reactions": ChatHistoryStatus.size(reactionsLayout?.size), "attachmentGap": .double(ChatHistoryMetrics.defaultContentInnerInset),
                "markup": markup.map { .double($0.source.height) } ?? .null
            ])
            guard let content = ChatHistoryStatus.rect(plan["media"]), let stamp = ChatHistoryStatus.rect(plan["stamp"]),
                  let height = plan["height"]?.asFiniteDouble else { return nil }
            return Layout(file: fileLabels, duration: duration, forward: nil, caption: caption, captionFrame: ChatHistoryStatus.rect(plan["caption"]),
                          header: nil, content: content, bubble: .zero, stamp: stamp, right: right, listHeader: header,
                          reactions: ChatHistoryStatus.rect(plan["reactions"]), markup: markup, height: height)
        }

        reactionsLayout?.measure(for: block)
        compactReply?.measureBubble(blockWidth: block, fillWidth: max(contentWidth, insets.nameWidth, insets.forwardWidth))
        insets.commentsHeight = commentsHeight
        insets.commentsWidth = comments?.width ?? 0
        insets.bottomHeight = 0
        let size = CGSize(width: contentWidth, height: (hasThumb ? 70 : metrics.fileButton) + voiceExtra)
        guard let plan = ChatCompactCardGeometry.plan(row: width, incoming: isIncoming, chrome: insets, size: size, stamp: rightSize,
            reply: compactReply, reactions: reactionsLayout, block: block, line: caption?.lastLine, available: available,
            details: ["attachment": true, "below": .bool(dateBelow), "previewStatusHeight": previewStatusHeight, "caption": ChatHistoryStatus.size(caption?.size),
                      "captionHeight": .double(caption.map { $0.size.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0)]),
              let content = ChatHistoryStatus.rect(plan["content"]), let bubble = ChatHistoryStatus.rect(plan["bubble"]),
              let stamp = ChatHistoryStatus.rect(plan["stamp"]), let height = plan["height"]?.asFiniteDouble else { return nil }
        let side = plan["leading"]?.isTruthy == true
        compactReply?.place(content: content, incoming: side, bubbled: true, headerHeight: insets.headerHeight, top: Geometry.topOffset)
        let markup = markupSource.flatMap { ChatCompactChrome.markup($0, width: bubble.width - Geometry.additionInset, scale: System.backingScale) }
        let markupHeight = markup.map { ChatCompactChrome.markupInset + $0.source.height } ?? 0
        return Layout(file: fileLabels, duration: duration, forward: forward, caption: caption, captionFrame: ChatHistoryStatus.rect(plan["caption"]),
                      header: header, content: content, bubble: bubble, stamp: stamp, right: right, reactions: ChatHistoryStatus.rect(plan["reactions"]),
                      markup: markup, height: height + markupHeight, leading: side)
    }

    public func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { layout.bubble }

    public func activate(_ anchor: String) -> Bool {
        ChatCompactChrome.activateMarkup(anchor, markup: layout.markup, message: attachment, interaction: chatInteraction) ?? false
    }

    public func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard width == layoutWidth else { return nil }
        let backdrop = self.backdrop
        guard !isBubbled || backdrop != nil,
              var drawn = ChatLoomDrawnAudio.compact(self, kind: kind, live: live, content: layout.content,
                                                    backdrop: backdrop, stamp: stampFrame, header: layout.listHeader) else { return nil }
        if let frame = layout.right.date {
            guard drawn.add("d", date, at: frame.offsetBy(dx: stampFrame.minX, dy: stampFrame.minY).origin) != nil else { return nil }
        }
        drawn.marks = statusMarks
        if let captionLayout = layout.caption, let frame = layout.captionFrame,
           !drawn.addCaption("t", host: caption, layout: captionLayout, frame: frame) {
            return nil
        }
        if let labels = layout.file {
            guard drawn.addFile(self, presentation: parameters.presentation, name: labels.name, download: labels.download,
                                finder: labels.finder, hasThumb: hasThumb, size: layout.content.size,
                                file: file, message: attachment) else { return nil }
        } else if let voice = parameters.voice, let duration = layout.duration {
            guard drawn.addVoice(scale: presentation.scaleFactor, presentation: parameters.presentation, waveform: voice.waveform,
                                 waveformWidth: parameters.waveformWidth, duration: duration, transcription: voice.transcription,
                                 size: layout.content.size, message: attachment) else { return nil }
        } else {
            return nil
        }
        guard drawn.addReactions(layout.reactions) else { return nil }
        if let markup = layout.markup {
            let origin: CGPoint
            if isBubbled {
                origin = CGPoint(x: layout.bubble.minX + (leading ? ChatCompactRowGeometry.additionInset : 0), y: layout.bubble.maxY + ChatCompactChrome.markupInset)
            } else {
                let bottom = max(layout.content.maxY, layout.captionFrame?.maxY ?? 0, layout.reactions?.maxY ?? 0)
                origin = CGPoint(x: layout.content.minX, y: bottom + ChatHistoryMetrics.defaultContentInnerInset)
            }
            drawn.addMarkup(markup, origin: origin, outer: isBubbled ? 12 : .cornerRadius)
        }
        drawn.addSingleTrack(self, message: attachment, file: file, parameters: parameters)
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

    public var contentFrame: CGRect { layout.content }
    public var stampFrame: CGRect { layout.stamp.offsetBy(dx: listStampShift, dy: 0) }

    private func openGallery(_ message: Message) {
        ChatCompactRowsHooks.shared.showChatGallery(context, message, chatHistory, parameters, message.containsSecretMedia ? .secret : .history,
                        chatInteraction.mode, chatInteraction.chatLocation, chatInteraction.contextHolder(),
                        chatInteraction.presentation.cachedData, chatInteraction.captureAnalyticsContext())
    }

    public override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    public override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    public override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return true
        }
        return super.accessibilityPerformPress()
    }

    public override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = [NSAccessibilityCustomAction(name: L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
            self?.view?.accessibilityPerformShowMenu() ?? false
        }]
        if chatInteraction.presentation.canReplyInRestrictedMode {
            actions.append(NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }

    public func toggleSelect() {
        historyRowActions.selectMessage(in: self)
    }

    public var captionQuoteLayout: ChatLoomQuoteLayout? {
        layout?.caption?.quoteLayout(selectable: caption)
    }

    private var captionMenuText: ChatDrawnSelectableText? { caption as ChatDrawnSelectableText? ?? layout.caption?.menuText }

    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard !context.isFrozen else { return .single([]) }
        return ChatCompactRowsHooks.shared.chatMenuItems(attachment, entry, captionMenuText.map { ($0, nil) }, chatInteraction)
    }

    public var historyRowActions: ChatHistoryRowActions {
        .compactMessage(self, message: attachment, sending: sending, isFailed: isFailed)
    }

    public var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled, layout != nil else { return nil }
        return ChatCompactChrome.Delivery.make(layout.right, stamp: stampFrame, look: statusLook)
    }
}
