import Foundation; import PlatformServices
import ChatHistoryModel
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import FoundationUtils; import Colors
import InputView
import Quartz.ImageKit
import ChatModeTypes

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
    let statusLook: ChatHistoryStatus.Look
    private let readIcon: CGImage?
    let sending: Bool
    let isFailed: Bool
    let reactionsLayout: ChatReactionsLayout?
    let compactReply: ChatCompactReply?
    let comments: ChatCompactChrome.Comments?
    final class Caption {
        let message: Message
        let index: Int
        let string: ChatCompactCaption.Text
        let decorations: ChatCompactTextLayout.Decorations?
        let rich: ChatCompactCaption.Rich?
        let interactions: TextViewInteractions
        var host: ChatHostSelectableText?
        var layout: ChatCompactCaption.Layout?
        var menuText: ChatDrawnSelectableText? { host as ChatDrawnSelectableText? ?? layout?.menuText }

        init(message: Message, index: Int, string: ChatCompactCaption.Text, decorations: ChatCompactTextLayout.Decorations?, rich: ChatCompactCaption.Rich?, interactions: TextViewInteractions) {
            self.message = message
            self.index = index
            self.string = string
            self.decorations = decorations
            self.rich = rich
            self.interactions = interactions
        }
    }

    fileprivate struct MeasuredLayoutCache {
        var block: CGFloat
        var placedSize: CGSize
        var chromeInsets: ChatCompactCardGeometry.Chrome
        var bottomCaptionSize: CGSize?
        var reactionsWidth: CGFloat
        var forceRightLine: Bool
    }

    private(set) var captions: [Caption] = []
    private(set) var trackFrames: [CGRect] = []
    private(set) var captionFrames: [CGRect] = []
    var inlineCaptions: Bool { captions.count > 1 }
    private var layoutWidth: CGFloat
    private var measuredLayoutCache: MeasuredLayoutCache?
    private(set) var geometry: ChatCompactMediaGeometry

    static func make(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactGroupedAudioItem? {
        guard case let .groupedPhotos(entries, _) = entry, (2...10).contains(entries.count),
              case let .MessageEntry(first, _, read, render, type, _, _) = entries[0] else { return nil }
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
                  ChatCompactRowHelpers.mediaEligible(message, data: data, interaction: interaction),
                  let file = message.media.first as? TelegramMediaFile else { return nil }
            let kind: ChatLoomDrawnAudio.Kind
            switch ChatLayoutUtils.contentKind(for: file) {
            case .music: kind = .music
            case .voice: kind = .voice
            case .file: kind = .file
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
        guard let statusLook = ChatHistoryStatus.look(.init(incoming: isIncoming), presentation: presentation) else { return nil }
        self.statusLook = statusLook
        var list: ChatCompactChrome.List?
        var chrome: ChatCompactChrome.Layout?
        if bubbled {
            guard var layout = ChatCompactChrome.layout(parent, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming) else { return nil }
            if let info = parent.forwardInfo,
               files[0].2 != .music || (info.source?.isChannel == true && info.author?.id == info.source?.id) {
                layout.forward = ChatCompactForward.source(parent, entry: first, interaction: interaction, presentation: presentation, incoming: isIncoming)
                guard layout.forward != nil else { return nil }
            }
            layout.forwardShare = ChatCompactForward.canShare(parent, incoming: isIncoming, interaction: interaction)
            layout.forwardHasTrailingInset = layout.forward != nil && ChatCompactForward.hasTrailingInset(first)
            guard layout.attachEdit(files.map { $0.0 }, interaction: interaction, look: statusLook),
                  let paid = ChatCompactChrome.paid(parent, presentation: presentation, isIncoming: isIncoming, lead: layout.insets.rightLead, count: files.count) else { return nil }
            layout.paid = paid
            layout.monoforumInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: isIncoming, isList: false)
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
            let interactions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
            let raw = ChatCompactCaption.text(message, entry: captionEntry, interaction: interaction, presentation: presentation, incoming: isIncoming, bubbled: bubbled)
            let decorations = ChatCompactCaption.decorations(raw, presentation: presentation, incoming: isIncoming, bubbled: bubbled, interactions: interactions,
                                                             searchQuery: captionEntry.additionalData.highlightFoundText?.query)
            let rich = ChatCompactCaption.Rich.make(raw, message: message, entry: captionEntry, interaction: interaction, presentation: presentation,
                                                    incoming: isIncoming, bubbled: bubbled, interactions: interactions)
            builtCaptions.append(Caption(message: message, index: index, string: raw, decorations: decorations, rich: rich, interactions: interactions))
        }
        let time = Date(timeIntervalSince1970: TimeInterval(parent.timestamp) - context.timeDifference)
        let string = ChatTextSpans(ChatCompactChrome.stampTime(parent, group: files.map { $0.0 }, interaction: interaction, date: time), color: statusLook.ink, font: statusLook.font)
        guard let stamp = ChatHostSelectableText(string, width: .greatestFiniteMagnitude, alignment: .leading, mode: .singleLine) else { return nil }
        let stateIcon = list.map { $0.state } ?? (isIncoming || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : statusLook.icon("stateIcon"))
        let readIcon = list.map { $0.read } ?? (isIncoming || !isRead || interaction.isLogInteraction || delivery.sending || delivery.failed ? nil : statusLook.icon("readIcon"))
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
            tracks.append((slot: String(index), kind: kind, message: message, file: file, parameters: parameters))
        }
        let messages = files.map { $0.0 }
        let group = GroupedLayout(messages, type: .files)
        let failedSize = delivery.failed ? statusLook.icon("failedIcon")?.backingSize : nil
        let right = ChatCompactRowGeometry.Right(date: stamp.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: delivery.sending, failed: failedSize)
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
        measuredLayoutCache = layout.cache
        date = list?.date ?? stamp
        let merged = itemType.mergedSides
        neighbors = ChatCompactChrome.neighbors(parent, interaction: interaction, mergedAbove: merged.above, mergedBelow: merged.below, side: false)
        super.init(size, stableId: entry.stableId)
        apply(layout)
        for caption in builtCaptions {
            caption.interactions.menuItems = { [weak self, weak caption] type in
                guard let self, let caption else { return .single([]) }
                return chatMenuItems(for: caption.message, entry: self.entry, textLayout: (caption.menuText, type), chatInteraction: self.chatInteraction)
            }
            caption.interactions.topWindow = { [weak self] in self?.menuAdditionView ?? .single(nil) }
            caption.interactions.processURL = { [weak self, weak caption] link in
                guard let self, let caption else { return }
                self.chatInteraction.processMessageLink(link, messageId: caption.message.id)
            }
            caption.interactions.copyToClipboard = { text in
                Platform.current.pasteboard.copy(text)
            }
        }
        for track in tracks {
            let parameters = track.parameters
            parameters.showMedia = { [weak self, weak parameters] message in
                guard let self else { return }
                showChatGallery(context: self.context, message: message, self.chatHistory, parameters, type: message.containsSecretMedia ? .secret : .history,
                                chatMode: self.chatInteraction.mode, chatLocation: self.chatInteraction.chatLocation, contextHolder: self.chatInteraction.contextHolder(),
                                cachedPeerData: self.chatInteraction.presentation.cachedData, analyticsContext: self.chatInteraction.captureAnalyticsContext())
            }
        }
    }

    struct Measured {
        let geometry: ChatCompactMediaGeometry
        let forward: ChatCompactForward.Header?
        let header: ChatCompactChrome.List.Header?
        let captions: [ChatCompactCaption.Layout]
        let trackFrames: [CGRect]
        let captionFrames: [CGRect]
        fileprivate let cache: MeasuredLayoutCache
    }

    private static func place(group: GroupedLayout, captions: [Caption], inset: CGFloat, layouts: [ChatCompactCaption.Layout], inline: Bool, captionX: CGFloat)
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
                frames[position] = CGRect(origin: CGPoint(x: captionX, y: frame.maxY + inset), size: layouts[position].size)
                offset += layouts[position].size.height + 6
            }
        }
        return (CGSize(width: group.dimensions.width, height: group.dimensions.height + offset), tracks, frames)
    }

    private static func measure(_ width: CGFloat, incoming: Bool, right: ChatCompactRowGeometry.Right, chrome: ChatCompactChrome.Layout?, list: ChatCompactChrome.List?,
                                group: GroupedLayout, tracks: [ChatLoomDrawnAudio.Track], reactions: ChatReactionsLayout?,
                                reply: ChatCompactReply?, captions: [Caption], comments: ChatCompactChrome.Comments?) -> Measured? {
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let inline = captions.count > 1
        func captionLayouts() -> [ChatCompactCaption.Layout]? {
            var result: [ChatCompactCaption.Layout] = []
            for caption in captions {
                guard let layout = ChatCompactCaption.layout(caption.string, width: max(1, group.dimensions.width - inner),
                                                             decorations: caption.decorations, rich: caption.rich,
                                                             fallbackPlain: true) else { return nil }
                result.append(layout)
            }
            return result
        }
        if let list {
            let block = list.blockWidth(width)
            let groupWidth = tracks.map { $0.parameters.makeLabelsForWidth(min(block, 360)) }.max() ?? 0
            guard groupWidth > 0 else { return nil }
            group.measure(CGSize(width: groupWidth, height: min(groupWidth, 320)), spacing: 4)
            let header = list.header(width: block)
            reactions?.measure(for: block)
            guard let texts = captionLayouts() else { return nil }
            let placed = place(group: group, captions: captions, inset: inner, layouts: texts, inline: inline, captionX: 0)
            let bottom = inline ? nil : texts.first
            let cache = MeasuredLayoutCache(block: block, placedSize: placed.size, chromeInsets: .none, bottomCaptionSize: bottom?.size, reactionsWidth: group.dimensions.width, forceRightLine: false)
            return Measured(geometry: ChatCompactMediaGeometry(list: list, width: width, size: placed.size, header: header, captionSize: bottom?.size,
                                                               commentsHeight: comments == nil ? 0 : ChatCompactChrome.Comments.height, reactions: reactions?.size),
                            forward: nil, header: header, captions: texts, trackFrames: placed.tracks, captionFrames: placed.captions, cache: cache)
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
        guard let texts = captionLayouts() else { return nil }
        let captionX = texts.first.map {
            ChatRowGeometry.captionFrame(contentFrame: CGRect(origin: .zero, size: group.dimensions), size: $0.size, offset: 0, invertedOffset: 0, contentInset: inner,
                                         innerInset: inner, elementsInset: 0, invertMedia: false, isBubbled: true).minX
        } ?? 0
        let placed = place(group: group, captions: captions, inset: inner, layouts: texts, inline: inline, captionX: captionX)
        let bottom = inline ? nil : texts.first
        let forceRightLine = !texts.isEmpty || tracks.contains { $0.kind == .file }
        let value = ChatCompactCardGeometry(rowWidth: width, isIncoming: incoming, chrome: insets, content: placed.size, right: right,
                                           captionHeight: bottom.map { $0.size.height + inner } ?? 0, reply: reply, reactions: reactions, reactionsWidth: group.dimensions.width,
                                           forceRightLine: { _, _ in forceRightLine })
        let cache = MeasuredLayoutCache(block: block, placedSize: placed.size, chromeInsets: insets, bottomCaptionSize: bottom?.size, reactionsWidth: group.dimensions.width, forceRightLine: forceRightLine)
        return Measured(geometry: ChatCompactMediaGeometry(value, reactions: reactions?.size, captionSize: bottom?.size), forward: forward, header: nil, captions: texts,
                        trackFrames: placed.tracks, captionFrames: placed.captions, cache: cache)
    }

    private func apply(_ measured: Measured) {
        for (caption, layout) in zip(captions, measured.captions) {
            layout.preserveFoldedSelection(from: caption.layout)
            caption.layout = layout
            let mayItems = !caption.message.containsSecretMedia && !caption.message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)
            caption.host = layout.selectable(interactions: caption.interactions, mayItems: mayItems,
                                             selectText: presentation.chat.bubble(isIncoming, isBubbled).selectText, replacing: caption.host)
        }
        trackFrames = measured.trackFrames
        captionFrames = measured.captionFrames
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        if layoutWidth != width {
            let right = ChatCompactRowGeometry.Right(date: date.layoutSize, state: stateIcon?.backingSize, read: readIcon?.backingSize,
                                                     sending: sending, failed: isFailed ? statusLook.icon("failedIcon")?.backingSize : nil)
            if let cache = measuredLayoutCache {
                if let list = listChrome {
                    if list.blockWidth(width) == cache.block {
                        geometry = ChatCompactMediaGeometry(list: list, width: width, size: cache.placedSize, header: listHeader, captionSize: cache.bottomCaptionSize,
                                                            commentsHeight: comments == nil ? 0 : ChatCompactChrome.Comments.height, reactions: reactionsLayout?.size)
                        layoutWidth = width
                        return super.makeSize(width, oldWidth: oldWidth)
                    }
                } else if let chrome = mediaChrome {
                    let block = ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome.insets)
                    if block > 50, block == cache.block {
                        if !isIncoming || cache.chromeInsets.centeredThread {
                            let inner = ChatHistoryMetrics.defaultContentInnerInset
                            let forceRightLine = cache.forceRightLine
                            let value = ChatCompactCardGeometry(rowWidth: width, isIncoming: isIncoming, chrome: cache.chromeInsets, content: cache.placedSize, right: right,
                                                                captionHeight: cache.bottomCaptionSize.map { $0.height + inner } ?? 0, reply: compactReply, reactions: reactionsLayout,
                                                                reactionsWidth: cache.reactionsWidth, forceRightLine: { _, _ in forceRightLine })
                            geometry = ChatCompactMediaGeometry(value, reactions: reactionsLayout?.size, captionSize: cache.bottomCaptionSize)
                        }
                        layoutWidth = width
                        return super.makeSize(width, oldWidth: oldWidth)
                    }
                }
            }
            if let result = ChatCompactMediaItem.prepare({
                Self.measure(width, incoming: self.isIncoming, right: right, chrome: self.mediaChrome, list: self.listChrome, group: self.group, tracks: self.tracks, reactions: self.reactionsLayout,
                             reply: self.compactReply, captions: self.captions, comments: self.comments)
            }) {
                apply(result)
                geometry = result.geometry
                forwardHeader = result.forward
                listHeader = result.header
                measuredLayoutCache = result.cache
                layoutWidth = width
            }
        }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    var lastMessage: Message? { messages.last }
    var isBubbled: Bool { listChrome == nil }
    var hasBubble: Bool { listChrome == nil }
    var isSharable: Bool { listChrome.map { $0.share } ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true) }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? listChrome?.leadingInset ?? 0) }
    var isSelectedMessage: Bool { messages.allSatisfy { chatInteraction.presentation.isSelectedMessageId($0.id) } }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != parent.id }
    override var height: CGFloat { geometry.height + bubbleGapDelta }
    override var backdorColor: PlatformColor { .clear }
    override var accessibilityIsSelected: Bool { isSelectedMessage }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? { historyResizeAnchor(previous: previous) }

    var fullDate: String {
        ChatMessageFullDate(parent, timeDifference: context.timeDifference,
                            signature: (listChrome?.channel ?? mediaChrome?.channel)?.signatureName,
                            editDate: (listChrome?.edit ?? mediaChrome?.edit)?.date).text
    }


    var bubbleMask: (CGImage, PlatformEdgeInsets) { messageBubbleMaskImage(incoming: geometry.leading ?? isIncoming, neighbors: neighbors) }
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

    var visualCells: [ChatLoomVisualBubble.SourceCell] {
        tracks.enumerated().map { index, track in
            (message: track.message, media: track.file, frame: trackFrames[index].offsetBy(dx: geometry.media.minX, dy: geometry.media.minY),
                  position: ChatCompactMediaGeometry.position, parameters: track.parameters)
        }
    }

    func audioRow(width: CGFloat, live: ChatLoomDrawnAudioLive?) -> ChatLoomDrawnAudio? {
        guard layoutWidth == width, group.dimensions.width > 0 else { return nil }
        guard listChrome != nil || backdrop != nil else { return nil }
        let stamp = geometry.stamp.offsetBy(dx: listStampShift, dy: 0)
        let chrome = listChrome?.drawing(row: self, header: listHeader, stamp: stamp) ?? drawnMediaChrome
        var families = chrome.families
        guard let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: backdrop != nil && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        if outgoingFill.isGradient { families.insert(.gradient) }
        var result = ChatLoomDrawnAudio(kind: tracks[0].kind, item: self, live: live,
                                       backdrop: backdrop, fillMode: outgoingFill.mode, content: geometry.media)
        result.families = families
        result.chrome = chrome
        result.stampFrame = stamp
        result.marks = statusMarks
        if !geometry.date.isEmpty {
            guard result.add("d", date, at: geometry.date.origin.offsetBy(dx: listStampShift, dy: 0)) != nil else { return nil }
        }
        guard ChatLoomDrawnAudioGroup.addTracks(tracks, frames: trackFrames, item: self, to: &result) else { return nil }
        if inlineCaptions {
            for (position, caption) in captions.enumerated() {
                guard let layout = caption.layout, position < captionFrames.count else { continue }
                let frame = captionFrames[position].offsetBy(dx: geometry.media.minX, dy: geometry.media.minY)
                guard result.addCaption("t\(position)", host: caption.host, layout: layout, frame: frame) else { return nil }
            }
        } else if let caption = captions.first, let layout = caption.layout, let frame = geometry.caption,
                  !result.addCaption("t", host: caption.host, layout: layout, frame: frame) {
            return nil
        }
        if let rect = geometry.reactions, reactionsLayout != nil {
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            result.families.insert(.reactions)
            result.regions.append((.reactions, rect))
        }
        return result
    }

    var historyRowActions: ChatHistoryRowActions { .compactMedia(self, message: parent, sending: sending, isFailed: isFailed) }

    func toggleSelect() { select(at: nil, selected: nil) }

    func select(at point: CGPoint?, selected: Bool?) {
        let targets = point.flatMap { self.message(at: $0) }.map { [$0] } ?? messages
        chatInteraction.toggleSelection(of: targets, selected: selected)
    }

    func message(at point: CGPoint) -> Message? {
        let local = point.offsetBy(dx: -geometry.media.minX, dy: -geometry.media.minY)
        if inlineCaptions, let captionIndex = captionFrames.firstIndex(where: { $0.contains(local) }) {
            return captions[captionIndex].message
        }
        if geometry.caption?.contains(point) == true { return captions.first?.message }
        return trackFrames.firstIndex(where: { $0.contains(local) }).map { messages[$0] }
    }

    func captionQuoteLayout(for messageId: MessageId?) -> ChatLoomQuoteLayout? {
        let target = messageId.flatMap { id in captions.first { $0.message.id == id } }
        guard let caption = messageId == nil ? captions.first : target else { return nil }
        return caption.layout?.quoteLayout(selectable: caption.host)
    }

    func menuCaption(for selected: Message?) -> ChatDrawnSelectableText? {
        guard let selected else { return captions.first?.menuText }
        if let own = captions.first(where: { $0.message.id == selected.id }) { return own.menuText }
        return captions.count == 1 && selected.id == messages.last?.id ? captions.first?.menuText : nil
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let selected = message(at: location)
        return chatMenuItems(for: selected ?? parent, entry: entry, textLayout: (menuCaption(for: selected), nil), chatInteraction: chatInteraction, useGroupIfNeeded: selected == nil)
    }

    private var accessibility: ChatMessageAccessibility {
        let kind = ChatMessageAccessibility.kind(for: parent)
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(parent.id) }
        let status: ChatMessageAccessibility.Status = isIncoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: readIcon != nil, played: ChatMessageAccessibility.isConsumable(kind) ? (parent.consumableContent?.consumed ?? false) : nil)
        return .init(kind: kind, isIncoming: isIncoming, authorName: parent.author?.displayTitle, announceAuthor: listChrome?.showsAvatar ?? (mediaChrome?.chat == .group && isIncoming),
                     caption: nil, timestamp: parent.timestamp, status: status, forward: ChatCompactForward.accessibility(parent, accountPeerId: context.peerId), isSelected: selected)
    }

    override var accessibilityLabel: String? { accessibility.spoken.label }
    override var accessibilityValue: String? { accessibility.spoken.value }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil else { return super.accessibilityPerformPress() }
        toggleSelect()
        return true
    }

    override var menuAdditionView: Signal<Window?, NoError> { historyRowActions.menuAdditionView() }
    override var menuSideView: Signal<Window?, NoError> { historyRowActions.menuSideView() }
}
