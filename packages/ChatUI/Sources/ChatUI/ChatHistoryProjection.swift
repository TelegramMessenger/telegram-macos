import ChatCore
import ChatHistoryModel
import ChatModeTypes
import Foundation
import HiddenChats
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

struct ChatHistoryPeer: Equatable {
    var peer: EnginePeer?
    var main: EnginePeer?
    var discussionGroupId = CachedChannelData.LinkedDiscussionPeerId.unknown
    var wallpaper: MessageEntryAdditionalData.CachedDataProjection?
    var isNotAccessible = false, isCopyProtected = false
    var invitedOn: Int32?

    init(_ view: EngineRawPeerView) {
        let main = peerViewMainPeer(view), channel = view.cachedData as? CachedChannelData
        self.peer = view.peers[view.peerId].map(EnginePeer.init)
        self.main = main.map(EnginePeer.init)
        discussionGroupId = linkedDiscussionGroupId(peer: main, cachedData: view.cachedData)
        wallpaper = MessageEntryAdditionalData.CachedDataProjection(from: view.cachedData).flatMap { $0.wallpaper == nil ? nil : $0 }
        isNotAccessible = channel?.isNotAccessible == true
        isCopyProtected = view.peers[view.peerId]?.isCopyProtected(cachedData: view.cachedData) == true
        invitedOn = channel?.invitedOn
    }
}

struct ChatHistoryInputs {
    var style = ChatHistoryStyle()
    var peer: ChatHistoryPeer?
    var search = SearchMessagesResultState("", [])
    var effects: AvailableMessageEffects?
    var savedTags: SavedMessageTags?
    var discussionRead: EngineMessage.Id?
    var threadRead: EngineMessage.Id?
    var updatingMedia: [EngineMessage.Id: ChatUpdatingMessageMedia] = [:]
    var pendingPreviews: [EngineMessage.Id: RefusedEdits.PendingMedia] = [:]
    var ads = ChatAds.Feed()
    var reactions: AvailableReactions?
    var recommended: RecommendedChannels?
}

struct ChatHistoryFrame {
    var answer: ChatHistoryAnswer
    var change = ChatHistoryChange()
    var readIndex: EngineMessage.Index?
    var heldBack: [EngineRawMessageHistoryEntry] = []
    var inputs = ChatHistoryInputs()
    var overlay = ChatHistoryOverlay()
    var timeDifference: Double = 0
    var answerRevision = 0
    var inputsRevision = 0
}

struct ChatHistoryStep {
    let view: ChatHistoryView
    let applied: ChatHistoryProjector.Applied
    let transition: ChatHistoryTransition
    let opening: ChatHistoryOpeningPosition?
    let isUnchanged: Bool
    let next: (() -> ChatHistoryStep?)?
    var isLast: Bool { next == nil }
}

final class ChatHistoryProjector {
    struct Applied {
        let frame: ChatHistoryFrame
        let view: ChatHistoryView
        let isLoading: Bool
        let isPartial: Bool
        let hasOpened: Bool
    }

    private let context: any AccountContextProtocol
    private let interaction: ChatInteraction
    private let plainContent: Bool
    private let size: Atomic<CGSize>
    private let peerId: EnginePeer.Id
    private let floor: Int32?
    private let hiddenChats: HiddenChatsContext
    private var ranks: (view: EngineRawMessageHistoryView, value: CachedChannelAdminRanks?)?

    init(context: any AccountContextProtocol, interaction: ChatInteraction, plainContent: Bool, size: Atomic<CGSize>) {
        self.context = context
        self.interaction = interaction
        self.plainContent = plainContent
        self.size = size
        peerId = interaction.peerId
        floor = interaction.hiddenChatsFloor
        hiddenChats = HiddenChatsContext.context(for: context.account)
    }

    private var mode: ChatMode { interaction.mode }
    private var contents: (any ChatCustomContentsProtocol)? { mode.customChatContents }

