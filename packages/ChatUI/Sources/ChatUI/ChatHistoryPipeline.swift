import Foundation
import HostedRows
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import TelegramTheme
import TelegramUtils

let chatHistoryPreparationQueue = Queue(name: "chat.history.preparation")
let chatRetiredHistoryQueue = DispatchQueue(label: "chat.history.retired", qos: .utility)

enum ChatHistoryOpeningPosition {
    case initial(id: AnyHashable, restoredOffset: CGFloat?)
    case remainder
}

func canPrepareOpeningTextOffMain(_ entries: [ChatWrappedEntry], size: NSSize, entryLimit: Int) -> Bool {
    guard size.width >= 360, size.height > 0, size.height <= 1200,
          !entries.isEmpty, entries.count <= entryLimit else { return false }
    var textBytes = 0
    for entry in entries {
        for message in entry.entry.messages {
            let bytes = message.text.utf8.count
            guard bytes <= 512 else { return false }
            textBytes += bytes
            guard textBytes <= 12_288 else { return false }
        }
    }
    return true
}

func opensAtUnreadOrRestoredPosition(_ position: ChatHistoryViewScrollPosition?) -> Bool {
    switch position {
    case .unread, .positionRestoration:
        return true
    default:
        return false
    }
}

func coalescedOnMainTurn<T>(_ signal: Signal<T, NoError>) -> Signal<T, NoError> {
    return Signal { subscriber in
        let pending = Atomic<T?>(value: nil)
        let disposed = Atomic<Bool>(value: false)
        let disposable = (signal |> deliverOnMainQueue).start(next: { value in
            if pending.swap(value) == nil {
                DispatchQueue.main.async {
                    if !disposed.with({ $0 }), let value = pending.swap(nil) {
                        subscriber.putNext(value)
                    }
                }
            }
        })
        return ActionDisposable {
            _ = disposed.swap(true)
            disposable.dispose()
        }
    }
}

func changedHistoryEntriesForPreparation(from fromView: ChatHistoryView?, to toView: ChatHistoryView) -> [ChatWrappedEntry]? {
    guard let fromEntries = fromView?.filteredEntries, !fromEntries.isEmpty else {
        return nil
    }
    let toEntries = toView.filteredEntries
    if let positions = toView.patchedPositions(from: fromView) {
        var changed: [ChatWrappedEntry] = []
        changed.reserveCapacity(positions.count)
        for position in positions {
            let entry = toEntries[position]
            if fromEntries[position] != entry {
                changed.append(entry)
            }
        }
        return changed
    }
    if let cut = toView.patchedTail(from: fromView) {
        return Array(toEntries[cut...])
    }
    return nil
}

private func transcriptChanged(_ old: ChatWrappedEntry, _ new: ChatWrappedEntry) -> Bool {
    let before = old.entry.additionalData, after = new.entry.additionalData
    return before.transribeState != after.transribeState || before.localVoiceTranscription != after.localVoiceTranscription
}

func findSummarizeScrollAnchor(from fromEntries: [ChatWrappedEntry], to toEntries: [ChatWrappedEntry], updatedRows: [Int], includeTranscript: Bool = true) -> ChatHistoryEntryId? {
    let count = toEntries.count
    var fromByStableId: [ChatHistoryEntryId: ChatWrappedEntry]?
    for row in updatedRows.reversed() {
        let position = count - 1 - row
        guard toEntries.indices.contains(position) else { continue }
        let toEntry = toEntries[position]
        let fromEntry: ChatWrappedEntry?
        if fromEntries.indices.contains(position), fromEntries[position].stableId == toEntry.stableId {
            fromEntry = fromEntries[position]
        } else {
            if fromByStableId == nil {
                fromByStableId = Dictionary(fromEntries.lazy.map { ($0.stableId, $0) }, uniquingKeysWith: { _, latest in latest })
            }
            fromEntry = fromByStableId?[toEntry.stableId]
        }
        if let fromEntry, fromEntry.entry.additionalData.summarize != toEntry.entry.additionalData.summarize || (includeTranscript && transcriptChanged(fromEntry, toEntry)) {
            return toEntry.stableId
        }
    }
    return nil
}

