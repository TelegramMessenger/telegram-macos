import Cocoa
import ChatHistoryModel
import InAppSettings
import Localization
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit
import Quartz.ImageKit

final class ChatCompactMediaAudioItem: HostedRowItem, ChatCompactMediaHostedRow, ChatCompactListRow, ChatReactionsRow {
    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let parent: Message
    let file: TelegramMediaFile
    let kind: ChatLoomDrawnAudio.Kind
    let itemType: ChatItemType
    let isIncoming: Bool
    let date: ChatHostSelectableText
    let listChrome: ChatCompactChrome.List?
    private(set) var listHeader: ChatCompactChrome.List.Header?
    let parameters: ChatMediaLayoutParameters
    let compactReply: ChatCompactReply?
    private let stateIcon: CGImage?
    private let readIcon: CGImage?
    private let isRead: Bool
    let sending: Bool
    let isFailed: Bool
    let reactionsLayout: ChatReactionsLayout?
    var reactionsFrame: CGRect? { geometry.reactions }
    private let neighbors: MessageBubbleImageNeighbors
    private var layoutWidth: CGFloat
    private(set) var geometry: ChatCompactMediaGeometry
    var draftLiftAnchor: HostedRowResizeAnchor?

    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var message: Message? { parent }
    var messages: [Message] { [parent] }
    var firstMessage: Message? { parent }
    var lastMessage: Message? { parent }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble }
    var hasBubble: Bool { isBubbled && kind == .music }
    let mediaChrome: ChatCompactChrome.Layout?
    let comments: ChatCompactChrome.Comments?
    var compactComments: ChatCompactChrome.Comments? { comments }
    var commentsOverlay: Bool { kind == .round }
    var commentsOverlayRound: Bool { true }
    private(set) var mediaHeader: ChatCompactChrome.Header?
    private(set) var forwardHeader: ChatCompactForward.Header?
    private let bubbleForwardSource: ChatCompactForward.Source?
    private var bubbleForward: (header: ChatCompactForward.Header, frame: CGRect)?
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.media }
    var chromeStamp: CGRect { geometry.stamp }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true) }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (listChrome.map { isIncoming && $0.showsAvatar } ?? ((mediaChrome?.avatarInset ?? 0) > 0)) }
    var peer: Peer? { listChrome?.peer ?? mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }
    var chromeStampLeading: CGFloat { kind == .round ? 4 : 0 }
    var historyChannelCommentButton: Bool? { nil }
    private let captionString: NSAttributedString?
    private let captionDecorations: ChatCompactTextLayout.Decorations?
    private let captionRich: ChatCompactCaption.Rich?
    private var captionLayout: ChatCompactCaption.Layout?
    private let captionInteractions = TextViewInteractions()
    private(set) var caption: ChatHostSelectableText?
    var isSelectedMessage: Bool { chatInteraction.presentation.isSelectedMessageId(parent.id) }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }
    override var height: CGFloat { geometry.height }
    override var backdorColor: NSColor { .clear }
    override var accessibilityIsSelected: Bool { isSelectedMessage }
    var fullDate: String {
        let prefix: String = (listChrome?.channel ?? mediaChrome?.channel)?.fullDatePrefix ?? ""
        let date = Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)
        let suffix: String = (listChrome?.edit ?? mediaChrome?.edit)?.fullDateSuffix ?? ""
        return prefix + DateSelectorUtil.chatFullDateFormatter.string(from: date) + suffix
    }

    static func roundTranscriptionPending(_ message: Message, state: TranscribeAudioState?) -> Bool {
        guard let state else { return false }
        if case .loading = state { return true }
        return message.audioTranscription?.isPending ?? false
    }

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactMediaAudioItem? {
        #if LOOM_BENCH
        guard !ChatCompactMediaItem.usesLegacyModelInBenchmark, entry.renderType != .list || !ChatCompactListBench.legacy else { return nil }
        #endif
        guard case let .MessageEntry(message, _, read, render, type, forwardType, data) = entry, forwardType == nil || render == .list || message.media.first is TelegramMediaFile,
              data.additionData.updatingMedia == nil,
              message.groupingKey == nil, message.groupInfo == nil, message.forwardInfo == nil || ChatCompactForward.supports(message), !message.isMediaSpoilered,
              let file = message.media.first as? TelegramMediaFile, file.isMusic || file.isInstantVideo,
              ChatCompactMediaItem.eligible(message, data: data, interaction: interaction, isList: render == .list, delivery: true, allowsViewOnce: (message.media.first as? TelegramMediaFile)?.isInstantVideo == true) else { return nil }
        let kind: ChatLoomDrawnAudio.Kind
        switch ChatLayoutUtils.contentNode(for: file) {
        case is ChatMusicContentView.Type:
            guard file.fileName?.isEmpty == false || !file.musicText.0.isEmpty || !file.musicText.1.isEmpty else { return nil }
            kind = .music
        case is ChatVideoMessageContentView.Type:
            if let state = entry.additionalData.transribeState {
                switch state {
                case .loading, .revealed: return nil
                default: break
                }
            }
            guard !entry.additionalData.transcribeTranslateLoading else { return nil }
            kind = .round
        default:
            return nil
        }
        return ChatCompactMediaItem.prepare {
            ChatCompactMediaAudioItem(size, entry: entry, interaction: interaction, presentation: presentation,
                                      message: message, file: file, kind: kind, read: read, type: type)
        }
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  message: Message, file: TelegramMediaFile, kind: ChatLoomDrawnAudio.Kind, read: Bool, type: ChatItemType) {
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let incoming = message.isIncoming(context.account, bubbled)
        let delivery = ChatCompactChrome.Delivery.state([message], updating: entry.additionalData.updatingMedia != nil)
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        var list = bubbled ? nil : ChatCompactChrome.List(message, itemType: type, interaction: interaction, presentation: presentation,
                                                         incoming: incoming, read: read, storyAvatar: entry.additionalData.authorStoryStats != nil, delivery: delivery)
        guard bubbled || list?.attach(message, entry: entry, interaction: interaction, presentation: presentation,
                                      showsForward: kind != .music || ChatCompactForward.showsMusicForward(message)) == true else { return nil }
        listChrome = list
        guard let comments = ChatCompactChrome.media(message, entry: entry, interaction: interaction, presentation: presentation,
                                                     chat: list?.chat ?? ChatCompactChrome.chat(message, interaction: interaction, isIncoming: incoming, verified: true, status: true)) else { return nil }
        self.comments = comments
        let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
        let overlay = bubbled && kind == .round
        var chrome = bubbled ? ChatCompactChrome.layout(message, itemType: type, interaction: interaction, presentation: presentation,
                                                        isIncoming: incoming, showsAuthor: !overlay, overlay: overlay, interactiveMedia: file.isInteractiveMedia, status: true) : nil
        guard !bubbled || chrome != nil else { return nil }
        if bubbled, kind == .music, ChatCompactForward.showsMusicForward(message) {
            chrome?.forward = ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming)
            guard chrome?.forward != nil else { return nil }
        }
        bubbleForwardSource = overlay && message.forwardInfo != nil
            ? ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: true, hasBubble: false) : nil
        chrome?.pin = ChatCompactMediaItem.pin([message], overlay: overlay, incoming: incoming, presentation: presentation)
        let color = overlay ? (file.isInteractiveMedia ? NSColor(0xffffff) : presentation.chatServiceItemTextColor) : presentation.chat.grayText(incoming, true)
        guard chrome?.attachEdit([message], interaction: interaction, presentation: presentation, isIncoming: incoming, color: color) != false else { return nil }
        if chrome != nil {
            guard let paid = ChatCompactChrome.paid(message, presentation: presentation, isIncoming: incoming, lead: chrome?.insets.rightLead ?? 0,
                                                    overlayColor: overlay ? color : nil) else { return nil }
            chrome?.paid = paid
        }
        self.mediaChrome = chrome
        let string = NSAttributedString.initialize(string: ChatCompactChrome.stampTime(message, interaction: interaction, date: time), color: color, font: .normal(.small))
        guard let host = TextSystem.prepareSingleLine(string, maxWidth: .greatestFiniteMagnitude, centered: false) else { return nil }

        let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction,
            presentation: .make(for: message, account: context.account, renderType: entry.renderType, theme: presentation),
            automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message), isIncoming: incoming,
            autoplayMedia: entry.autoplayMedia)
        if let round = parameters as? ChatMediaVideoMessageLayoutParameters, canTranscribeMessage(message, context: context) {
            round.transcribe = { [weak interaction] in interaction?.transcribeAudio(message) }
            let locked = (context.audioTranscriptionTrial.cooldownUntilTime ?? 0) > Int32(Date().timeIntervalSince1970)
            let state: ChatMediaVoiceLayoutParameters.TranscribeState
            if let current = entry.additionalData.transribeState {
                state = .state(current)
            } else if message.audioTranscription != nil {
                state = .state(.collapsed(true))
            } else {
                state = locked ? .locked : .possible
            }
            round.transcribeData = .init(state: state, text: nil, isPending: Self.roundTranscriptionPending(message, state: entry.additionalData.transribeState), fontColor: bubbled ? presentation.chatServiceItemTextColor : round.presentation.activityBackground,
                                          backgroundColor: bubbled ? presentation.chatServiceItemColor : presentation.colors.accent.withAlphaComponent(0.1))
        }
        parameters.cancelOperation = { [weak interaction] message, _ in
            guard let interaction else { return }
            messageMediaFileCancelInteractiveFetch(context: interaction.interactionContext, messageId: message.id, file: file)
        }
        parameters.feedInteraction = interaction
        parameters.isProtected = message.containsSecretMedia || message.isCopyProtected(cachedData: interaction.presentation.cachedData)
        parameters.chatMode = interaction.mode
        parameters.chatLocationInput = interaction.chatLocationInput
        self.entry = entry
        chatInteraction = interaction
        self.presentation = presentation
        parent = message
        let reply = !bubbled ? list?.reply : ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation,
                                     incoming: incoming, bubbled: true, hasBubble: kind == .music)
        self.compactReply = reply
        self.file = file
        self.kind = kind
        itemType = type
        isIncoming = incoming
        isRead = read
        date = list?.date ?? ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false, alwaysStaticItems: true)
        self.parameters = parameters
        let stateIcon = bubbled ? (incoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : overlay ? presentation.icons.chatReadMarkOverlayBubble1 : presentation.icons.chatReadMarkInBubble1_outgoing) : list?.state
        let readIcon = bubbled ? (incoming || !read || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : overlay ? presentation.icons.chatReadMarkOverlayBubble2 : presentation.icons.chatReadMarkInBubble2_outgoing) : list?.read
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        switch type {
        case let .Short(_, _, header):
            neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, mergedAbove: header == .short, mergedBelow: true, side: false)
        case let .Full(_, _, header):
            neighbors = ChatCompactChrome.neighbors(message, interaction: interaction, mergedAbove: header == .short, mergedBelow: false, side: false)
        }
        let rawCaption = kind == .music && !message.text.isEmpty
            ? ChatCompactCaption.string(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: bubbled) : nil
        let captionDecorations = ChatCompactCaption.decorations(rawCaption, presentation: presentation, incoming: incoming, bubbled: bubbled, interactions: captionInteractions,
                                                                  searchQuery: entry.additionalData.highlightFoundText?.query)
        let captionRich = ChatCompactCaption.Rich.make(rawCaption, message: message, entry: entry, interaction: interaction,
                                                       presentation: presentation, incoming: incoming, bubbled: bubbled,
                                                       interactions: captionInteractions, expandableQuotesOnly: true)
        let captionString = rawCaption.map {
            if captionRich != nil { return $0 }
            return ChatCompactTextLayout.body($0, maxWidth: 10_000, decorations: captionDecorations) == nil ? ChatCompactTextLayout.plainValues($0, keeping: captionDecorations?.vouchedKeys ?? []) : $0
        }
        self.captionString = captionString
        self.captionDecorations = captionDecorations
        self.captionRich = captionRich
        let reactions = ChatCompactReactions.layout(message, entry: entry, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: !bubbled,
                                                    isOutOfBounds: overlay, stateOverlayTextColor: overlay ? presentation.chatServiceItemTextColor : nil, canApply: { [weak interaction] in
            guard let interaction else { return false }
            return message.peers[message.id.peerId] != nil && !interaction.isPeerSavedMessages && message.adAttribute == nil && !ChatMessageEligibility.isUnsupported(message)
        })
        self.reactionsLayout = reactions
        let measured = Self.measure(size.width, parameters: parameters, incoming: incoming, date: host.size,
                                state: stateIcon?.backingSize, read: readIcon?.backingSize, reply: reply, chrome: chrome, list: list,
                                caption: captionString, decorations: captionDecorations, rich: captionRich, comments: comments,
                                sending: delivery.sending, failed: delivery.failed ? presentation.icons.sentFailed.backingSize : nil, reactions: reactions)
        guard captionString == nil || measured.caption != nil else { return nil }
        geometry = measured.geometry
        mediaHeader = measured.header
        forwardHeader = measured.forward
        listHeader = measured.listHeader
        layoutWidth = size.width
        super.init(size, stableId: entry.stableId)
        bubbleForward = measureBubbleForward(width: size.width, media: geometry.media)
        setCaption(measured.caption)
        captionInteractions.menuItems = { [weak self] type in
            guard let self else { return .single([]) }
            return chatMenuItems(for: self.parent, entry: self.entry, textLayout: (self.captionMenuText, type), chatInteraction: self.chatInteraction)
        }
        captionInteractions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
        captionInteractions.processURL = { [weak self] link in
            guard let self else { return }
            self.chatInteraction.processMessageLink(link, messageId: self.parent.id)
        }
        captionInteractions.copyToClipboard = { text in
            copyToClipboard(text)
        }
    }

    private func setCaption(_ layout: ChatCompactCaption.Layout?) {
        captionLayout = layout
        guard let host = layout?.host, let captionString else { return }
        let selected = caption?.selectedRange
        caption = ChatHostSelectableText(host: host, string: captionString, interactions: captionInteractions, alwaysStaticItems: true,
                                         selectText: presentation.chat.selectText(isIncoming, isBubbled))
        if let selected { caption?.selectedRange = selected }
    }

    private static func measure(_ width: CGFloat, parameters: ChatMediaLayoutParameters, incoming: Bool, date: CGSize, state: CGSize?, read: CGSize?, reply: ChatCompactReply?,
                                chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?, caption: NSAttributedString?, decorations: ChatCompactTextLayout.Decorations?, rich: ChatCompactCaption.Rich?, comments: ChatCompactChrome.Comments?,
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
            func captionLayout(width: CGFloat) -> ChatCompactCaption.Layout? {
                caption.flatMap { ChatCompactCaption.layout($0, width: max(1, width), decorations: decorations, rich: rich) }
            }
            let labelWidth = max(51, min(320, block - 80))
            let measuredCaption = captionLayout(width: labelWidth)
            let size = CGSize(width: max(measuredCaption?.size.width ?? 0, music.makeLabelsForWidth(labelWidth)) + 50, height: 40)
            if let list {
                let header = list.header(width: block)
                let text = captionLayout(width: size.width - ChatHistoryMetrics.defaultContentInnerInset)
                return (.init(list: list, width: width, size: size, header: header, captionSize: text?.size, commentsHeight: commentsHeight, reactions: reactions?.size), nil, header, text, nil)
            }
            var dateBelow = music.durationLayout.layoutSize.width + 50 + right.width + Geometry.dateGap > size.width
            var bubbleWidth: CGFloat?
            let text = captionLayout(width: size.width - Geometry.innerInset - ChatHistoryMetrics.defaultContentInnerInset)
            if let last = text?.lastLine {
                if last.single {
                    dateBelow = Geometry.leftInset + insets.avatarInset + last.width + right.width + Geometry.dateGap > block
                } else {
                    dateBelow = max(size.width, insets.nameWidth - 8, insets.forwardWidth) < last.width + right.width + Geometry.dateGap
                }
                if last.single, !dateBelow {
                    bubbleWidth = max(size.width, last.width + right.width + Geometry.dateGap) + Geometry.innerInset
                }
            }
            if let reactions {
                let last = reactions.lastLineSize.width
                let titleWidth = max(insets.forwardWidth, insets.nameWidth - 8)
                if reactions.oneLine {
                    dateBelow = Geometry.leftInset + insets.avatarInset + insets.forwardInset + last + right.width + Geometry.dateGap > block
                } else {
                    dateBelow = max(size.width, titleWidth) < last + right.width + Geometry.dateGap
                }
                if !dateBelow, right.width > 0, reactions.oneLine {
                    bubbleWidth = max(size.width, last + right.width + Geometry.dateGap) + Geometry.innerInset
                }
                bubbleWidth = max(bubbleWidth ?? 0, reactions.size.width + Geometry.innerInset)
            }
            return (.init(audioWidth: width, contentSize: size, incoming: incoming, round: false, canTranscribe: false,
                         dateBelow: dateBelow, date: date, state: state, read: read, reply: reply, chrome: insets, captionSize: text?.size, bubbleWidth: bubbleWidth,
                         comments: comments.map { CGSize(width: $0.width, height: commentsHeight) }, sending: sending, failed: failed, reactions: reactions?.size), header, nil, text, forward)
        }
        let round = parameters as? ChatMediaVideoMessageLayoutParameters
        round?.durationLayout.measure(width: max(1, block - 50))
        if let list {
            let header = list.header(width: block)
            return (.init(list: list, width: width, size: ChatLayoutUtils.contentSize(for: parameters.media, with: max(1, block)), header: header, captionSize: nil, commentsHeight: commentsHeight, reactions: reactions?.size), nil, header, nil, nil)
        }
        return (.init(audioWidth: width, contentSize: ChatLayoutUtils.contentSize(for: parameters.media, with: max(1, block)),
                     incoming: incoming, round: true, canTranscribe: round?.transcribeData != nil,
                     dateBelow: false, date: date, state: state, read: read, reply: reply, chrome: insets, sending: sending, failed: failed, reactions: reactions?.size), header, nil, nil, nil)
    }

    private func measureBubbleForward(width: CGFloat, media: CGRect) -> (header: ChatCompactForward.Header, frame: CGRect)? {
        guard let bubbleForwardSource else { return nil }
        let available = isIncoming ? width - ChatCompactRowGeometry.rightInset - media.maxX : media.minX - ChatCompactRowGeometry.leftInset
        let padding = ChatLoomDrawnSticker.accessoryPadding
        guard available > padding, let header = ChatCompactForward.measure(bubbleForwardSource, blockWidth: available - padding) else { return nil }
        let size = CGSize(width: header.text.layoutSize.width + padding, height: header.text.layoutSize.height + padding)
        let x = isIncoming ? media.maxX : media.minX - size.width
        let y = compactReply.map { max(media.minY, $0.frame.maxY + ChatHistoryMetrics.defaultContentInnerInset) } ?? media.minY
        return (header, CGRect(origin: CGPoint(x: x, y: y), size: size))
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if width != layoutWidth {
            let (measured, bubbleForward) = ChatCompactMediaItem.prepare {
                let measured = Self.measure(width, parameters: self.parameters, incoming: self.isIncoming, date: self.date.layoutSize,
                                            state: self.stateIcon?.backingSize, read: self.readIcon?.backingSize,
                                            reply: self.compactReply, chrome: self.mediaChrome, list: self.listChrome,
                                            caption: self.captionString, decorations: self.captionDecorations, rich: self.captionRich, comments: self.comments,
                                            sending: self.sending, failed: self.isFailed ? self.presentation.icons.sentFailed.backingSize : nil, reactions: self.reactionsLayout)
                return (measured, self.measureBubbleForward(width: width, media: measured.geometry.media))
            }
            setCaption(measured.caption)
            geometry = measured.geometry
            mediaHeader = measured.header
            forwardHeader = measured.forward
            listHeader = measured.listHeader
            self.bubbleForward = bubbleForward
            layoutWidth = width
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    var bubbleMask: (CGImage, NSEdgeInsets) { messageBubbleMaskImage(incoming: isIncoming, neighbors: neighbors) }
    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }
    var pill: ChatLoomVisualBubble.Pill? {
        guard kind == .round, isBubbled else { return nil }
        let blur = !context.isLite(.blur) && (presentation.shouldBlurService || file.isInteractiveMedia)
        return .init(frame: geometry.stamp, blur: blur, color: blur ? presentation.blurServiceColor : presentation.chatServiceItemColor)
    }
    var statusMarks: [ChatLoomTextBubble.Check] {
        [(stateIcon, geometry.state), (readIcon, geometry.read)].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return .init(image: icon, frame: rect.offsetBy(dx: listStampShift, dy: 0))
        }
    }

    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard width == layoutWidth else { return nil }
        var backdrop = backdrop
        var fill = ChatLoomTextBubble.stretchFill
        var families = kind.family
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        backdrop = outgoingFill.apply(backdrop)
        fill = outgoingFill.mode
        if outgoingFill.isGradient { families.insert(.gradient) }
        var result = ChatLoomDrawnAudio(kind: kind, item: self, message: parent, file: file, live: live, messageId: parent.id,
                                       stableId: parent.stableId, backdrop: backdrop, fillMode: fill, content: geometry.media)
        result.families = families
        let stamp = geometry.stamp.offsetBy(dx: listStampShift, dy: 0)
        result.stampFrame = stamp
        if let listChrome {
            let chrome = listChrome.drawing(row: self, header: listHeader, stamp: stamp)
            result.chrome = chrome
            result.families.formUnion(chrome.families)
        } else {
            var chrome = drawnMediaChrome
            if let (header, frame) = bubbleForward {
                let regionStart = chrome.regions.count
                let size = header.text.layoutSize
                let inset = ChatLoomDrawnSticker.centered(size, in: frame.size)
                let origin = frame.origin.offsetBy(dx: inset.x, dy: inset.y)
                chrome.boxes.append(.init(frame: frame, color: presentation.colors.bubbleBackground_incoming, radius: .cornerRadius, bar: nil))
                chrome.parts.append(.init(suffix: "cf", text: .init(header.text, drawingSize: size, origin: origin)))
                chrome.regions.append((.forwardName, frame))
                chrome.families.formUnion([.headers, .links])
                header.appendPhoto(message: parent, textOrigin: origin, to: &chrome)
                result.regions += chrome.regions[regionStart...]
            }
            result.chrome = chrome
            result.families.formUnion(chrome.families)
        }
        if !geometry.date.isEmpty {
            _ = result.add("d", date, at: geometry.date.origin.offsetBy(dx: listStampShift, dy: 0))
        }
        result.marks = statusMarks
        if let pill {
            if pill.blur { result.blurredBoxes.insert(result.boxes.count) }
            result.boxes.append(.init(frame: pill.frame, color: pill.color, radius: pill.frame.height / 2, bar: nil))
        }
        let rendered = kind == .music
            ? result.addMusic(self, parameters: parameters, size: geometry.media.size, file: file, message: parent, live: live)
            : result.addRound(self, parameters: parameters, size: geometry.media.size, file: file, message: parent, live: live)
        guard rendered else { return nil }
        if let captionLayout, let frame = geometry.caption, !result.addCaption("t", host: caption, layout: captionLayout, frame: frame) {
            return nil
        }
        if let rect = geometry.reactions, reactionsLayout != nil {
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            result.families.insert(.reactions)
            result.reactions = rect
            result.regions.append((.reactions, rect))
        }
        result.tracks = [.init(slot: "", kind: kind, message: parent, file: file, parameters: parameters)]
        if let live {
            result.body["l"] = .record(live.initial(kind: kind, parameters: parameters, item: self, message: parent, file: file))
        }
        return result
    }

    var historyRowActions: ChatHistoryRowActions { .compactMedia(self, message: parent, sending: sending, isFailed: isFailed) }

    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        let clock = kind == .round
            ? (presentation.icons.chatSendingOverlayFrame, presentation.icons.chatSendingOverlayHour, presentation.icons.chatSendingOverlayMin)
            : ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: true, incoming: isIncoming)
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed, clock: clock, presentation: presentation)
    }
    func toggleSelect() { select(at: nil, selected: nil) }
    func select(at point: CGPoint?, selected: Bool?) { historyRowActions.selectMessage(in: self, selected: selected) }

    private var captionMenuText: ChatDrawnSelectableText? { caption as ChatDrawnSelectableText? ?? captionLayout?.menuText }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        chatMenuItems(for: parent, entry: entry, textLayout: (captionMenuText, nil), chatInteraction: chatInteraction)
    }
    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }

    private var accessibility: ChatMessageAccessibility {
        let status: ChatMessageAccessibility.Status = isIncoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: isRead, played: kind == .round ? (parent.consumableContent?.consumed ?? false) : nil)
        return .init(kind: ChatMessageAccessibility.kind(for: parent), isIncoming: isIncoming, authorName: parent.author?.displayTitle,
                     announceAuthor: false, caption: captionString?.string, date: fullDate, status: status,
                     forward: bubbleForwardSource == nil ? nil : ChatCompactForward.accessibility(parent, accountPeerId: context.peerId),
                     isSelected: chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) })
    }
    override var accessibilityLabel: String? { accessibility.label }
    override var accessibilityValue: String? { accessibility.value }
    override func accessibilityPerformPress() -> Bool {
        if chatInteraction.presentation.selectionState != nil {
            toggleSelect()
            return true
        }
        return super.accessibilityPerformPress()
    }
}