    func project(_ frame: ChatHistoryFrame, after previous: Applied?, visible: NSRange, isCancelled: @escaping () -> Bool) -> ChatHistoryStep {
        let searching = interaction.isProfileTab && interaction.isPeerSavedMessages && !frame.inputs.search.query.isEmpty
        let view = view(frame, after: previous, searching: searching)
        let isLoading = interaction.isProfileTab ? (searching ? frame.inputs.search.isLoading : view.originalView == nil) : view.originalView.map {
            chatHistoryViewAwaitsMessages($0, location: frame.answer.input.chatLocation, peer: frame.inputs.peer?.peer?._asPeer())
        } ?? true
        let isSameView = previous.map { !$0.isPartial && $0.view.originalView === view.originalView && $0.view.theme === view.theme && $0.isLoading == isLoading } == true
        var hasOpened = previous?.hasOpened ?? false
        var opens = false
        if case .Initial = frame.change.type { (opens, hasOpened) = (!hasOpened, hasOpened || !isLoading) }
        let restyles = previous.map { !$0.isPartial && $0.frame.inputs.style.appearance.presentation != frame.inputs.style.appearance.presentation } == true
        let batch = ChatHistoryRowBuilder(
            from: previous?.view, to: view, change: frame.change,
            opens: opens || interaction.isProfileTab && previous?.frame.inputs.search.query != frame.inputs.search.query,
            visible: (restyles || interaction.isProfileTab) && visible.location != NSNotFound ? visible : nil,
            size: size.with { $0 }, timeDifference: frame.timeDifference, interaction: interaction, isCancelled: isCancelled
        ).build()
        func wrap(_ batch: ChatHistoryRowBuilder.Batch) -> ChatHistoryStep {
            var isUnchanged = false
            if isSameView, batch.opening == nil, batch.transition.isEmpty, case .none = batch.transition.state { isUnchanged = true }
            let appliedView = batch.shownEntries.map {
                ChatHistoryView(originalView: view.originalView, filteredEntries: $0, theme: view.theme, locationInput: view.locationInput)
            } ?? view
            let applied = Applied(frame: frame, view: appliedView, isLoading: isLoading, isPartial: batch.shownEntries != nil, hasOpened: hasOpened)
            return ChatHistoryStep(view: view, applied: applied, transition: batch.transition, opening: batch.opening,
                                   isUnchanged: isUnchanged, next: batch.next.map { next in { next().map(wrap) } })
        }
        return wrap(batch)
    }

    private func view(_ frame: ChatHistoryFrame, after previous: Applied?, searching: Bool) -> ChatHistoryView {
        let theme = frame.inputs.style.presentation, input = frame.answer.input
        let view = frame.answer.view
        guard searching || view != nil, frame.inputs.peer?.peer?._asPeer().restrictionText(context.contentSettings) == nil else {
            return ChatHistoryView(originalView: frame.answer.view, filteredEntries: [], theme: theme, locationInput: input)
        }
        if let view, let previous, !previous.isPartial, let patched = patched(view, frame, from: previous.frame, previous.view) { return patched }
        let rows = entries(ChatHistoryViewPatch.Slice(entries: messages(view, frame, searching: searching), atStart: true, atEnd: true), of: view, frame)
        return ChatHistoryView(originalView: view, filteredEntries: rows, theme: theme, locationInput: input)
    }

    private func patched(_ view: EngineRawMessageHistoryView, _ frame: ChatHistoryFrame, from old: ChatHistoryFrame, _ shown: ChatHistoryView) -> ChatHistoryView? {
        guard old.inputsRevision == frame.inputsRevision, old.timeDifference == frame.timeDifference, let source = shown.originalView else { return nil }
        let theme = shown.theme, input = frame.answer.input
        var rows = shown.filteredEntries
        if old.answerRevision == frame.answerRevision {
            let ids = frame.overlay.changedIds(from: old.overlay)
            let positions = ids.isEmpty ? [] : rows.indices.filter { position in
                guard let entry = rows[position].entry.withUpdatedMessageData(for: ids, frame.overlay.data(for:_:)) else { return false }
                rows[position] = rows[position].withUpdatedEntry(entry)
                return true
            }
            return ChatHistoryView(originalView: view, filteredEntries: rows, theme: theme, locationInput: input, patch: (shown, positions))
        }
        if interaction.isProfileTab && interaction.isPeerSavedMessages && !frame.inputs.search.query.isEmpty { return nil }
        let ranks = cachedChannelAdminRanksEntryId(peerId: peerId)
        guard floor == nil, contents == nil, frame.heldBack.isEmpty, old.overlay == frame.overlay, shown.locationInput == input,
              old.answer.emoji.keys == frame.answer.emoji.keys else { return nil }
        let project = { [self] slice in entries(slice, of: view, frame) }
        if let changed = ChatHistoryViewPatch.candidates(from: source, to: view, ranksEntryId: ranks,
                                                         patchesReads: frame.inputs.threadRead == nil && frame.inputs.discussionRead == nil),
           let result = ChatHistoryViewPatch.apply(candidates: changed.indices, reads: changed.reads, view: view, previous: rows, project: project) {
            return ChatHistoryView(originalView: view, filteredEntries: result.entries, theme: theme, locationInput: input, patch: (shown, result.positions))
        }
        guard let count = ChatHistoryViewPatch.appended(from: source, to: view, ranksEntryId: ranks),
              let result = ChatHistoryViewPatch.applyAppend(count, view: view, previous: rows, project: project) else { return nil }
        return ChatHistoryView(originalView: view, filteredEntries: result.entries, theme: theme, locationInput: input, tail: (shown, result.cut))
    }