func classifyCompactEntriesForPreparation(_ entries: ArraySlice<ChatWrappedEntry>, measuresOnMain: Bool, preparesCompactForMain: Bool) -> (separators: [ChatWrappedEntry], services: [ChatWrappedEntry], attachments: [ChatWrappedEntry], media: [ChatWrappedEntry]) {
    guard measuresOnMain || preparesCompactForMain else {
        return ([], [], [], [])
    }
    var separators: [ChatWrappedEntry] = []
    var services: [ChatWrappedEntry] = []
    var attachments: [ChatWrappedEntry] = []
    var media: [ChatWrappedEntry] = []
    for entry in entries {
        switch entry.entry {
        case let .MessageEntry(message, _, _, _, _, _, _):
            guard preparesCompactForMain, !message.media.isEmpty else { continue }
            if (measuresOnMain || entry.entry.isFakeMessage), ChatLoomHistoryServiceItem.handles(entry.entry) {
                services.append(entry)
            }
            let first = message.media[0]
            if first is TelegramMediaFile {
                if ChatCompactAttachmentItem.isAttachmentEntry(entry.entry) {
                    attachments.append(entry)
                }
                if ChatCompactMediaItem.isMediaEntry(entry.entry) {
                    media.append(entry)
                }
            } else if message.media.count == 1, ChatCompactMediaItem.isMediaEntry(entry.entry) {
                media.append(entry)
            }
        case .groupedPhotos:
            if preparesCompactForMain {
                media.append(entry)
            }
        case .DateEntry, .topicSeparator:
            if measuresOnMain {
                separators.append(entry)
            }
        default:
            break
        }
    }
    return (separators, services, attachments, media)
}

