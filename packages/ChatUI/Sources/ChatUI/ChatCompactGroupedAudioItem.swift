import Cocoa
import ChatHistoryModel
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

final class ChatCompactGroupedAudioItem: HostedRowItem, ChatCompactMediaHostedRow, ChatCompactListRow, ChatReactionsRow {
    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let itemType: ChatItemType
    let isIncoming: Bool
    let date: ChatHostSelectableText
    let parent: Message
    let messages: [Message]
    private(set) var forwardHeader: ChatCompactForward.Header?
    let mediaChrome: ChatCompactChrome.Layout?
    let listChrome: ChatCompactChrome.List?
    private(set) var listHeader: ChatCompactChrome.List.Header?
    private let tracks: [ChatLoomDrawnAudio.Track]
    private let group: GroupedLayout
    private let neighbors: MessageBubbleImageNeighbors
    private let stateIcon: CGImage?
    private let readIcon: CGImage?
    let sending: Bool
    let isFailed: Bool
    let reactionsLayout: ChatReactionsLayout?
    var reactionsFrame: CGRect? { geometry.reactions }
    let compactReply: ChatCompactReply?
    let comments: ChatCompactChrome.Comments?
    var compactComments: ChatCompactChrome.Comments? { comments }
    final class Caption {
        let message: Message
        let entry: ChatHistoryEntry
        let index: Int
        let string: NSAttributedString
        let decorations: ChatCompactTextLayout.Decorations?
        let interactions: TextViewInteractions
        let folded: ChatCompactFoldedCaption?
        var host: ChatHostSelectableText?

        init(message: Message, entry: ChatHistoryEntry, index: Int, string: NSAttributedString, decorations: ChatCompactTextLayout.Decorations?, interactions: TextViewInteractions,
             folded: ChatCompactFoldedCaption?) {
            self.message = message
            self.entry = entry
            self.index = index
            self.string = string
            self.decorations = decorations
            self.interactions = interactions
            self.folded = folded
        }

        var menuLayout: ChatDrawnSelectableText? { folded?.menuLayout ?? host }
    }