    private func messages(_ view: EngineRawMessageHistoryView?, _ frame: ChatHistoryFrame, searching: Bool) -> [EngineRawMessageHistoryEntry] {
        if searching {
            return frame.inputs.search.messages.map {
                EngineRawMessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            }
        }
        guard let view else { return [] }
        if let floor { return messages(view, main: frame.answer.mainMessages, floor: floor) }
        guard contents == nil, view.laterId == nil, let newest = view.entries.last?.index,
              let start = frame.heldBack.firstIndex(where: { $0.index > newest }) else { return view.entries }
        return view.entries + frame.heldBack[start...]
    }

    private func messages(_ view: EngineRawMessageHistoryView, main: [EngineRawMessage], floor: Int32) -> [EngineRawMessageHistoryEntry] {
        switch mode {
        case .history, .thread: break
        default: return []
        }
        let session = view.entries.map(\.message).filter { $0.timestamp >= floor }
        if let latest = session.map(\.timestamp).max() {
            hiddenChats.noteMainSession(peerId: peerId, floor: floor, latest: latest)
            hiddenChats.noteMainMessages(session.map(\.id))
        }
        let shown = view.entries.filter { hiddenChats.isVisibleWithoutHistory($0.message.id, timestamp: $0.message.timestamp, floor: floor) }
        let ids = Set(shown.map(\.message.id)), earliest = view.entries.first?.index
        let older = main.filter { message in !ids.contains(message.id) && earliest.map { message.index < $0 } != false }.map {
            EngineRawMessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        return (older.isEmpty ? shown : (older + shown).sorted { $0.index < $1.index }).map { entry in
            EngineRawMessageHistoryEntry(message: hiddenChats.withoutHiddenReply(entry.message, floor: floor), isRead: entry.isRead, location: entry.location, monthLocation: entry.monthLocation, attributes: entry.attributes)
        }
    }

    private func readIndex(_ view: EngineRawMessageHistoryView, _ frame: ChatHistoryFrame) -> EngineMessage.Index? {
        guard floor == nil, !view.isAnchorOnlyWhileLoading, let index = frame.readIndex else { return nil }
        return contents != nil && view.entries.first.map { index < $0.index } == true ? nil : index
    }

    private func ranks(of view: EngineRawMessageHistoryView) -> CachedChannelAdminRanks? {
        if let ranks, ranks.view === view { return ranks.value }
        let ranksId = cachedChannelAdminRanksEntryId(peerId: peerId)
        let value = view.additionalData.lazy.compactMap { data -> CachedChannelAdminRanks? in
            guard case let .cacheEntry(id, entry) = data, id == ranksId else { return nil }
            return entry?.get(CachedChannelAdminRanks.self)
        }.first
        ranks = (view, value)
        return value
    }

    private func entries(_ slice: ChatHistoryViewPatch.Slice, of view: EngineRawMessageHistoryView?, _ frame: ChatHistoryFrame) -> [ChatWrappedEntry] {
        let inputs = frame.inputs, style = inputs.style, overlay = frame.overlay, initialData = frame.answer.initialData
        let location = frame.answer.input.chatLocation, peer = inputs.peer?.main?._asPeer()
        let profile = interaction.isProfileTab
        let showsAds = !profile && slice.atEnd && view?.isLoading == false && view?.laterId == nil && peer?.isChannel == true
        var topMessages: [EngineRawMessage]?
        if !profile, let view, slice.atStart, case let .thread(data) = location, mode.isThreadMode, view.earlierId == nil, !view.isLoading, !view.holeEarlier {
            topMessages = initialData.cachedDataMessages?[data.effectiveTopId]
        }
        let isAssistant = contents?.kind.isAIAssistant == true
        let groupId = mode == .scheduled || interaction.isLogInteraction ? nil : inputs.peer?.discussionGroupId ?? .unknown
        let messages = inputs.peer?.isCopyProtected != true ? slice.entries : slice.entries.map {
            EngineRawMessageHistoryEntry(message: $0.message.withUpdatedFlags($0.message.flags.union(.CopyProtected)), isRead: $0.isRead, location: $0.location, monthLocation: $0.monthLocation, attributes: $0.attributes)
        }
        return messageEntries(
            messages, location: profile ? nil : location, maxReadIndex: profile ? nil : view.flatMap { readIndex($0, frame) }, dayGrouping: !profile && contents == nil,
            renderType: style.presentation.bubbled && !plainContent ? .bubble : .list, includeBottom: !profile && slice.atEnd, timeDifference: frame.timeDifference,
            ranks: view.flatMap { ranks(of: $0) }, pollAnswersLoading: overlay.pollAnswers, threadLoading: overlay.threadLoading, groupingPhotos: !profile || interaction.isPeerSavedMessages,
            autoplayMedia: initialData.autoplayMedia, searchState: inputs.search,
            animatedEmojiStickers: !profile && context.sharedContext.baseSettings.bigEmoji ? frame.answer.emoji : [:], topFixedMessages: topMessages,
            customChannelDiscussionReadState: inputs.discussionRead, customThreadOutgoingReadState: inputs.threadRead,
            addRepliesHeader: !profile && slice.atStart && peerId == repliesPeerId && view?.earlierId == nil,
            addWelcomeMessagesHeader: slice.atStart && contents?.kind == .welcomeMessages, updatingMedia: inputs.updatingMedia,
            adMessage: showsAds ? inputs.ads.fixed?._asMessage() : nil, dynamicAdMessages: showsAds ? inputs.ads.inserted.map { $0._asMessage() } : [], chatTheme: style.presentation,
            reactions: inputs.reactions, transribeState: overlay.transribe, useLocalVoiceTranscription: style.useLocalVoiceTranscription,
            prefersLocalVoiceTranscription: style.prefersLocalVoiceTranscription, localVoiceTranscriptions: style.localVoiceTranscriptions,
            topicCreatorId: style.topicCreatorId, mediaRevealed: overlay.mediaRevealed, translate: style.translate, storyReadId: style.storyReadId,
            peerStoryStats: view?.peerStoryStats ?? [:], cachedData: inputs.peer?.wallpaper, isNotAccessible: inputs.peer?.isNotAccessible == true,
            invitedOn: inputs.peer?.invitedOn, peer: peer, recommendedChannels: slice.atEnd ? inputs.recommended : nil,
            includeJoin: !profile && slice.atEnd && (mode == .history || mode == .preview && location.threadId == nil), laterId: slice.atEnd ? view?.laterId : nil,
            automaticDownload: initialData.autodownloadSettings, savedMessageTags: inputs.savedTags, contentSettings: context.contentSettings,
            codeSyntaxData: style.codeSyntaxes.values, messageEffects: inputs.effects, factCheckRevealed: overlay.factCheck,
            solutionRevealed: overlay.solutionRevealed, quoteRevealed: style.quoteRevealed, detailsExpanded: style.detailsExpanded,
            peerStatus: style.peerStatus, commonGroups: style.commonGroups, monoforumState: style.monoforumState, accountPeerId: context.peerId,
            contentConfig: context.contentConfig, walletFiatRate: style.walletFiatRate, bubbleRuns: ChatHistoryMetrics.current.bubbleRuns,
            spoilersRevealed: overlay.spoilersRevealed
        ).map { row in
            let entry = row.applyingPreviews(inputs.pendingPreviews)
            let isPrompt = isAssistant && entry.renderType == .list && entry.message.map { !$0.flags.contains(.Incoming) } == true
            return ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: isPrompt ? entry.withUpdatedRenderType(.bubble) : entry, appearance: style.appearance),
                                    tag: view?.tag, commentDiscussionGroupId: groupId)
        }
    }
}

extension HiddenChatsContext {
    func withoutHiddenReply(_ message: EngineRawMessage, floor: Int32) -> EngineRawMessage {
        guard let reply = message.replyAttribute,
              message.associatedMessages[reply.messageId].map({ isVisibleWithoutHistory($0.id, timestamp: $0.timestamp, floor: floor) }) != true else { return message }
        return message.withUpdatedAttributes(message.attributes.filter { !($0 is ReplyMessageAttribute) && !($0 is QuotedReplyMessageAttribute) })
    }
}