func prepareEntries(from fromView:ChatHistoryView?, to toView:ChatHistoryView, timeDifference: TimeInterval, initialSize:NSSize, interaction:ChatInteraction, scrollPosition:ChatHistoryViewScrollPosition?, reason:ChatHistoryViewUpdateType, liveUpdate: Bool, side: TableSavingSide?, messagesViewQueue: Queue, preparesOpeningText: Bool = false, visibleRows: (() -> NSRange?)? = nil) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
    func transitions(headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared] = [:], userInfo: ChatLoomHistoryUserInfoItem? = nil, separators: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem] = [:], services: [ChatHistoryEntryId: ChatLoomHistoryServiceItem] = [:], attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem]? = nil, media: [ChatHistoryEntryId: ChatCompactMediaItem]? = nil) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
        makeHistoryEntries(from: fromView, to: toView, timeDifference: timeDifference, initialSize: initialSize,
                           interaction: interaction, scrollPosition: scrollPosition, reason: reason,
                           liveUpdate: liveUpdate, side: side, messagesViewQueue: messagesViewQueue,
                           preparesOpeningText: preparesOpeningText, headers: headers, userInfo: userInfo, separators: separators, services: services, attachments: attachments, media: media, visibleRows: visibleRows)
    }
    let changedEntries = changedHistoryEntriesForPreparation(from: fromView, to: toView)
    var headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Content] = [:]
    let headerEntries: ArraySlice<ChatWrappedEntry>
    if let changedEntries {
        headerEntries = changedEntries[...]
    } else if interaction.mode.isThreadMode || interaction.mode.isTopicMode || interaction.peerId == repliesPeerId {
        headerEntries = toView.filteredEntries[...]
    } else {
        headerEntries = toView.filteredEntries.suffix(2)
    }
    for entry in headerEntries {
        if let content = ChatLoomHistoryHeaderItem.Content(entry: entry.entry, topic: interaction.mode.isTopicMode,
                                                          presentation: entry.entry.additionalData.chatTheme ?? theme) {
            headers[entry.stableId] = content
        }
    }

    let userInfo: ChatHistoryEntry?
    if let changedEntries {
        userInfo = changedEntries.first(where: { $0.stableId == .userInfo })?.entry
    } else {
        userInfo = toView.filteredEntries.prefix(2).first { $0.stableId == .userInfo }?.entry
    }
    typealias PreparedLabels = ([ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared], ChatLoomHistoryUserInfoItem?, [ChatHistoryEntryId: ChatLoomHistorySeparatorItem], [ChatHistoryEntryId: ChatLoomHistoryServiceItem], [ChatHistoryEntryId: ChatCompactAttachmentItem]?, [ChatHistoryEntryId: ChatCompactMediaItem]?)
    return Signal { subscriber in
        let mainQueue = Queue.mainQueue()
        let shapesOpeningRowsOffMain = preparesOpeningText && messagesViewQueue !== mainQueue
        let measuresOnMain = mainQueue.isCurrent() && !shapesOpeningRowsOffMain && visibleRows == nil
        let preparesCompactForMain = mainQueue.isCurrent() && !shapesOpeningRowsOffMain
        let compactSource: ArraySlice<ChatWrappedEntry>
        if let changedEntries {
            compactSource = changedEntries[...]
        } else if preparesCompactForMain, let visibleRows, let fromEntries = fromView?.filteredEntries,
                  fromEntries.count == toView.filteredEntries.count, let visible = visibleRows(), visible.location != NSNotFound {
            let count = toView.filteredEntries.count
            let margin = 8
            let lowerRow = max(0, visible.location - margin)
            let upperRow = min(count, visible.location + visible.length + margin)
            let entryLower = max(0, count - upperRow)
            let entryUpper = min(count, count - lowerRow)
            compactSource = entryLower < entryUpper ? toView.filteredEntries[entryLower..<entryUpper] : []
        } else {
            compactSource = toView.filteredEntries[...]
        }
        let classified = classifyCompactEntriesForPreparation(compactSource, measuresOnMain: measuresOnMain, preparesCompactForMain: preparesCompactForMain)
        let separatorEntries = classified.separators
        let serviceEntries = classified.services
        let attachmentEntries = classified.attachments
        let mediaEntries = classified.media
        if separatorEntries.isEmpty && serviceEntries.isEmpty && attachmentEntries.isEmpty && mediaEntries.isEmpty && headers.isEmpty && userInfo == nil {
            let rows = transitions()
            let measured = shapesOpeningRowsOffMain ? (rows |> runOn(messagesViewQueue)) : rows
            return measured.start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }

        let preparation = Signal<PreparedLabels, NoError> { subscriber in
            let prepared = headers.mapValues { ChatLoomHistoryHeaderItem.Prepared(content: $0, rowWidth: initialSize.width) }
            let card = userInfo.flatMap { ChatLoomHistoryUserInfoItem(initialSize, entry: $0, interaction: interaction) }
            var separators: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem] = [:]
            for entry in separatorEntries {
                separators[entry.stableId] = ChatLoomHistorySeparatorItem.make(initialSize, entry: entry.entry, interaction: interaction,
                                                                             presentation: entry.entry.additionalData.chatTheme ?? theme)
            }
            var services: [ChatHistoryEntryId: ChatLoomHistoryServiceItem] = [:]
            for entry in serviceEntries {
                services[entry.stableId] = ChatLoomHistoryServiceItem.make(initialSize, entry: entry.entry, interaction: interaction,
                    presentation: entry.entry.additionalData.chatTheme ?? theme, channelCommentButton: entry.channelCommentButton)
            }
            var attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem] = [:]
            for entry in attachmentEntries {
                attachments[entry.stableId] = ChatCompactAttachmentItem.make(initialSize, entry: entry.entry, interaction: interaction,
                                                                              presentation: entry.entry.additionalData.chatTheme ?? theme)
            }
            var media: [ChatHistoryEntryId: ChatCompactMediaItem] = [:]
            for entry in mediaEntries {
                media[entry.stableId] = ChatCompactMediaItem.make(initialSize, entry: entry.entry, interaction: interaction,
                                                                  presentation: entry.entry.additionalData.chatTheme ?? theme)
            }
            subscriber.putNext((prepared, card, separators, services, preparesCompactForMain ? attachments : nil, preparesCompactForMain ? media : nil))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        if visibleRows != nil, mainQueue.isCurrent(), serviceEntries.isEmpty, attachmentEntries.isEmpty, mediaEntries.isEmpty {
            var labels: PreparedLabels?
            _ = preparation.start(next: { labels = $0 })
            if let labels {
                return transitions(headers: labels.0, userInfo: labels.1, separators: labels.2, services: labels.3, attachments: labels.4, media: labels.5).start(next: subscriber.putNext, completed: subscriber.putCompletion)
            }
        }
        let queue = preparesCompactForMain ? mainQueue : messagesViewQueue
        let measured = preparation
            |> runOn(chatHistoryPreparationQueue)
            |> deliverOn(queue)
            |> mapToSignal { transitions(headers: $0.0, userInfo: $0.1, separators: $0.2, services: $0.3, attachments: $0.4, media: $0.5) }
        return measured.start(next: subscriber.putNext, completed: subscriber.putCompletion)
    }
}