    private(set) var captions: [Caption] = []
    var caption: ChatHostSelectableText? { captions.first?.host }
    private(set) var trackFrames: [CGRect] = []
    private(set) var captionFrames: [CGRect] = []
    var inlineCaptions: Bool { captions.count > 1 }
    private var layoutWidth: CGFloat
    private(set) var geometry: ChatCompactMediaGeometry
    var draftLiftAnchor: HostedRowResizeAnchor?

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactGroupedAudioItem? {
        #if LOOM_BENCH
        guard !ChatCompactMediaItem.usesLegacyModelInBenchmark else { return nil }
        #endif
        guard case let .groupedPhotos(entries, _) = entry, (2...10).contains(entries.count),
              case let .MessageEntry(first, _, read, render, type, _, _) = entries[0] else { return nil }
        #if LOOM_BENCH
        guard render != .list || !ChatCompactListBench.legacy else { return nil }
        #endif
        let account = interaction.interactionContext.account
        let bubbled = render == .bubble
        let incoming = first.isIncoming(account, bubbled)
        var files: [(Message, TelegramMediaFile, ChatLoomDrawnAudio.Kind)] = []
        var captionEntries: [ChatHistoryEntry] = []
        for entry in entries {
            guard case let .MessageEntry(message, _, _, cellRender, _, _, data) = entry, cellRender == render,
                  message.isIncoming(account, bubbled) == incoming, !message.isMediaSpoilered,
                  data.additionData.transribeState == nil, !data.additionData.transcribeTranslateLoading, data.additionData.updatingMedia == nil,
                  bubbled || message.forwardInfo == nil || ChatCompactForward.supports(message),
                  ChatCompactMediaItem.eligible(message, data: data, interaction: interaction, isList: !bubbled, delivery: true),
                  let file = message.media.first as? TelegramMediaFile else { return nil }
            let kind: ChatLoomDrawnAudio.Kind
            switch ChatLayoutUtils.contentNode(for: file) {
            case is ChatMusicContentView.Type: kind = .music
            case is ChatVoiceContentView.Type: kind = .voice
            case is ChatFileContentView.Type: kind = .file
            default: return nil
            }
            files.append((message, file, kind))
            if !message.text.isEmpty { captionEntries.append(entry) }
        }
        guard files.contains(where: { $0.2 != .voice }) else { return nil }
        return ChatCompactMediaItem.prepare {
            Self(size, entry: entry, interaction: interaction, presentation: presentation, first: entries[0],
                 files: files, captionEntries: captionEntries, isIncoming: incoming, isRead: read, itemType: type)
        }
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  first: ChatHistoryEntry, files: [(Message, TelegramMediaFile, ChatLoomDrawnAudio.Kind)], captionEntries: [ChatHistoryEntry], isIncoming: Bool,
                  isRead: Bool, itemType: ChatItemType) {
        let parent = files[0].0
        let context = interaction.interactionContext
        let bubbled = entry.renderType == .bubble
        let delivery = ChatCompactChrome.Delivery.state(files.map { $0.0 }, updating: entry.additionalData.updatingMedia != nil)
        var list: ChatCompactChrome.List?
        var chrome: ChatCompactChrome.Layout?
        if bubbled {
            guard var layout = ChatCompactChrome.layout(parent, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, status: true) else { return nil }
            if let info = parent.forwardInfo,
               files[0].2 != .music || (info.source?.isChannel == true && info.author?.id == info.source?.id) {
                layout.forward = ChatCompactForward.source(parent, entry: first, interaction: interaction, presentation: presentation, incoming: isIncoming)
                guard layout.forward != nil else { return nil }
            }
            layout.forwardShare = ChatCompactForward.canShare(parent, incoming: isIncoming, interaction: interaction)
            layout.forwardHasTrailingInset = layout.forward != nil && ChatCompactForward.hasTrailingInset(first)
            guard layout.attachEdit(files.map { $0.0 }, interaction: interaction, presentation: presentation, isIncoming: isIncoming),
                  let paid = ChatCompactChrome.paid(parent, presentation: presentation, isIncoming: isIncoming, lead: layout.insets.rightLead, count: files.count) else { return nil }
            layout.paid = paid
            guard let comments = ChatCompactChrome.media(parent, entry: first, interaction: interaction, presentation: presentation, chat: layout.chat) else { return nil }
            layout.comments = comments
            self.comments = comments
            chrome = layout
        } else {
            list = ChatCompactChrome.List(parent, itemType: itemType, interaction: interaction, presentation: presentation,
                                          incoming: isIncoming, read: isRead, storyAvatar: entry.additionalData.authorStoryStats != nil, delivery: delivery, group: files.map { $0.0 })
            guard list?.attach(parent, entry: first, interaction: interaction, presentation: presentation,
                               showsForward: files[0].2 != .music || ChatCompactForward.showsMusicForward(parent)) == true,
                  let comments = ChatCompactChrome.media(parent, entry: first, interaction: interaction, presentation: presentation, chat: list?.chat) else { return nil }
            self.comments = comments
        }
        self.compactReply = bubbled ? ChatCompactReply(parent, entry: first, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: true, hasBubble: true) : list?.reply
        var builtCaptions: [Caption] = []
        for captionEntry in captionEntries {
            guard case let .MessageEntry(message, _, _, _, _, _, _) = captionEntry,
                  let index = files.firstIndex(where: { $0.0.id == message.id }) else { continue }
            let interactions = TextViewInteractions()
            let raw = ChatCompactCaption.string(message, entry: captionEntry, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: bubbled)
            let decorations = ChatCompactCaption.decorations(raw, presentation: presentation, incoming: isIncoming, bubbled: bubbled, interactions: interactions,
                                                             searchQuery: captionEntry.additionalData.highlightFoundText?.query)
            let folded = ChatCompactFoldedCaption.make(raw, message: message, entry: captionEntry, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: bubbled)
            let string = folded != nil || ChatCompactTextLayout.body(raw, maxWidth: 10_000, decorations: decorations) != nil
                ? raw : ChatCompactTextLayout.plainValues(raw, keeping: decorations?.vouchedKeys ?? [])
            builtCaptions.append(Caption(message: message, entry: captionEntry, index: index, string: string, decorations: decorations, interactions: interactions, folded: folded))
        }
        let time = Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)
        let string = NSAttributedString.initialize(string: ChatCompactChrome.stampTime(parent, group: files.map { $0.0 }, interaction: interaction, date: time), color: presentation.chat.grayText(isIncoming, true), font: .normal(.small))
        guard let host = TextSystem.prepareSingleLine(string, maxWidth: .greatestFiniteMagnitude, centered: false) else { return nil }
        let stateIcon = list.map { $0.state } ?? (isIncoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : presentation.icons.chatReadMarkInBubble1_outgoing)
        let readIcon = list.map { $0.read } ?? (isIncoming || !isRead || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : presentation.icons.chatReadMarkInBubble2_outgoing)
        var tracks: [ChatLoomDrawnAudio.Track] = []
        for (index, value) in files.enumerated() {
            let (message, file, kind) = value
            let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction,
                presentation: .make(for: message, account: context.account, renderType: entry.renderType, theme: presentation),
                automaticDownload: entry.additionalData.automaticDownload.settings.isDownloable(message), isIncoming: isIncoming,
                autoplayMedia: entry.autoplayMedia)
            if let voice = parameters as? ChatMediaVoiceLayoutParameters {
                guard voice.waveform != nil else { return nil }
            }
            parameters.feedInteraction = interaction
            parameters.isProtected = message.isCopyProtected(cachedData: interaction.presentation.cachedData)
            parameters.chatMode = interaction.mode
            parameters.chatLocationInput = interaction.chatLocationInput
            parameters.showMessage = { [weak interaction] message in
                interaction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
            }
            parameters.cancelOperation = { [weak interaction] message, _ in
                guard let interaction else { return }
                messageMediaFileCancelInteractiveFetch(context: interaction.interactionContext, messageId: message.id, file: file)
            }
            tracks.append(.init(slot: String(index), kind: kind, message: message, file: file, parameters: parameters))
        }
        let messages = files.map { $0.0 }
        let group = GroupedLayout(messages, type: .files)
        let failedSize = delivery.failed ? presentation.icons.sentFailed.backingSize : nil
        let right = ChatCompactRowGeometry.Right(date: host.size, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: delivery.sending, failed: failedSize)
        let reactionsMessage = messages.first(where: ChatCompactMediaItem.hasReactions) ?? parent
        let reactions = ChatCompactReactions.layout(reactionsMessage, entry: first, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: !bubbled,
                                                    canApply: { [weak interaction] in
            guard let interaction else { return false }
            return reactionsMessage.peers[reactionsMessage.id.peerId] != nil && !interaction.isPeerSavedMessages && reactionsMessage.adAttribute == nil && !ChatMessageEligibility.isUnsupported(reactionsMessage)
        })
        self.reactionsLayout = reactions
        guard let layout = Self.measure(size.width, incoming: isIncoming, right: right, chrome: chrome, list: list, group: group, tracks: tracks, reactions: reactions,
                                        reply: compactReply, captions: builtCaptions, comments: comments) else { return nil }
        self.captions = builtCaptions
        self.entry = entry
        chatInteraction = interaction
        self.presentation = presentation
        self.itemType = itemType
        self.isIncoming = isIncoming
        self.parent = parent
        self.messages = messages
        self.forwardHeader = layout.forward
        self.mediaChrome = chrome
        self.listChrome = list
        self.listHeader = layout.header
        self.tracks = tracks
        self.group = group
        self.stateIcon = stateIcon
        self.readIcon = readIcon
        self.sending = delivery.sending
        self.isFailed = delivery.failed
        self.geometry = layout.geometry
        layoutWidth = size.width
        date = list?.date ?? ChatHostSelectableText(host: host, string: string, interactions: TextViewInteractions(), mayItems: false)
        switch itemType {
        case let .Short(_, _, header):
            neighbors = ChatHistoryMetrics.bubbleNeighbors(mergedAbove: header == .short, mergedBelow: true, side: false)
        case let .Full(_, _, header):
            neighbors = ChatHistoryMetrics.bubbleNeighbors(mergedAbove: header == .short, mergedBelow: false, side: false)
        }
        super.init(size, stableId: entry.stableId)
        apply(layout)
        for caption in builtCaptions {
            caption.interactions.menuItems = { [weak self, weak caption] type in
                guard let self, let caption else { return .single([]) }
                return chatMenuItems(for: caption.message, entry: self.entry, textLayout: (caption.menuLayout, type), chatInteraction: self.chatInteraction)
            }
            caption.interactions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
            caption.interactions.processURL = { [weak self, weak caption] link in
                guard let self, let caption else { return }
                self.chatInteraction.processMessageLink(link, messageId: caption.message.id)
            }
            caption.interactions.copyToClipboard = { text in
                copyToClipboard(text)
            }
            caption.folded?.set(caption.interactions)
        }
        for track in tracks {
            let parameters = track.parameters
            parameters.showMedia = { [weak self, weak parameters] message in
                guard let self else { return }
                showChatGallery(context: self.context, message: message, self.interactionDelegate, parameters, type: message.containsSecretMedia ? .secret : .history,
                                chatMode: self.chatInteraction.mode, chatLocation: self.chatInteraction.chatLocation, contextHolder: self.chatInteraction.contextHolder(),
                                cachedPeerData: self.chatInteraction.presentation.cachedData, analyticsContext: self.chatInteraction.captureAnalyticsContext())
            }
        }
    }

    struct Measured {
        let geometry: ChatCompactMediaGeometry
        let forward: ChatCompactForward.Header?
        let header: ChatCompactChrome.List.Header?
        let captions: [LoomHostTextLayout?]
        let trackFrames: [CGRect]
        let captionFrames: [CGRect]
    }

    private static func place(group: GroupedLayout, captions: [Caption], inset: CGFloat, sizes: [CGSize], inline: Bool, captionX: CGFloat)
        -> (size: CGSize, tracks: [CGRect], captions: [CGRect]) {
        guard inline else {
            return (group.dimensions, group.messages.indices.map { group.frame(at: $0) }, [])
        }
        var offset: CGFloat = 0
        var tracks: [CGRect] = []
        var frames = [CGRect](repeating: .zero, count: captions.count)
        for index in group.messages.indices {
            let frame = group.frame(at: index).offsetBy(dx: 0, dy: offset)
            tracks.append(frame)
            for (position, caption) in captions.enumerated() where caption.index == index {
                frames[position] = CGRect(origin: CGPoint(x: captionX, y: frame.maxY + inset), size: sizes[position])
                offset += sizes[position].height + 6
            }
        }
        return (CGSize(width: group.dimensions.width, height: group.dimensions.height + offset), tracks, frames)
    }

    private static func measure(_ width: CGFloat, incoming: Bool, right: ChatCompactRowGeometry.Right, chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?,
                                group: GroupedLayout, tracks: [ChatLoomDrawnAudio.Track], reactions: ChatReactionsLayout?,
                                reply: ChatCompactReply?, captions: [Caption], comments: ChatCompactChrome.Comments?) -> Measured? {
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let inline = captions.count > 1
        func hosts() -> (hosts: [LoomHostTextLayout?], sizes: [CGSize])? {
            var hosts: [LoomHostTextLayout?] = []
            var sizes: [CGSize] = []
            let maxWidth = max(1, group.dimensions.width - inner)
            for caption in captions {
                if let folded = caption.folded {
                    guard let metrics = folded.measure(width: maxWidth) else { return nil }
                    hosts.append(nil)
                    sizes.append(metrics.size)
                } else {
                    guard let host = ChatCompactTextLayout.body(caption.string, maxWidth: maxWidth, decorations: caption.decorations) else { return nil }
                    hosts.append(host)
                    sizes.append(host.size)
                }
            }
            return (hosts, sizes)
        }
        if let list {
            let block = list.blockWidth(width)
            let groupWidth = tracks.map { $0.parameters.makeLabelsForWidth(min(block, 360)) }.max() ?? 0
            guard groupWidth > 0 else { return nil }
            group.measure(CGSize(width: groupWidth, height: min(groupWidth, 320)), spacing: 4)
            let header = list.header(width: block)
            reactions?.measure(for: block)
            guard let texts = hosts() else { return nil }
            let placed = place(group: group, captions: captions, inset: inner, sizes: texts.sizes, inline: inline, captionX: 0)
            let bottom = inline ? nil : texts.sizes.first
            return Measured(geometry: ChatCompactMediaGeometry(list: list, width: width, size: placed.size, header: header, caption: bottom,
                                                               commentsHeight: comments == nil ? 0 : ChatCompactChrome.Comments.height, reactions: reactions?.size),
                            forward: nil, header: header, captions: texts.hosts, trackFrames: placed.tracks, captionFrames: placed.captions)
        }
        guard let chrome else { return nil }
        let block = ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome.insets)
        guard block > 50 else { return nil }
        let groupWidth = tracks.map { $0.parameters.makeLabelsForWidth(min(block, 360)) }.max() ?? 0
        guard groupWidth > 0 else { return nil }
        group.measure(CGSize(width: groupWidth, height: min(groupWidth, 320)), spacing: 2)
        let forward = ChatCompactForward.measure(chrome.forward, blockWidth: block)
        var insets = chrome.insets(forward: forward)
        if insets.headerHeight > 0 { insets.headerHeight += ChatHistoryMetrics.defaultContentInnerInset }
        guard let texts = hosts() else { return nil }
        let captionX = texts.sizes.first.map {
            ChatRowGeometry.captionFrame(contentFrame: CGRect(origin: .zero, size: group.dimensions), size: $0, offset: 0, invertedOffset: 0, contentInset: inner,
                                         innerInset: inner, elementsInset: 0, invertMedia: false, isBubbled: true).minX
        } ?? 0
        let placed = place(group: group, captions: captions, inset: inner, sizes: texts.sizes, inline: inline, captionX: captionX)
        let bottom = inline ? nil : texts.sizes.first
        let value = ChatCompactCardGeometry(rowWidth: width, isIncoming: incoming, chrome: insets, content: placed.size, right: right,
                                           captionHeight: bottom.map { $0.height + inner } ?? 0, reply: reply, reactions: reactions, reactionsWidth: group.dimensions.width,
                                           forceRightLine: { _, _ in !texts.sizes.isEmpty || tracks.contains { $0.kind == .file } })
        return Measured(geometry: ChatCompactMediaGeometry(value, reactions: reactions?.size, caption: bottom), forward: forward, header: nil, captions: texts.hosts,
                        trackFrames: placed.tracks, captionFrames: placed.captions)
    }

    private func apply(_ measured: Measured) {
        for (caption, host) in zip(captions, measured.captions) {
            guard let host else { continue }
            let selected = caption.host?.selectedRange
            caption.host = ChatHostSelectableText(host: host, string: caption.string, interactions: caption.interactions, alwaysStaticItems: true,
                                                  selectText: presentation.chat.selectText(isIncoming, isBubbled))
            if let selected { caption.host?.selectedRange = selected }
        }
        trackFrames = measured.trackFrames
        captionFrames = measured.captionFrames
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if layoutWidth != width {
            let right = ChatCompactRowGeometry.Right(date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize,
                                                     sending: sending, failed: isFailed ? presentation.icons.sentFailed.backingSize : nil)
            if let result = ChatCompactMediaItem.prepare({
                Self.measure(width, incoming: self.isIncoming, right: right, chrome: self.mediaChrome, list: self.listChrome, group: self.group, tracks: self.tracks, reactions: self.reactionsLayout,
                             reply: self.compactReply, captions: self.captions, comments: self.comments)
            }) {
                apply(result)
                geometry = result.geometry
                forwardHeader = result.forward
                listHeader = result.header
                layoutWidth = width
            }
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var message: Message? { parent }
    var firstMessage: Message? { parent }
    var lastMessage: Message? { messages.last }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { listChrome == nil }
    var hasBubble: Bool { listChrome == nil }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true) }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (listChrome.map { isIncoming && $0.showsAvatar } ?? ((mediaChrome?.avatarInset ?? 0) > 0)) }
    var peer: Peer? { listChrome?.peer ?? mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(parent)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: parent)
    }
    var historyChannelCommentButton: Bool? { nil }
    var pill: ChatLoomVisualBubble.Pill? { nil }
    var chromeBubble: CGRect { geometry.bubble }
    var chromeContent: CGRect { geometry.media }
    var chromeStamp: CGRect { geometry.stamp }
    var isSelectedMessage: Bool { messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id }
    override var height: CGFloat { geometry.height }
    override var backdorColor: NSColor { .clear }
    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? { historyResizeAnchor(previous: previous) }

    var fullDate: String {
        let prefix: String = (listChrome?.channel ?? mediaChrome?.channel)?.fullDatePrefix ?? ""
        let date = Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)
        let suffix: String = (listChrome?.edit ?? mediaChrome?.edit)?.fullDateSuffix ?? ""
        return prefix + DateSelectorUtil.chatFullDateFormatter.string(from: date) + suffix + ChatCompactForward.dateSuffix(parent)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect { geometry.bubble }
    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    var bubbleMask: (CGImage, NSEdgeInsets) { messageBubbleMaskImage(incoming: isIncoming, neighbors: neighbors) }
    var backdrop: ChatLoomBubbleBackdrop? {
        guard hasBubble else { return nil }
        let (mask, insets) = bubbleMask
        return ChatLoomBubbleBackdrop.make(mask: mask, insets: insets, frame: geometry.bubble, incoming: isIncoming, presentation: presentation)
    }
    var statusMarks: [ChatLoomTextBubble.Check] {
        [(stateIcon, geometry.state), (readIcon, geometry.read)].compactMap { icon, rect in
            guard let icon, let rect else { return nil }
            return .init(image: icon, frame: rect.offsetBy(dx: listStampShift, dy: 0))
        }
    }

    var visualCells: [ChatHistoryVisualLayout.Cell] {
        tracks.enumerated().map { index, track in
            .init(message: track.message, media: track.file, frame: trackFrames[index].offsetBy(dx: geometry.media.minX, dy: geometry.media.minY),
                  position: ChatCompactMediaGeometry.position, parameters: track.parameters)
        }
    }

    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard layoutWidth == width, group.dimensions.width > 0 else { return nil }
        var backdrop = self.backdrop
        guard listChrome != nil || backdrop != nil else { return nil }
        var fillMode = ChatLoomTextBubble.stretchFill
        let stamp = geometry.stamp.offsetBy(dx: listStampShift, dy: 0)
        let chrome = listChrome?.drawing(row: self, header: listHeader, stamp: stamp) ?? drawnMediaChrome
        var families = chrome.families
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        backdrop = outgoingFill.apply(backdrop)
        fillMode = outgoingFill.mode
        if outgoingFill.isGradient { families.insert(.gradient) }
        var result = ChatLoomDrawnAudio(kind: tracks[0].kind, item: self, message: parent, file: tracks[0].file, live: live,
                                       messageId: parent.id, stableId: parent.stableId, backdrop: backdrop, fillMode: fillMode, content: geometry.media)
        result.families = families
        result.chrome = chrome
        result.stampFrame = stamp
        result.marks = statusMarks
        if !geometry.date.isEmpty {
            guard result.add("d", date, at: geometry.date.origin.offsetBy(dx: listStampShift, dy: 0)) != nil else { return nil }
        }
        guard ChatLoomDrawnAudioGroup.addTracks(tracks, frames: trackFrames, item: self, live: live, to: &result) else { return nil }
        if inlineCaptions {
            for (position, caption) in captions.enumerated() {
                guard position < captionFrames.count else { continue }
                let origin = captionFrames[position].origin.offsetBy(dx: geometry.media.minX, dy: geometry.media.minY)
                if let folded = caption.folded {
                    guard result.addFolded("t\(position)", folded, at: origin) else { return nil }
                    continue
                }
                guard let host = caption.host else { continue }
                guard let rect = result.add("t\(position)", host, at: origin) else { return nil }
                result.mediaRegions.append((.caption, rect))
            }
        } else if let folded = captions.first?.folded, let frame = geometry.caption {
            guard result.addFolded("t", folded, at: frame.origin) else { return nil }
        } else if let caption, let frame = geometry.caption {
            guard let rect = result.add("t", caption, at: frame.origin) else { return nil }
            result.mediaRegions.append((.caption, rect))
        }
        if let rect = geometry.reactions, reactionsLayout != nil {
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            result.families.insert(.reactions)
            result.reactions = rect
            result.regions.append((.reactions, rect))
        }
        return result
    }

    var historyRowActions: ChatHistoryRowActions { .compactMedia(self, message: parent, sending: sending, isFailed: isFailed) }

    var delivery: ChatCompactChrome.Delivery? {
        guard isBubbled else { return nil }
        return ChatCompactChrome.Delivery.make(sending: geometry.sending, failed: geometry.failed,
                                               clock: ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: true, incoming: isIncoming), presentation: presentation)
    }
    func toggleSelect() { select(at: nil, selected: nil) }

    func select(at point: CGPoint?, selected: Bool?) {
        let targets = point.flatMap { self.message(at: $0) }.map { [$0] } ?? messages
        chatInteraction.withToggledSelectedMessage { current in
            let selected = selected ?? !targets.allSatisfy { current.isSelectedMessageId($0.id) }
            return targets.reduce(current) { state, message in
                state.isSelectedMessageId(message.id) == selected ? state : state.withToggledSelectedMessage(message.id)
            }
        }
    }

    func message(at point: CGPoint) -> Message? {
        let local = point.offsetBy(dx: -geometry.media.minX, dy: -geometry.media.minY)
        return trackFrames.firstIndex(where: { $0.contains(local) }).map { messages[$0] }
    }

    func menuCaption(for selected: Message?) -> ChatDrawnSelectableText? {
        let first = captions.first?.menuLayout
        guard let selected else { return first }
        if let own = captions.first(where: { $0.message.id == selected.id }) { return own.menuLayout }
        return captions.count == 1 && selected.id == messages.last?.id ? first : nil
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let selected = message(at: location)
        return chatMenuItems(for: selected ?? parent, entry: entry, textLayout: (menuCaption(for: selected), nil), chatInteraction: chatInteraction, useGroupIfNeeded: selected == nil)
    }

    private var accessibility: ChatMessageAccessibility {
        let kind = ChatMessageAccessibility.kind(for: parent)
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }
        let date = ChatMessageAccessibility.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(parent.timestamp)))
        let status: ChatMessageAccessibility.Status = isIncoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: readIcon != nil, played: ChatMessageAccessibility.isConsumable(kind) ? (parent.consumableContent?.consumed ?? false) : nil)
        return .init(kind: kind, isIncoming: isIncoming, authorName: parent.author?.displayTitle, announceAuthor: listChrome?.showsAvatar ?? (mediaChrome?.chat == .group && isIncoming),
                     caption: nil, date: date, status: status, forward: ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.label }
    override var accessibilityValue: String? { accessibility.value }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil else { return super.accessibilityPerformPress() }
        toggleSelect()
        return true
    }

    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }
}
