import Foundation; import PlatformServices
import ChatCore
import ChatHistoryModel
import ChatMessageContent
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomCore; import LoomUI; import Colors; import FoundationUtils
import InputView

public final class ChatCompactMediaAudioItem: ChatCompactBubbleItem, ChatCompactMediaHostedRow, ChatReactionsRow {
    public let parent: Message
    public let file: TelegramMediaFile
    public let kind: ChatLoomDrawnAudio.Kind
    public let date: ChatHostSelectableText
    public let listChrome: ChatCompactChrome.List?
    public private(set) var listHeader: ChatCompactChrome.List.Header?
    public let parameters: ChatMediaLayoutParameters
    public let stateIcon: LoomPixelImage?
    public let readIcon: LoomPixelImage?
    private let isRead: Bool
    public let reactionsLayout: ChatReactionsLayout?
    private var layoutWidth: CGFloat
    public private(set) var geometry: ChatCompactMediaGeometry
    private let markupSource: ChatCompactChrome.MarkupSource?
    public private(set) var markup: ChatCompactChrome.Markup?

    public var hasBubble: Bool { isBubbled && kind == .music }
    public let mediaChrome: ChatCompactChrome.Layout?
    public let comments: ChatCompactChrome.Comments?
    public var commentsOverlay: Bool { kind == .round }
    public var commentsOverlayRound: Bool { true }
    public private(set) var mediaHeader: ChatCompactChrome.Header?
    public private(set) var forwardHeader: ChatCompactForward.Header?
    private let bubbleForwardSource: ChatCompactForward.Source?
    private var bubbleForward: (header: ChatCompactForward.Header, side: (frame: CGRect, name: CGRect, photo: CGRect?))?
    private let captionState: ChatCompactCaption.State?
    public var caption: ChatHostSelectableText? { captionState?.host }
    public override var height: CGFloat { geometry.height + markupHeight + bubbleGapDelta }
    private var markupHeight: CGFloat {
        markup.map { $0.source.height + (isBubbled ? ChatCompactChrome.markupInset : ChatHistoryMetrics.defaultContentInnerInset) } ?? 0
    }
    private var fullDateFacts: ChatMessageFullDate {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.marks ?? mediaChrome?.marks)?.edit?.date, includesForward: false)
    }

    public var fullDate: String { fullDateFacts.text }

    public static func roundTranscriptionPending(_ message: Message, state: TranscribeAudioState?) -> Bool {
        guard let state else { return false }
        if case .loading = state { return true }
        return message.audioTranscription?.isPending ?? false
    }

    public static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactMediaAudioItem? {
        guard case let .MessageEntry(message, _, read, render, type, forwardType, data) = entry, forwardType == nil || render == .list || message.media.first is TelegramMediaFile,
              data.additionData.updatingMedia == nil,
              message.groupingKey == nil, message.groupInfo == nil, message.forwardInfo == nil || ChatCompactForward.supports(message), !message.isMediaSpoilered,
              let file = message.media.first as? TelegramMediaFile, file.isMusic || file.isInstantVideo,
              ChatCompactRowHelpers.mediaEligible(message, data: data, interaction: interaction, allowsViewOnce: (message.media.first as? TelegramMediaFile)?.isInstantVideo == true) else { return nil }
        let kind: ChatLoomDrawnAudio.Kind
        switch ChatLayoutUtils.contentKind(for: file) {
        case .music:
            guard file.fileName?.isEmpty == false || !file.musicText.0.isEmpty || !file.musicText.1.isEmpty else { return nil }
            kind = .music
        case .instantVideo:
            guard !entry.additionalData.showsTranscript, !entry.additionalData.transcribeTranslateLoading else { return nil }
            kind = .round
        default: return nil
        }
        return ChatCompactRowHelpers.prepareMedia {
            ChatCompactMediaAudioItem(size, entry: entry, interaction: interaction, presentation: presentation,
                                      message: message, file: file, kind: kind, read: read, type: type)
        }
    }

    public static func audioParameters(_ file: TelegramMediaFile, message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                                       presentation: TelegramPresentationTheme, incoming: Bool, secret: Bool) -> ChatMediaLayoutParameters {
        let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction,
            presentation: .make(for: message, account: interaction.interactionContext.account, renderType: entry.renderType, theme: presentation),
            automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message), isIncoming: incoming,
            autoplayMedia: entry.autoplayMedia)
        parameters.cancelOperation = { [weak interaction] message, _ in
            guard let interaction else { return }
            messageMediaFileCancelInteractiveFetch(context: interaction.interactionContext, messageId: message.id, file: file)
        }
        parameters.feedInteraction = interaction
        parameters.isProtected = secret || message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        parameters.chatMode = interaction.mode
        parameters.chatLocationInput = interaction.chatLocationInput
        return parameters
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  message: Message, file: TelegramMediaFile, kind: ChatLoomDrawnAudio.Kind, read: Bool, type: ChatItemType) {
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let incoming = message.isIncoming(context.account, bubbled)
        let delivery = ChatCompactChrome.Delivery.state([message], updating: entry.additionalData.updatingMedia != nil)
        var list = bubbled ? nil : ChatCompactChrome.List(message, itemType: type, interaction: interaction, presentation: presentation,
                                                         incoming: incoming, read: read, storyAvatar: entry.additionalData.authorStoryStats != nil, delivery: delivery)
        guard bubbled || list?.attach(message, entry: entry, interaction: interaction, presentation: presentation,
                                      showsForward: kind != .music || ChatCompactForward.showsMusicForward(message)) == true else { return nil }
        listChrome = list
        guard let comments = ChatCompactChrome.media(message, entry: entry, interaction: interaction, presentation: presentation,
                                                     chat: list?.chat ?? ChatCompactChrome.chat(message, interaction: interaction)) else { return nil }
        self.comments = comments
        let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
        let overlay = bubbled && kind == .round
        var chrome = bubbled ? ChatCompactChrome.layout(message, itemType: type, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, showsAuthor: !overlay, overlay: overlay, interactiveMedia: file.isInteractiveMedia) : nil
        guard !bubbled || chrome != nil else { return nil }
        if bubbled {
            chrome?.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: false)
        }
        if bubbled, kind == .music, ChatCompactForward.showsMusicForward(message) {
            chrome?.forward = ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
            guard chrome?.forward != nil else { return nil }
        }
        bubbleForwardSource = overlay && message.forwardInfo != nil
            ? ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: true, hasBubble: false) : nil
        guard let look = ChatHistoryStatus.look(.init(incoming: incoming, overlay: overlay, media: file.isInteractiveMedia), presentation: presentation) else { return nil }
        let channel = chrome?.channel
        chrome?.marks = .init([message], channel: channel, interaction: interaction, look: look, overlay: overlay)
        self.mediaChrome = chrome
        let string = ChatTextSpans(ChatCompactChrome.stampTime(message, interaction: interaction, date: time), color: look.ink, font: look.font)
        guard let stamp = ChatHostSelectableText(string, width: .greatestFiniteMagnitude, alignment: .leading, mode: .singleLine, alwaysStaticItems: true) else { return nil }

        let parameters = Self.audioParameters(file, message: message, entry: entry, interaction: interaction, presentation: presentation,
                                              incoming: incoming, secret: message.containsSecretMedia)
        let transcribesLocally = entry.additionalData.usesLocalVoiceTranscription
        if let round = parameters as? ChatMediaVideoMessageLayoutParameters, transcribesLocally || canTranscribeMessage(message, context: context) {
            round.transcribe = { [weak interaction] in interaction?.transcribeAudio(message, .button) }
            let state: ChatMediaVoiceLayoutParameters.TranscribeState
            let pending: Bool
            if transcribesLocally {
                let local = ChatMediaVoiceLayoutParameters.TranscribeData.localState(message, entry: entry)
                state = local.state
                pending = local.pending
            } else {
                let locked = (context.audioTranscriptionTrial.cooldownUntilTime ?? 0) > context.timestamp
                if let current = entry.additionalData.transribeState {
                    state = .state(current)
                } else if message.audioTranscription != nil {
                    state = .state(.collapsed(true))
                } else {
                    state = locked ? .locked : .possible
                }
                pending = Self.roundTranscriptionPending(message, state: entry.additionalData.transribeState)
            }
            round.transcribeData = .init(state: state, transcript: nil, isPending: pending, fontColor: bubbled ? presentation.chatServiceItemTextColor : round.presentation.activityBackground,
                                          backgroundColor: bubbled ? presentation.chatServiceItemColor : presentation.colors.accent.withAlphaComponent(0.1))
        }
        parent = message
        let reply = !bubbled ? list?.reply : ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation,
                                     incoming: incoming, bubbled: true, hasBubble: kind == .music)
        self.file = file
        self.kind = kind
        isRead = read
        date = list?.date ?? stamp
        self.parameters = parameters
        let (stateIcon, readIcon) = Self.statusIcons(bubbled: bubbled, incoming: incoming, read: read, log: interaction.isLogInteraction,
                                                     delivery: delivery, look: look, list: list)
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        let neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, itemType: type)
        let captionState = kind == .music && !message.text.isEmpty
            ? ChatCompactCaption.State(message: message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled) : nil
        self.captionState = captionState
        let reactions = ChatCompactReactions.layout(message, entry: entry, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: !bubbled,
                                                    isOutOfBounds: overlay)
        self.reactionsLayout = reactions
        markupSource = ChatCompactChrome.markupSource(message, entry: entry, presentation: presentation, isIncoming: incoming).source
        let measured = Self.measure(size.width, parameters: parameters, incoming: incoming, date: stamp.layoutSize,
                                state: stateIcon?.backingSize, read: readIcon?.backingSize, reply: reply, chrome: chrome, list: list,
                                caption: captionState, comments: comments,
                                sending: delivery.sending, failed: delivery.failed ? look.icon("failedIcon")?.backingSize : nil, reactions: reactions)
        guard captionState == nil || measured.caption != nil else { return nil }
        geometry = measured.geometry
        mediaHeader = measured.header
        forwardHeader = measured.forward
        listHeader = measured.listHeader
        layoutWidth = size.width
        super.init(size, entry: entry, interaction: interaction, presentation: presentation,
                   incoming: incoming, itemType: type, look: look, delivery: delivery, reply: reply, neighbors: neighbors)
        markup = measureMarkup(measured.geometry)
        bubbleForward = measureBubbleForward(width: size.width, media: geometry.media, leading: geometry.leading ?? isIncoming)
        captionState?.apply(measured.caption, presentation: presentation, incoming: isIncoming, bubbled: isBubbled, cachedData: chatInteraction.presentation.cachedData)
        captionState?.interactions.connect(self, menu: {
            ChatDrawnRowsHooks.chatMenuItems($0.parent, $0.entry, ($0.captionState?.menuText, $1), $0.chatInteraction)
        }, open: { $0.chatInteraction.processMessageLink($1, messageId: $0.parent.id) })
    }

    private func measureMarkup(_ geometry: ChatCompactMediaGeometry) -> ChatCompactChrome.Markup? {
        let width = isBubbled ? geometry.bubble.width - ChatCompactRowGeometry.additionInset : geometry.media.width
        return markupSource.flatMap { ChatCompactChrome.markup($0, width: width, scale: System.backingScale) }
    }

    private static func measure(_ width: CGFloat, parameters: ChatMediaLayoutParameters, incoming: Bool, date: CGSize, state: CGSize?, read: CGSize?, reply: ChatCompactReply?,
                                chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?, caption: ChatCompactCaption.State?, comments: ChatCompactChrome.Comments?,
                                sending: Bool, failed: CGSize?, reactions: ChatReactionsLayout?)
        -> (geometry: ChatCompactMediaGeometry, header: ChatCompactChrome.Header?, listHeader: ChatCompactChrome.List.Header?, caption: ChatCompactCaption.Layout?, forward: ChatCompactForward.Header?) {
        typealias Geometry = ChatCompactRowGeometry
        let commentsHeight = comments == nil ? 0 : ChatCompactChrome.Comments.height
        var insets = chrome?.insets ?? .none
        let block = list?.blockWidth(width) ?? ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: insets)
        let header = chrome?.header?.measured(blockWidth: block)
        let forward = list == nil ? ChatCompactForward.measure(chrome?.forward, blockWidth: block) : nil
        if let chrome, forward != nil { insets = chrome.insets(forward: forward) }
        insets.nameWidth = header?.nameWidth ?? 0
        reactions?.measure(for: block)
        let right = ChatCompactRowGeometry.rightFrames(.init(date: date, state: state, read: read, sending: sending, failed: failed), isIncoming: incoming, leading: insets.rightLead)
        if let music = parameters as? ChatMediaMusicLayoutParameters {
            let labelWidth = max(51, min(320, block - 80))
            let measuredCaption = caption?.layout(width: max(1, labelWidth), fallbackPlain: true)
            let size = CGSize(width: max(measuredCaption?.size.width ?? 0, music.makeLabelsForWidth(labelWidth)) + ChatHistoryMetrics.current.fileTextInset, height: ChatHistoryMetrics.current.fileButton)
            if let list {
                let header = list.header(width: block)
                let text = caption?.layout(width: max(1, size.width - ChatHistoryMetrics.defaultContentInnerInset), fallbackPlain: true)
                return (.init(list: list, width: width, size: size, header: header, captionSize: text?.size, commentsHeight: commentsHeight, reactions: reactions?.size), nil, header, text, nil)
            }
            let text = caption?.layout(width: max(1, size.width - Geometry.innerInset - ChatHistoryMetrics.defaultContentInnerInset), fallbackPlain: true)
            let fit = ChatCompactCardGeometry.plan("music", row: width, incoming: incoming, chrome: insets, size: size, stamp: CGSize(width: right.width, height: Geometry.rightHeight),
                reactions: reactions, block: block, line: text?.lastLine, available: block,
                details: ["music": true, "below": .bool(music.durationLayout.layoutSize.width + ChatHistoryMetrics.current.fileTextInset + right.width + Geometry.dateGap > size.width)])
            let dateBelow = fit?["below"]?.isTruthy == true
            let bubbleWidth = fit?["width"]?.asFiniteDouble.map { CGFloat($0) }
            return (.init(audioWidth: width, contentSize: size, incoming: incoming, round: false, canTranscribe: false,
                         dateBelow: dateBelow, date: date, state: state, read: read, reply: reply, chrome: insets, captionSize: text?.size, bubbleWidth: bubbleWidth,
                         comments: comments.map { CGSize(width: $0.width, height: commentsHeight) }, sending: sending, failed: failed, reactions: reactions?.size), header, nil, text, forward)
        }
        let round = parameters as? ChatMediaVideoMessageLayoutParameters
        if let list {
            let header = list.header(width: block)
            return (.init(list: list, width: width, size: ChatLayoutUtils.contentSize(for: parameters.media, with: max(1, block)), header: header, captionSize: nil, commentsHeight: commentsHeight, reactions: reactions?.size), nil, header, nil, nil)
        }
        return (.init(audioWidth: width, contentSize: ChatLayoutUtils.contentSize(for: parameters.media, with: max(1, block)),
                     incoming: incoming, round: true, canTranscribe: round?.transcribeData != nil,
                     dateBelow: false, date: date, state: state, read: read, reply: reply, chrome: insets, sending: sending, failed: failed, reactions: reactions?.size), header, nil, nil, nil)
    }

    private func measureBubbleForward(width: CGFloat, media: CGRect, leading: Bool) -> (header: ChatCompactForward.Header, side: (frame: CGRect, name: CGRect, photo: CGRect?))? {
        guard let bubbleForwardSource else { return nil }
        let available = leading ? width - ChatCompactRowGeometry.rightInset - media.maxX : media.minX - ChatCompactRowGeometry.leftInset
        let padding = ChatLoomDrawnSticker.accessoryPadding
        guard available > padding, let header = ChatCompactForward.measure(bubbleForwardSource, blockWidth: available - padding) else { return nil }
        return (header, header.side(of: media, leading: leading, y: media.minY, reply: compactReply?.frame.maxY))
    }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != layoutWidth {
            let (measured, bubbleForward, markup) = ChatCompactRowHelpers.prepareMedia {
                let measured = Self.measure(width, parameters: self.parameters, incoming: self.isIncoming, date: self.date.layoutSize,
                                            state: self.stateIcon?.backingSize, read: self.readIcon?.backingSize,
                                            reply: self.compactReply, chrome: self.mediaChrome, list: self.listChrome,
                                            caption: self.captionState, comments: self.comments,
                                            sending: self.sending, failed: self.isFailed ? self.statusLook.icon("failedIcon")?.backingSize : nil, reactions: self.reactionsLayout)
                return (measured, self.measureBubbleForward(width: width, media: measured.geometry.media, leading: measured.geometry.leading ?? self.isIncoming), self.measureMarkup(measured.geometry))
            }
            captionState?.apply(measured.caption, presentation: presentation, incoming: isIncoming, bubbled: isBubbled, cachedData: chatInteraction.presentation.cachedData)
            geometry = measured.geometry
            mediaHeader = measured.header
            forwardHeader = measured.forward
            listHeader = measured.listHeader
            self.bubbleForward = bubbleForward
            self.markup = markup
            layoutWidth = width
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }


    public var pill: ChatLoomVisualBubble.Pill? {
        guard kind == .round, isBubbled else { return nil }
        return .init(frame: geometry.stamp, blur: !context.isLite(.blur) && (presentation.shouldBlurService || file.isInteractiveMedia))
    }
    public func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard width == layoutWidth else { return nil }
        let stamp = geometry.stamp.offsetBy(dx: listStampShift, dy: 0)
        guard var result = ChatLoomDrawnAudio.compact(self, kind: kind, live: live, content: geometry.media,
                                                     backdrop: backdrop, stamp: stamp, header: listHeader, appendBubbleChrome: { chrome in
            if let (header, side) = self.bubbleForward {
                chrome.boxes.append(.init(frame: side.frame, color: presentation.colors.bubbleBackground_incoming, radius: .cornerRadius, bar: nil))
                chrome.parts.append(.init(suffix: "cf", text: .init(header.text, drawingSize: side.name.size, origin: side.name.origin)))
                chrome.regions.append((.forwardName, side.frame))
                chrome.families.formUnion([.headers, .links])
                header.appendPhoto(side.photo, message: self.parent, to: &chrome)
            }
        }) else { return nil }
        if !geometry.date.isEmpty {
            _ = result.add("d", date, at: geometry.date.origin.offsetBy(dx: listStampShift, dy: 0))
        }
        result.marks = statusMarks
        result.stamp = pill
        let rendered = kind == .music
            ? result.addMusic(self, parameters: parameters, size: geometry.media.size, file: file, message: parent)
            : result.addRound(self, parameters: parameters, size: geometry.media.size, file: file, message: parent)
        guard rendered else { return nil }
        if let captionLayout = captionState?.layout, let frame = geometry.caption, !result.addCaption("t", host: caption, layout: captionLayout, frame: frame) {
            return nil
        }
        guard result.addReactions(reactionsLayout == nil ? nil : geometry.reactions) else { return nil }
        result.addMarkup(markup, bubble: isBubbled ? geometry.bubble : nil, content: geometry.media, above: [geometry.caption, geometry.reactions], leading: geometry.leading ?? isIncoming)
        result.addSingleTrack(self, message: parent, file: file, parameters: parameters)
        return result
    }

    public func select(at _: CGPoint?, selected: Bool?) { historyRowActions.selectMessage(in: self, selected: selected) }

    public var captionQuoteLayout: ChatLoomQuoteLayout? { captionState?.quoteLayout }

    public override func menuItems(in location: CGPoint) -> Signal<[ContextMenuItem], NoError> {
        ChatDrawnRowsHooks.chatMenuItems(parent, entry, (captionState?.menuText, nil), chatInteraction)
    }

    private var accessibility: ChatMessageAccessibility {
        let status = mediaStatus(read: isRead, consumable: kind == .round)
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: parent.author?.displayTitle,
                     announceAuthor: false, caption: captionState?.text.string, timestamp: parent.timestamp, status: status,
                     forward: bubbleForwardSource == nil ? nil : ChatCompactForward.accessibility(parent, accountPeerId: context.peerId),
                     isSelected: chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }, fullDate: fullDateFacts)
    }
    public override var accessibilityLabel: String? { accessibility.spoken.label }
    public override var accessibilityValue: String? { accessibility.spoken.value }
    public override var accessibilityCustomActions: [PlatformAccessibilityAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        return markup?.rows.enumerated().flatMap { row, buttons in
            buttons.enumerated().map { column, button in
                PlatformAccessibilityAction(button.source.button.title.fixed) { [weak self] in self?.activate("markup:\(row):\(column)") ?? false }
            }
        }
    }
}