private func clampedHistoryScrollTimestamp(_ timestamp: Int32, timeDifference: TimeInterval) -> Int32 {
    let adjusted = TimeInterval(timestamp) - timeDifference
    return Int32(max(TimeInterval(Int32.min), min(adjusted, TimeInterval(Int32.max))))
}

func resolveHistoryScrollPosition(from fromView: ChatHistoryView?, to toView: ChatHistoryView, timeDifference: TimeInterval, scrollPosition: ChatHistoryViewScrollPosition?) -> (scrollToItem: TableScrollState?, unreadOpeningAnchor: AnyHashable?) {
    var scrollToItem: TableScrollState? = nil
    var unreadOpeningAnchor: AnyHashable?
    let offset: CGFloat = 0
    if let scrollPosition = scrollPosition {
        switch scrollPosition {
        case let .keepInPlace(messageId):
            if let entry = fromView?.filteredEntries.first(where: { $0.entry.messages.contains(where: { $0.id == messageId }) }) {
                scrollToItem = .saveVisible(.aroundIndex(entry.stableId), false)
            } else {
                scrollToItem = .saveVisible(.upper, false)
            }
        case .unread(_):
            for entry in toView.filteredEntries {
                if case .UnreadEntry = entry.appearance.entry {
                    scrollToItem = .top(id: entry.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: offset)
                    break
                }
                if entry.entry.firstMessage != nil {
                    unreadOpeningAnchor = entry.stableId
                }
            }

            if scrollToItem == nil {
                scrollToItem = .saveVisible(.upper, true)
            }
        case let .positionRestoration(scrollIndex, relativeOffset):
            let timestamp = clampedHistoryScrollTimestamp(scrollIndex.timestamp, timeDifference: timeDifference)
            let scrollIndex = scrollIndex.withUpdatedTimestamp(timestamp)
            for entry in toView.filteredEntries {
                if entry.appearance.entry.index >= scrollIndex {
                    scrollToItem = .top(id: entry.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: relativeOffset)
                    break
                }
            }

            if scrollToItem == nil {
                for entry in toView.filteredEntries.reversed() {
                    if entry.appearance.entry.index < scrollIndex {
                        scrollToItem = .top(id: entry.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: relativeOffset)
                        break
                    }
                }
            }
        case let .index(rawScrollIndex, position, _, _):
            let scrollIndex: MessageHistoryAnchorIndex
            switch rawScrollIndex {
            case let .message(index):
                scrollIndex = .message(index.withUpdatedTimestamp(clampedHistoryScrollTimestamp(index.timestamp, timeDifference: timeDifference)))
            default:
                scrollIndex = rawScrollIndex
            }

            for entry in toView.filteredEntries {
                if scrollIndex.isLessOrEqual(to: entry.appearance.entry.index) {
                    if case let .groupedPhotos(entries, _) = entry.appearance.entry {
                        for inner in entries {
                            if case let .MessageEntry(message, _, _, _, _, _, _) = inner {
                                let timestamp = clampedHistoryScrollTimestamp(message.timestamp, timeDifference: timeDifference)
                                let messageIndex = MessageIndex(message.withUpdatedTimestamp(timestamp))

                                if !scrollIndex.isLess(than: messageIndex) && scrollIndex.isLessOrEqual(to: messageIndex) {
                                    scrollToItem = position.swap(to: entry.appearance.entry.stableId, innerId: inner.stableId)
                                    break
                                }
                            }
                        }
                        if scrollToItem == nil {
                            scrollToItem = position.swap(to: entry.appearance.entry.stableId)
                        }
                    } else {
                        scrollToItem = position.swap(to: entry.appearance.entry.stableId)
                    }
                    break
                }
            }

            if scrollToItem == nil {
                for entry in toView.filteredEntries.reversed() {
                    if MessageHistoryAnchorIndex.message(entry.appearance.entry.index) < scrollIndex {
                        scrollToItem = position.swap(to: entry.appearance.entry.stableId)
                        break
                    }
                }
            }
        case let .scroll(state):
            scrollToItem = state
        }
    }
    return (scrollToItem, unreadOpeningAnchor)
}

