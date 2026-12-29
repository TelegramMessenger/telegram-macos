import ChatCore
import ChatHeaderPanels
import ChatHistoryModel
import ChatModeTypes
import Foundation
import HostedRows
import LoomUI
import TelegramCore
import TelegramTheme
import TelegramUtils

let chatRetiredHistoryQueue = DispatchQueue(label: "chat.history.retired", qos: .utility)

enum ChatHistoryOpeningPosition {
    case initial(id: AnyHashable, restoredOffset: CGFloat?)
    case remainder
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
            var scrollIndex = rawScrollIndex
            if case let .message(index) = rawScrollIndex {
                scrollIndex = .message(index.withUpdatedTimestamp(clampedHistoryScrollTimestamp(index.timestamp, timeDifference: timeDifference)))
            }

            for entry in toView.filteredEntries {
                if scrollIndex.isLessOrEqual(to: entry.appearance.entry.index) {
                    if case let .groupedPhotos(entries, _) = entry.appearance.entry {
                        for inner in entries {
                            if case let .MessageEntry(message, _, _, _, _, _, _) = inner {
                                let timestamp = clampedHistoryScrollTimestamp(message.timestamp, timeDifference: timeDifference)
                                let messageIndex = EngineMessage.Index(message.withUpdatedTimestamp(timestamp))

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
                    if .message(entry.appearance.entry.index) < scrollIndex {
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

struct ChatHistoryRowBuilder {
    typealias Emit = (_ transition: ChatHistoryTransition, _ opening: ChatHistoryOpeningPosition?, _ isLast: Bool) -> Void

    struct Batch {
        let transition: ChatHistoryTransition
        let opening: ChatHistoryOpeningPosition?
        let shownEntries: [ChatWrappedEntry]?
        let next: (() -> Batch?)?
    }

    let from: ChatHistoryView?
    let to: ChatHistoryView
    var change = ChatHistoryChange()
    var opens = false
    var visible: NSRange?
    let size: CGSize
    var timeDifference: Double = 0
    let interaction: ChatInteraction
    var isCancelled: () -> Bool = { false }

    func build() -> Batch {
        let resolved = resolveHistoryScrollPosition(from: from, to: to, timeDifference: timeDifference, scrollPosition: change.scroll)
        let state = resolved.scrollToItem ?? restingState
        let opening = openingPosition(state)
        let wasLoading = from?.originalView?.isLoading != false
        if opens, wasLoading, from?.filteredEntries.isEmpty != false {
            return buildOpening(state, opening, unreadAnchor: resolved.unreadOpeningAnchor)
        } else if let visible, let from, from.filteredEntries.elementsEqual(to.filteredEntries, by: { $0.stableId == $1.stableId }) {
            return buildRestyled(from, near: visible, state, opening, keepsScroll: resolved.scrollToItem != nil)
        } else {
            return buildChanges(state, opening, keepsScroll: resolved.scrollToItem != nil)
        }
    }

    func build(_ emit: Emit) {
        var batch: Batch? = build()
        while let current = batch {
            emit(current.transition, current.opening, current.next == nil)
            batch = isCancelled() ? nil : current.next?()
        }
    }

    private var restingState: TableScrollState {
        switch change.type {
        case .Generic(.Generic): return .none(liveUpdate: true)
        case .Generic(.UpdateVisible) where interaction.mode.customChatContents != nil: return .saveVisible(.lower, false)
        case .Initial(fadeIn: false): return .saveVisible(change.side ?? .upper, true)
        default: return .saveVisible(change.side ?? .upper, false)
        }
    }

    private func openingPosition(_ state: TableScrollState) -> ChatHistoryOpeningPosition? {
        guard case .Initial = change.type, case let .top(id, _, _, _, offset) = state else { return nil }
        switch change.scroll {
        case .unread: return .initial(id: id, restoredOffset: nil)
        case .positionRestoration: return .initial(id: id, restoredOffset: offset)
        default: return nil
        }
    }

    private func row(_ entry: ChatWrappedEntry) -> HostedRowItem {
        let surface = ChatLoomHistoryItems.Surface.history(assistant: interaction.mode.customChatContents?.kind.isAIAssistant == true)
        let row = ChatLoomHistoryItems.item(size, entry: entry.entry, interaction: interaction, presentation: entry.entry.additionalData.chatTheme ?? theme,
                                            channelCommentButton: entry.channelCommentButton, surface: surface)
        _ = row.makeSize(size.width)
        row.premeasuredWidth = size.width
        return row
    }

    private func buildOpening(_ state: TableScrollState, _ position: ChatHistoryOpeningPosition?, unreadAnchor: AnyHashable?) -> Batch {
        let entries = Array(to.filteredEntries.reversed())
        var opening = position
        var rows: [Int: HostedRowItem] = [:]
        func built(_ index: Int) -> HostedRowItem {
            if let row = rows[index] { return row }
            let row = self.row(entries[index])
            rows[index] = row
            return row
        }
        func height(_ row: HostedRowItem) -> CGFloat { row.ignoreAtInitialization ? 0 : row.height }
        func index(of id: AnyHashable) -> Int? { entries.firstIndex { AnyHashable($0.stableId) == id } }

        var shown = 0 ..< 0
        switch state {
        case let .top(id, _, _, _, inset):
            guard var anchor = index(of: id) else { break }
            var newer = inset, older = CGFloat.zero, below = size.height, above = CGFloat.zero
            if case let .initial(_, offset)? = opening {
                let header = ChatHeaderBubblesView.totalHeight
                newer = 0
                below = size.height - (offset ?? header)
                above = max(0, (offset ?? header) - header)
                if let unreadAnchor, let previous = index(of: unreadAnchor),
                   chatUnreadOpeningAnchorIndex(divider: anchor, previous: previous, available: below, height: { height(built($0)) }) == previous {
                    anchor = previous
                    opening = .initial(id: unreadAnchor, restoredOffset: nil)
                }
            }
            shown = anchor ..< anchor + 1
            newer += height(built(anchor))
            while newer <= below, shown.lowerBound > 0 {
                shown = shown.lowerBound - 1 ..< shown.upperBound
                newer += height(built(shown.lowerBound))
            }
            while older < above || newer + older < below, shown.upperBound < entries.count {
                older += height(built(shown.upperBound))
                shown = shown.lowerBound ..< shown.upperBound + 1
            }
        case let .center(id, innerId, _, focus, inset):
            guard let anchor = index(of: id) else { break }
            shown = chatInitialCenteredRows(count: entries.count, anchor: anchor, viewportHeight: size.height, hasInnerId: innerId != nil,
                                            focusesWholeRow: focus.isWholeRow, relativeOffset: inset, makeItem: built, height: height).range
        default:
            var filled = CGFloat.zero
            while filled <= size.height, shown.upperBound < entries.count {
                filled += height(built(shown.upperBound))
                shown = 0 ..< shown.upperBound + 1
            }
        }

        var placement = state
        var ignored = CGFloat.zero
        for index in shown.reversed() {
            let row = built(index)
            if row.ignoreAtInitialization {
                ignored += row.height
            } else if ignored > 0 {
                placement = .bottom(id: row.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: ignored)
            }
        }
        if opening != nil { placement = .saveVisible(.upper, false) }
        let first = ChatHistoryTransition(deleted: [], inserted: shown.enumerated().map { ($0.offset, built($0.element)) }, updated: [],
                                          state: placement, isPartOfTransition: true)
        let hasRemainder = shown.count < entries.count
        let next: (() -> Batch?)? = hasRemainder ? { [self] in
            var remainder: [(Int, HostedRowItem)] = []
            for index in entries.indices where !shown.contains(index) {
                if isCancelled() { return nil }
                remainder.append((index, row(entries[index])))
            }
            return Batch(transition: ChatHistoryTransition(deleted: [], inserted: remainder, updated: [], state: .saveVisible(.upper, false), isPartOfTransition: true),
                         opening: .remainder, shownEntries: nil, next: nil)
        } : nil
        return Batch(transition: first, opening: opening, shownEntries: hasRemainder ? Array(entries[shown].reversed()) : nil, next: next)
    }

    private func buildRestyled(_ from: ChatHistoryView, near visible: NSRange, _ state: TableScrollState, _ opening: ChatHistoryOpeningPosition?,
                               keepsScroll: Bool) -> Batch {
        let entries = to.filteredEntries
        let near = visible.location - 8 ..< visible.location + visible.length + 8
        let changed = entries.indices.reversed().filter { from.filteredEntries[$0] != entries[$0] }.map { (row: entries.count - 1 - $0, index: $0) }
        let now = changed.filter { near.contains($0.row) }, later = changed.filter { !near.contains($0.row) }
        let transcript = now.last { transcriptChanged(from.filteredEntries[$0.index], entries[$0.index]) }.map { entries[$0.index].stableId }
        let anchor = opening == nil && !keepsScroll ? transcript : nil
        let first = ChatHistoryTransition(deleted: [], inserted: [], updated: now.map { ($0.row, row(entries[$0.index])) }, animated: anchor != nil,
                                          state: anchor.map { .saveVisible(.aroundIndex($0), true) } ?? state, animateVisibleOnly: true)
        var partialEntries: [ChatWrappedEntry]?
        if !later.isEmpty {
            var shown = from.filteredEntries
            for item in now { shown[item.index] = entries[item.index] }
            partialEntries = shown
        }
        let next: (() -> Batch?)? = later.isEmpty ? nil : { [self] in
            guard !isCancelled() else { return nil }
            return Batch(transition: ChatHistoryTransition(deleted: [], inserted: [], updated: later.map { ($0.row, row(entries[$0.index])) }, animateVisibleOnly: true),
                         opening: nil, shownEntries: nil, next: nil)
        }
        return Batch(transition: first, opening: opening, shownEntries: partialEntries, next: next)
    }

    private func buildChanges(_ state: TableScrollState, _ opening: ChatHistoryOpeningPosition?, keepsScroll: Bool) -> Batch {
        let entries = to.filteredEntries
        let old = from?.filteredEntries
        let convert: (ChatWrappedEntry) -> HostedRowItem = { isCancelled() ? HostedRowItem(size) : row($0) }
        let (removed, inserted, updated): ([Int], [(Int, HostedRowItem)], [(Int, HostedRowItem)])
        if let old, let positions = to.patchedPositions(from: from) {
            (removed, inserted) = ([], [])
            updated = positions.reversed().filter { old[$0] != entries[$0] }.map { (entries.count - 1 - $0, convert(entries[$0])) }
        } else {
            let cut = to.patchedTail(from: from) ?? 0
            (removed, inserted, updated) = entryChanges(old.map { Array($0[cut...]) }, right: Array(entries[cut...]), id: \.stableId, reversed: true, convert)
        }
        var placement = state
        if removed.isEmpty, !inserted.isEmpty, inserted.allSatisfy(\.1.ignoreAtInitialization) {
            placement = .saveVisible(.lower, false)
        } else if let old, !updated.isEmpty, removed.isEmpty, inserted.isEmpty,
                  let id = findSummarizeScrollAnchor(from: old, to: entries, updatedRows: updated.map(\.0), includeTranscript: !keepsScroll) {
            placement = .saveVisible(.aroundIndex(id), true)
        }
        if opening != nil { placement = .saveVisible(.upper, false) }
        return Batch(transition: ChatHistoryTransition(deleted: removed, inserted: inserted, updated: updated, animated: placement.animated, state: placement,
                                                       animateVisibleOnly: true), opening: opening, shownEntries: nil, next: nil)
    }
}