private func makeHistoryEntries(from fromView: ChatHistoryView?, to toView: ChatHistoryView, timeDifference: TimeInterval, initialSize: NSSize, interaction: ChatInteraction, scrollPosition: ChatHistoryViewScrollPosition?, reason: ChatHistoryViewUpdateType, liveUpdate: Bool, side: TableSavingSide?, messagesViewQueue: Queue, preparesOpeningText: Bool, headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared], userInfo: ChatLoomHistoryUserInfoItem?, separators: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem], services: [ChatHistoryEntryId: ChatLoomHistoryServiceItem], attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem]?, media preparedMedia: [ChatHistoryEntryId: ChatCompactMediaItem]?, visibleRows: (() -> NSRange?)?) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
    return Signal { subscriber in
        let resolved = resolveHistoryScrollPosition(from: fromView, to: toView, timeDifference: timeDifference, scrollPosition: scrollPosition)
        let state: TableScrollState = resolved.scrollToItem ?? {
            switch reason {
            case .Generic(.Generic): return .none(liveUpdate: liveUpdate)
            case .Generic(.UpdateVisible) where interaction.mode.customChatContents != nil: return .saveVisible(.lower, false)
            case let .Initial(fadeIn) where !fadeIn: return .saveVisible(side ?? .upper, true)
            default: return .saveVisible(side ?? .upper, false)
            }
        }()
        let unreadOpeningAnchor = resolved.unreadOpeningAnchor

        var opening: ChatHistoryOpeningPosition? = {
            guard case .Initial = reason, case let .top(id, _, _, _, offset) = state else { return nil }
            switch scrollPosition {
            case .unread: return .initial(id: id, restoredOffset: nil)
            case .positionRestoration: return .initial(id: id, restoredOffset: offset)
            default: return nil
            }
        }()

        let isAIAssistant = interaction.mode.customChatContents?.kind.isAIAssistant == true
        func makeItem(_ entry: ChatWrappedEntry) -> HostedRowItem {
            let raw = entry.entry
            let presentation: TelegramPresentationTheme = raw.additionalData.chatTheme ?? theme
            let comment = entry.channelCommentButton
            let resolvedItem: HostedRowItem?
            switch raw {
            case .MessageEntry, .groupedPhotos:
                resolvedItem = ChatLoomHistoryItems.compact(initialSize, entry: raw, interaction: interaction, presentation: presentation,
                                                            channelCommentButton: comment, surface: .history(assistant: isAIAssistant), prepared: { candidate in
                    switch candidate {
                    case .media: return Thread.isMainThread ? preparedMedia?[entry.stableId] : nil
                    case .attachment: return Thread.isMainThread ? attachments?[entry.stableId] : nil
                    case .service: return services.isEmpty ? nil : services[entry.stableId]
                    default: return nil
                    }
                })
            case .DateEntry, .topicSeparator:
                resolvedItem = separators[entry.stableId] ?? ChatLoomHistorySeparatorItem.make(initialSize, entry: raw, interaction: interaction, presentation: presentation)
            case .UnreadEntry:
                resolvedItem = ChatLoomUnreadRowItem(initialSize, entry: raw, presentation: presentation)
            case .userInfo:
                resolvedItem = userInfo
            case .empty, .topThreadInset, .bottom:
                resolvedItem = ChatLoomHistorySpacerItem(initialSize, entry: raw, interaction: interaction)
            default:
                resolvedItem = headers[entry.stableId].map { ChatLoomHistoryHeaderItem(initialSize, entry: raw, prepared: $0, interaction: interaction) }
            }
            let item = resolvedItem ?? ChatLoomHistoryItems.fallback(initialSize, entry: raw, interaction: interaction, presentation: presentation, channelCommentButton: comment)
            _ = item.makeSize(initialSize.width)
            item.premeasuredWidth = initialSize.width
            return item
        }

        let firstTransition = preparesOpeningText || Queue.mainQueue().isCurrent()
        let cancelled = Atomic(value: false)
        let prevIsLoading = fromView?.originalView == nil || fromView?.originalView?.isLoading == true

        if firstTransition, prevIsLoading, fromView?.filteredEntries.isEmpty != false {
            var initialIndex = 0
            var items: [HostedRowItem] = []
            let entries = Array(toView.filteredEntries.reversed())

            switch state {
            case .top where opening != nil:
                if case let .initial(id, restoredOffset)? = opening,
                   var index = entries.firstIndex(where: { AnyHashable($0.stableId) == id }) {
                    let headerHeight = ChatHeaderBubblesView.totalHeight
                    let leadingEdge = restoredOffset ?? headerHeight
                    let heightBelowAnchor = initialSize.height - leadingEdge
                    let heightAboveAnchor = max(0, leadingEdge - headerHeight)
                    var measuredContext: [Int: HostedRowItem] = [:]
                    if let unreadOpeningAnchor,
                       let previous = entries.firstIndex(where: { AnyHashable($0.stableId) == unreadOpeningAnchor }) {
                        let anchor = chatUnreadOpeningAnchorIndex(divider: index, previous: previous, available: heightBelowAnchor) { i in
                            let item = measuredContext[i] ?? makeItem(entries[i])
                            measuredContext[i] = item
                            return item.ignoreAtInitialization ? 0 : item.height
                        }
                        if anchor == previous {
                            index = previous
                            opening = .initial(id: unreadOpeningAnchor, restoredOffset: nil)
                        }
                    }
                    var height: CGFloat = 0
                    initialIndex = index
                    for i in stride(from: index, through: 0, by: -1) {
                        let item = measuredContext.removeValue(forKey: i) ?? makeItem(entries[i])
                        items.append(item)
                        initialIndex = i
                        if !item.ignoreAtInitialization { height += item.height }
                        if height > heightBelowAnchor { break }
                    }
                    items.reverse()
                    var olderHeight: CGFloat = 0
                    for i in (index + 1) ..< entries.count {
                        if olderHeight >= heightAboveAnchor && height + olderHeight >= heightBelowAnchor { break }
                        let item = measuredContext.removeValue(forKey: i) ?? makeItem(entries[i])
                        items.append(item)
                        if !item.ignoreAtInitialization { olderHeight += item.height }
                    }
                }
            case let .top(stableId, _, _, _, relativeOffset):
                if let index = entries.firstIndex(where: { AnyHashable($0.stableId) == stableId }) {
                    var height = relativeOffset
                    var filled = false
                    var lower = index
                    for i in stride(from: index, through: 0, by: -1) {
                        let item = makeItem(entries[i])
                        if !item.ignoreAtInitialization { height += item.height }
                        items.append(item)
                        lower = i
                        if initialSize.height < height {
                            filled = true
                            break
                        }
                    }
                    items.reverse()
                    if !filled {
                        for i in (index + 1) ..< entries.count {
                            let item = makeItem(entries[i])
                            if !item.ignoreAtInitialization { height += item.height }
                            items.append(item)
                            if initialSize.height < height { break }
                        }
                    }
                    initialIndex = lower
                }
            case let .center(stableId, innerId, _, focus, relativeOffset):
                if let index = entries.firstIndex(where: { AnyHashable($0.stableId) == stableId }) {
                    let selection = chatInitialCenteredRows(count: entries.count, anchor: index, viewportHeight: initialSize.height,
                                                            hasInnerId: innerId != nil, focusesWholeRow: focus.isWholeRow, relativeOffset: relativeOffset,
                                                            makeItem: { makeItem(entries[$0]) },
                                                            height: { $0.ignoreAtInitialization ? 0 : $0.height })
                    initialIndex = selection.range.lowerBound
                    items = selection.items
                }
            default:
                var height: CGFloat = 0
                for entry in entries {
                    let item = makeItem(entry)
                    items.append(item)
                    if !item.ignoreAtInitialization { height += item.height }
                    if initialSize.height < height { break }
                }
            }

            let firstInsertion = items.enumerated().map { ($0.offset, $0.element) }
            var scrollState = state
            var ignoreHeight: CGFloat = 0
            for item in items.reversed() {
                if item.ignoreAtInitialization {
                    ignoreHeight += item.height
                } else if ignoreHeight > 0 {
                    scrollState = .bottom(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: ignoreHeight)
                }
            }
            if opening != nil {
                scrollState = .saveVisible(.upper, false)
            }
            subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: firstInsertion, updated: [], state: scrollState, isPartOfTransition: true), opening))

            let remainderOpening: ChatHistoryOpeningPosition? = opening == nil ? nil : .remainder
            messagesViewQueue.async {
                guard !cancelled.with({ $0 }) else { return }
                let firstInsertedRange = firstInsertion.isEmpty ? NSMakeRange(0, 0) : NSMakeRange(initialIndex, firstInsertion.count)
                var insertions: [(Int, HostedRowItem)] = []
                for i in 0 ..< entries.count {
                    if cancelled.with({ $0 }) {
                        subscriber.putCompletion()
                        return
                    }
                    if !firstInsertedRange.indexIn(i) {
                        insertions.append((i, makeItem(entries[i])))
                    }
                }
                subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: insertions, updated: [], state: .saveVisible(.upper, false), isPartOfTransition: true), remainderOpening))
                subscriber.putCompletion()
            }
        } else {
            let convert: (ChatWrappedEntry) -> HostedRowItem = { entry in
                cancelled.with({ $0 }) ? HostedRowItem(initialSize) : makeItem(entry)
            }
            if let visibleRows, Queue.mainQueue().isCurrent(), let fromEntries = fromView?.filteredEntries,
               fromEntries.count == toView.filteredEntries.count, let visible = visibleRows(), visible.location != NSNotFound {
                let entries = toView.filteredEntries
                if fromEntries.elementsEqual(entries, by: { $0.stableId == $1.stableId }) {
                    let lower = max(0, visible.location - 8)
                    let upper = min(entries.count, visible.location + visible.length + 8)
                    var transcript: ChatHistoryEntryId?
                    var now: [(Int, HostedRowItem)] = []
                    var later: [(Int, ChatWrappedEntry)] = []
                    for index in entries.indices.reversed() where fromEntries[index] != entries[index] {
                        let entry = entries[index]
                        let row = entries.count - 1 - index
                        if row >= lower && row < upper {
                            if transcriptChanged(fromEntries[index], entry) { transcript = entry.stableId }
                            now.append((row, makeItem(entry)))
                        } else {
                            later.append((row, entry))
                        }
                    }
                    let anchor = opening == nil && resolved.scrollToItem == nil ? transcript : nil
                    let placement = anchor.map { TableScrollState.saveVisible(.aroundIndex($0), true) } ?? state
                    subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: [], updated: now, animated: anchor != nil, state: placement, animateVisibleOnly: true), opening))
                    if later.isEmpty {
                        subscriber.putCompletion()
                    } else {
                        messagesViewQueue.async {
                            guard !cancelled.with({ $0 }) else {
                                subscriber.putCompletion()
                                return
                            }
                            let items = later.map { ($0.0, makeItem($0.1)) }
                            Queue.mainQueue().async {
                                subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: [], updated: items, animated: false, animateVisibleOnly: true), nil))
                                subscriber.putCompletion()
                            }
                        }
                    }
                    return ActionDisposable {
                        _ = cancelled.swap(true)
                    }
                }
            }
            let patchedPositions = toView.patchedPositions(from: fromView)
            let (removed, inserted, updated): ([Int], [(Int, HostedRowItem)], [(Int, HostedRowItem)])
            if let patchedPositions, let fromEntries = fromView?.filteredEntries {
                let count = toView.filteredEntries.count
                let changed = patchedPositions.filter { fromEntries[$0] != toView.filteredEntries[$0] }
                (removed, inserted, updated) = ([], [], changed.reversed().map { (count - 1 - $0, convert(toView.filteredEntries[$0])) })
            } else if let cut = toView.patchedTail(from: fromView), let fromEntries = fromView?.filteredEntries {
                (removed, inserted, updated) = entryChanges(Array(fromEntries[cut...]), right: Array(toView.filteredEntries[cut...]), id: \.stableId, reversed: true, convert)
            } else {
                (removed, inserted, updated) = entryChanges(fromView?.filteredEntries, right: toView.filteredEntries, id: \.stableId, reversed: true, convert)
            }
            var scrollState = state
            if removed.isEmpty, !inserted.isEmpty, inserted.allSatisfy(\.1.ignoreAtInitialization) {
                scrollState = .saveVisible(.lower, false)
            } else if !updated.isEmpty, removed.isEmpty, inserted.isEmpty, let fromEntries = fromView?.filteredEntries {
                if let id = findSummarizeScrollAnchor(from: fromEntries, to: toView.filteredEntries, updatedRows: updated.map(\.0), includeTranscript: resolved.scrollToItem == nil) {
                    scrollState = .saveVisible(.aroundIndex(id), true)
                }
            }
            if opening != nil {
                scrollState = .saveVisible(.upper, false)
            }
            subscriber.putNext((ChatHistoryTransition(deleted: removed, inserted: inserted, updated: updated, animated: scrollState.animated, state: scrollState, animateVisibleOnly: true), opening))
            subscriber.putCompletion()
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
        }
    }
}
