import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LoomCore
import LoomUI
import ChatHistoryModel
import ChatModeTypes
import FoundationUtils
import MessageUtils
import TelegramTheme
import TelegramUtils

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

func chatUnreadOpeningAnchorIndex(divider: Int, previous: Int, available: CGFloat, height: (Int) -> CGFloat) -> Int {
    guard previous > divider else { return divider }
    var unreadHeight: CGFloat = 0
    for i in stride(from: divider, through: 0, by: -1) {
        unreadHeight += height(i)
        if unreadHeight >= available {
            return divider
        }
    }
    return previous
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

func prepareEntries(from fromView:ChatHistoryView?, to toView:ChatHistoryView, timeDifference: TimeInterval, initialSize:NSSize, interaction:ChatInteraction, animated:Bool, scrollPosition:ChatHistoryViewScrollPosition?, reason:ChatHistoryViewUpdateType, animationInterface:TableAnimationInterface?, side: TableSavingSide?, messagesViewQueue: Queue, preparesOpeningText: Bool = false, visibleRows: (() -> NSRange?)? = nil) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
    func transitions(unreadText: LoomHostTextLayout?, headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared] = [:], userInfo: ChatLoomHistoryUserInfoItem? = nil, separators: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem] = [:], services: [ChatHistoryEntryId: ChatLoomHistoryServiceItem] = [:], attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem]? = nil, media: [ChatHistoryEntryId: ChatCompactMediaItem]? = nil) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
        makeHistoryEntries(from: fromView, to: toView, timeDifference: timeDifference, initialSize: initialSize,
                           interaction: interaction, animated: animated, scrollPosition: scrollPosition, reason: reason,
                           animationInterface: animationInterface, side: side, messagesViewQueue: messagesViewQueue,
                           preparesOpeningText: preparesOpeningText, unreadText: unreadText, headers: headers, userInfo: userInfo, separators: separators, services: services, attachments: attachments, media: media, visibleRows: visibleRows)
    }
    let unread = toView.filteredEntries.first(where: { $0.stableId == .unread })
    let unreadText = unread.map { ChatLoomUnreadRowItem.text(presentation: $0.entry.additionalData.chatTheme ?? theme) }
    var headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Content] = [:]
    let headerEntries = interaction.mode.isThreadMode || interaction.mode.isTopicMode || interaction.peerId == repliesPeerId
        ? toView.filteredEntries[...]
        : toView.filteredEntries.suffix(2)
    for entry in headerEntries {
        if let content = ChatLoomHistoryHeaderItem.Content(entry: entry.entry, topic: interaction.mode.isTopicMode,
                                                          presentation: entry.entry.additionalData.chatTheme ?? theme) {
            headers[entry.stableId] = content
        }
    }

    let userInfo = toView.filteredEntries.prefix(2).first { $0.stableId == .userInfo }?.entry
    let cached = unreadText.flatMap(ChatLoomUnreadRowItem.cachedLayout)
    typealias PreparedLabels = (LoomHostTextLayout?, [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared], ChatLoomHistoryUserInfoItem?, [ChatHistoryEntryId: ChatLoomHistorySeparatorItem], [ChatHistoryEntryId: ChatLoomHistoryServiceItem], [ChatHistoryEntryId: ChatCompactAttachmentItem]?, [ChatHistoryEntryId: ChatCompactMediaItem]?)
    return Signal { subscriber in
        let mainQueue = Queue.mainQueue()
        let shapesOpeningRowsOffMain = preparesOpeningText && messagesViewQueue !== mainQueue
        let measuresOnMain = mainQueue.isCurrent() && !shapesOpeningRowsOffMain && visibleRows == nil
        let separatorEntries = measuresOnMain ? toView.filteredEntries.filter { ChatLoomHistorySeparatorItem.Kind(entry: $0.entry) != nil } : []
        let preparesCompactForMain = mainQueue.isCurrent() && !shapesOpeningRowsOffMain
        let serviceEntries = preparesCompactForMain ? toView.filteredEntries.filter {
            (measuresOnMain || $0.entry.isFakeMessage) && ChatLoomHistoryServiceItem.handles($0.entry)
        } : []
        let attachmentEntries = preparesCompactForMain ? toView.filteredEntries.filter { ChatCompactAttachmentItem.isAttachmentEntry($0.entry) } : []
        let mediaEntries = preparesCompactForMain ? toView.filteredEntries.filter { ChatCompactMediaItem.isMediaEntry($0.entry) } : []
        if separatorEntries.isEmpty && serviceEntries.isEmpty && attachmentEntries.isEmpty && mediaEntries.isEmpty && headers.isEmpty && userInfo == nil && (unreadText == nil || cached != nil) {
            let rows = transitions(unreadText: cached)
            let measured = shapesOpeningRowsOffMain ? (rows |> runOn(messagesViewQueue)) : rows
            return measured.start(next: subscriber.putNext, completed: subscriber.putCompletion)
        }

        let preparation = Signal<PreparedLabels, NoError> { subscriber in
            let unread = cached ?? unreadText.flatMap(ChatLoomUnreadRowItem.prepare)
            let prepared = headers.mapValues { ChatLoomHistoryHeaderItem.Prepared(content: $0, rowWidth: initialSize.width) }
            let card = userInfo.flatMap { entry -> ChatLoomHistoryUserInfoItem? in
                guard let content = ChatLoomHistoryUserInfoItem.Content(entry: entry, interaction: interaction) else { return nil }
                let width = ChatHistoryMetrics.current.userInfoCardWidth
                let layout = ChatLoomHistoryUserInfoItem.Layout(content: content.card, width: width)
                return ChatLoomHistoryUserInfoItem(initialSize, entry: entry, content: content, layout: layout, preparedWidth: width, interaction: interaction)
            }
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
            subscriber.putNext((unread, prepared, card, separators, services, preparesCompactForMain ? attachments : nil, preparesCompactForMain ? media : nil))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        if visibleRows != nil, mainQueue.isCurrent(), serviceEntries.isEmpty, attachmentEntries.isEmpty, mediaEntries.isEmpty {
            var labels: PreparedLabels?
            _ = preparation.start(next: { labels = $0 })
            if let labels {
                return transitions(unreadText: labels.0, headers: labels.1, userInfo: labels.2, separators: labels.3, services: labels.4, attachments: labels.5, media: labels.6).start(next: subscriber.putNext, completed: subscriber.putCompletion)
            }
        }
        let queue = preparesCompactForMain ? mainQueue : messagesViewQueue
        let measured = preparation
            |> runOn(ChatLoomUnreadRowItem.preparationQueue)
            |> deliverOn(queue)
            |> mapToSignal { transitions(unreadText: $0.0, headers: $0.1, userInfo: $0.2, separators: $0.3, services: $0.4, attachments: $0.5, media: $0.6) }
        return measured.start(next: subscriber.putNext, completed: subscriber.putCompletion)
    }
}

private func makeHistoryEntries(from fromView: ChatHistoryView?, to toView: ChatHistoryView, timeDifference: TimeInterval, initialSize: NSSize, interaction: ChatInteraction, animated: Bool, scrollPosition: ChatHistoryViewScrollPosition?, reason: ChatHistoryViewUpdateType, animationInterface: TableAnimationInterface?, side: TableSavingSide?, messagesViewQueue: Queue, preparesOpeningText: Bool, unreadText: LoomHostTextLayout?, headers: [ChatHistoryEntryId: ChatLoomHistoryHeaderItem.Prepared], userInfo: ChatLoomHistoryUserInfoItem?, separators: [ChatHistoryEntryId: ChatLoomHistorySeparatorItem], services: [ChatHistoryEntryId: ChatLoomHistoryServiceItem], attachments: [ChatHistoryEntryId: ChatCompactAttachmentItem]?, media preparedMedia: [ChatHistoryEntryId: ChatCompactMediaItem]?, visibleRows: (() -> NSRange?)?) -> Signal<(ChatHistoryTransition, ChatHistoryOpeningPosition?), NoError> {
    return Signal { subscriber in
    
        
//        subscriber.putNext(ChatHistoryTransition(deleted: [], inserted: [], updated: [], animated: animated, state: .none(nil), grouping: true))
//        subscriber.putCompletion()
        
        let initialSize = initialSize
        
        var scrollToItem:TableScrollState? = nil
        var unreadOpeningAnchor: AnyHashable?
        let offset:CGFloat = 0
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
                
                let timestamp = Int32(min(TimeInterval(scrollIndex.timestamp) - timeDifference, TimeInterval(Int32.max)))

                
                let scrollIndex = scrollIndex.withUpdatedTimestamp(timestamp)
                var index = toView.filteredEntries.count - 1
                for entry in toView.filteredEntries {
                    if entry.appearance.entry.index >= scrollIndex {
                        scrollToItem = .top(id: entry.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: relativeOffset)
                        break
                    }
                    index -= 1
                }
                
                if scrollToItem == nil {
                    var index = 0
                    for entry in toView.filteredEntries.reversed() {
                        if entry.appearance.entry.index < scrollIndex {
                            scrollToItem = .top(id: entry.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: relativeOffset)
                            break
                        }
                        index += 1
                    }
                }
            case let .index(scrollIndex, position, _, _):
                let scrollIndex = scrollIndex.withSubstractedTimestamp(Int32(timeDifference))

                for entry in toView.filteredEntries {
                    if scrollIndex.isLessOrEqual(to: entry.appearance.entry.index) {
                        if case let .groupedPhotos(entries, _) = entry.appearance.entry {
                            for inner in entries {
                                if case let .MessageEntry(message, _, _, _, _, _, _) = inner {
                                    let timestamp = Int32(min(TimeInterval(message.timestamp) - timeDifference, TimeInterval(Int32.max)))

                                    let messageIndex = MessageIndex(message.withUpdatedTimestamp(timestamp))
                                    
                                    if !scrollIndex.isLess(than: messageIndex) && scrollIndex.isLessOrEqual(to: messageIndex) {
                                        scrollToItem = position.swap(to: entry.appearance.entry.stableId, innerId: inner.stableId)
                                    }
                                }
                            }
                        } else {
                            scrollToItem = position.swap(to: entry.appearance.entry.stableId)
                        }
                        break
                    }
                }
                
                if scrollToItem == nil {
                    var index = 0
                    for entry in toView.filteredEntries.reversed() {
                        if MessageHistoryAnchorIndex.message(entry.appearance.entry.index) < scrollIndex {
                            scrollToItem = position.swap(to: entry.appearance.entry.stableId)
                            break
                        }
                        index += 1
                    }
                }
            case let .scroll(state):
                scrollToItem = state
            }
        }
        
        if scrollToItem == nil {
            scrollToItem = .saveVisible(side ?? .upper, false)
            
            switch reason {
            case let .Generic(type):
                switch type {
                case .Generic:
                    scrollToItem = .none(animationInterface)
                case .UpdateVisible where interaction.mode.customChatContents != nil:
                    scrollToItem = .saveVisible(.lower, false)
                default:
                    break
                }
            case let .Initial(fadeIn):
                if !fadeIn {
                    scrollToItem = .saveVisible(side ?? .upper, true)
                }
            }
        }

        var opening: ChatHistoryOpeningPosition?
        if case .Initial = reason, case let .top(id, _, _, _, offset)? = scrollToItem {
            switch scrollPosition {
            case .unread:
                opening = .initial(id: id, restoredOffset: nil)
            case .positionRestoration:
                opening = .initial(id: id, restoredOffset: offset)
            default:
                opening = nil
            }
        } else {
            opening = nil
        }
        
        
        func makeItem(_ entry: ChatWrappedEntry) -> HostedRowItem {
            #if DEBUG
            if Thread.isMainThread {
                ChatMergeProbe.mainThreadItems += 1
            }
            #endif
            #if DEBUG || LOOM_BENCH
            ChatHistoryUpdateProbe.add(.rowsPrepared)
            if Thread.isMainThread {
                ChatHistoryUpdateProbe.add(.rowsPreparedOnMain)
            }
            #endif
            let presentation: TelegramPresentationTheme = entry.entry.additionalData.chatTheme ?? theme
            
            let item: HostedRowItem
            if let unreadText, let unread = ChatLoomUnreadRowItem(initialSize, entry: entry.entry, presentation: presentation, text: unreadText) {
                item = unread
            } else if let card = ChatCompactEmbeddedCardItem.make(initialSize, entry: entry.entry, interaction: interaction) {
                item = card
            } else if let widget = ChatCompactAssistantWidgetItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = widget
            } else if let widget = ChatCompactLoomWidgetItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = widget
            } else if let activity = ChatCompactActivityItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = activity
            } else if let widget = ChatCompactWidgetMediaItem.makeWidget(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = widget
            } else if let audio = ChatCompactGroupedAudioItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = audio
            } else if let audio = ChatCompactMediaAudioItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = audio
            } else if let sticker = ChatCompactStickerItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = sticker
            } else if let location = ChatCompactLocationItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = location
            } else if let media = (Thread.isMainThread ? preparedMedia : nil).map({ $0[entry.stableId] }) ?? ChatCompactMediaItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = media
            } else if let separator = separators[entry.stableId] ?? ChatLoomHistorySeparatorItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = separator
            } else if let header = headers[entry.stableId] {
                item = ChatLoomHistoryHeaderItem(initialSize, entry: entry.entry, prepared: header, interaction: interaction)
            } else if let userInfo, entry.stableId == .userInfo {
                item = userInfo
            } else if let spacer = ChatLoomHistorySpacerItem(initialSize, entry: entry.entry, interaction: interaction) {
                item = spacer
            } else if let attachment = attachments?[entry.stableId] {
                item = attachment
            } else if attachments == nil,
                      let attachment = ChatCompactAttachmentItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation) {
                item = attachment
            } else if let story = ChatCompactStoryMentionItem.makeMention(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                    channelCommentButton: entry.channelCommentButton) {
                item = story
            } else if let gift = ChatCompactGiftCardItem.makeGift(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                  channelCommentButton: entry.channelCommentButton) {
                item = gift
            } else if let action = ChatCompactActionCardItem.makeAction(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                        channelCommentButton: entry.channelCommentButton) {
                item = action
            } else if let update = ChatCompactPhotoUpdateItem.makePhotoUpdate(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                              channelCommentButton: entry.channelCommentButton) {
                item = update
            } else if ChatLoomHistoryServiceItem.handles(entry.entry),
                      let service = (services.isEmpty ? nil : services[entry.stableId]) ?? ChatLoomHistoryServiceItem.make(initialSize, entry: entry.entry, interaction: interaction,
                presentation: presentation, channelCommentButton: entry.channelCommentButton) {
                item = service
            } else if let card = ChatCompactServiceCardItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                                 channelCommentButton: entry.channelCommentButton) {
                item = card
            } else if let compact = ChatCompactTextItem(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation, channelCommentButton: entry.channelCommentButton) {
                item = compact
            } else if let card = ChatCompactCardItem.make(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation,
                                                                          channelCommentButton: entry.channelCommentButton) {
                item = card
            } else {
                item = ChatLoomHistoryItems.fallback(initialSize, entry: entry.entry, interaction: interaction, presentation: presentation, channelCommentButton: entry.channelCommentButton)
            }
            _ = item.makeSize(initialSize.width)
            item.premeasuredWidth = initialSize.width
            return item;
        }
        
        let firstTransition = preparesOpeningText || Queue.mainQueue().isCurrent()
        let cancelled = Atomic(value: false)
        
        let prevIsLoading = fromView?.originalView == nil || fromView?.originalView?.isLoading == true 
        
        if firstTransition, let state = scrollToItem, prevIsLoading, fromView?.filteredEntries.isEmpty != false {
                        
            var initialIndex:Int = 0
            var height:CGFloat = 0
            var firstInsertion:[(Int, HostedRowItem)] = []
            let entries = Array(toView.filteredEntries.reversed())
            
            switch state {
            case .top where opening != nil:
                guard case let .initial(id, restoredOffset)? = opening else { break }
                if var index = entries.firstIndex(where: { AnyHashable($0.stableId) == id }) {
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
                    initialIndex = index
                    for i in stride(from: index, through: 0, by: -1) {
                        let item = measuredContext.removeValue(forKey: i) ?? makeItem(entries[i])
                        firstInsertion.append((0, item))
                        initialIndex = i
                        if !item.ignoreAtInitialization {
                            height += item.height
                        }
                        if height > heightBelowAnchor {
                            break
                        }
                    }
                    firstInsertion.reverse()
                    var olderHeight: CGFloat = 0
                    for i in (index + 1) ..< entries.count {
                        if olderHeight >= heightAboveAnchor && height + olderHeight >= heightBelowAnchor {
                            break
                        }
                        let item = measuredContext.removeValue(forKey: i) ?? makeItem(entries[i])
                        firstInsertion.append((0, item))
                        if !item.ignoreAtInitialization {
                            olderHeight += item.height
                        }
                    }
                    for i in firstInsertion.indices {
                        firstInsertion[i].0 = i
                    }
                }
            case let .top(stableId, _, _, _, relativeOffset):
                var index:Int? = nil
                height = relativeOffset
                for k in 0 ..< entries.count {
                    if AnyHashable(entries[k].stableId) == stableId {
                        let x:Int = Int(ceil(abs(offset) / 28))
                        index = min(entries.count - 1, k + x)
                        break
                    }
                }
                
                if let index = index {
                    var success:Bool = false
                    var j:Int = index
                    for i in stride(from: index, to: -1, by: -1) {
                        let item = makeItem(entries[i])
                        if !item.ignoreAtInitialization {
                            height += item.height
                        }
                        firstInsertion.append((index - j, item))
                        j -= 1
                        if initialSize.height + offset < height {
                            success = true
                            break
                        }
                    }
                    
                    if !success {
                        for i in (index + 1) ..< entries.count {
                            let item = makeItem(entries[i])
                            if !item.ignoreAtInitialization {
                                height += item.height
                            }
                            firstInsertion.insert((0, item), at: 0)
                            if initialSize.height + offset < height {
                                success = true
                                break
                            }
                        }
                    }
                    
                    var reversed:[(Int, HostedRowItem)] = []
                    var k:Int = 0
                    
                    for f in firstInsertion.reversed() {
                        reversed.append((k, f.1))
                        k += 1
                    }
                
                    firstInsertion = reversed
                    

                    
                    if success {
                        initialIndex = (j + 1)
                    } else {
                        let alreadyInserted = firstInsertion.count
                        for i in alreadyInserted ..< entries.count {
                            let item = makeItem(entries[i])
                            height += item.height
                            firstInsertion.append((i, item))
                            if initialSize.height + offset < height {
                                break
                            }
                        }
                    }
                    
                    
                }
            case let .center(stableId, innerId, _, focus, relativeOffset):
                if let index = entries.firstIndex(where: { AnyHashable($0.stableId) == stableId }) {
                    let selection = chatInitialCenteredRows(count: entries.count, anchor: index, viewportHeight: initialSize.height, accountForAnchorHeight: innerId == nil && focus.isWholeRow && relativeOffset == 0, makeItem: { index in
                        makeItem(entries[index])
                    }, height: { item in
                        item.ignoreAtInitialization ? 0 : item.height
                    })
                    initialIndex = selection.range.lowerBound
                    firstInsertion = selection.items.enumerated().map { ($0.offset, $0.element) }
                }
            default:
                for i in 0 ..< entries.count {
                    let item = makeItem(entries[i])
                    firstInsertion.append((i, item))
                    if !item.ignoreAtInitialization {
                        height += item.height
                    }
                    if initialSize.height < height {
                        break
                    }
                }
            }
            var scrollState = state
            var ignoreHeight: CGFloat = 0
            for (_, item) in firstInsertion.reversed() {
                if item.ignoreAtInitialization {
                    ignoreHeight += item.height
                } else {
                    if ignoreHeight > 0 {
                        scrollState = .bottom(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: ignoreHeight)
                    }
                }
            }
            if opening != nil {
                scrollState = .saveVisible(.upper, false)
            }
            subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: firstInsertion, updated: [], state: scrollState, isPartOfTransition: true), opening))
             
            
            let remainderOpening: ChatHistoryOpeningPosition? = opening == nil ? nil : .remainder
            messagesViewQueue.async {
                if !cancelled.with({ $0 }) {
                    
                    var firstInsertedRange:NSRange = NSMakeRange(0, 0)
                    
                    if !firstInsertion.isEmpty {
                        firstInsertedRange = NSMakeRange(initialIndex, firstInsertion.count)
                    }
                    
                    var insertions:[(Int, HostedRowItem)] = []
                    let updates:[(Int, HostedRowItem)] = []
                    
                    let finish:()->Void = {
                        subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: insertions, updated: updates, state: .saveVisible(.upper, false), isPartOfTransition: true), remainderOpening))
                        subscriber.putCompletion()
                    }
                    
                    var mustBreak = false
                    for i in 0 ..< entries.count {
                        let item:HostedRowItem
                        if cancelled.with({ $0 }) || mustBreak {
                            mustBreak = true
                            subscriber.putCompletion()
                            return
                        }
                        if firstInsertedRange.indexIn(i) {
                            //item = firstInsertion[i - initialIndex].1
                            //updates.append((i, item))
                        } else {
                            item = makeItem(entries[i])
                            insertions.append((i, item))
                        }
                    }
                    finish()
                }
            }
            
        } else if let state = scrollToItem {
            let convert: (ChatWrappedEntry) -> HostedRowItem = { entry in
                if !cancelled.with({ $0 }) {
                    return makeItem(entry)
                } else {
                    return HostedRowItem(initialSize)
                }
            }
            if let visibleRows, Queue.mainQueue().isCurrent(), let fromEntries = fromView?.filteredEntries,
               fromEntries.count == toView.filteredEntries.count, let visible = visibleRows(), visible.location != NSNotFound {
                let (deletedEntries, insertedEntries, updatedEntries) = mergeListsStableWithUpdates(leftList: fromEntries, rightList: toView.filteredEntries)
                if deletedEntries.isEmpty, insertedEntries.isEmpty {
                    let count = toView.filteredEntries.count
                    let margin = 8
                    let lower = max(0, visible.location - margin)
                    let upper = min(count, visible.location + visible.length + margin)
                    var now: [(Int, HostedRowItem)] = []
                    var later: [(Int, ChatWrappedEntry)] = []
                    for (index, entry, _) in updatedEntries.reversed() {
                        let row = count - 1 - index
                        if row >= lower && row < upper {
                            now.append((row, makeItem(entry)))
                        } else {
                            later.append((row, entry))
                        }
                    }
                    subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: [], updated: now, animated: false, state: state, grouping: true, animateVisibleOnly: true), opening))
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
                                subscriber.putNext((ChatHistoryTransition(deleted: [], inserted: [], updated: items, animated: false, state: .none(nil), grouping: true, animateVisibleOnly: true), nil))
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
            let (removed,inserted,updated): ([Int], [(Int, HostedRowItem)], [(Int, HostedRowItem)])
            if let patchedPositions, let fromEntries = fromView?.filteredEntries {
                let count = toView.filteredEntries.count
                let changed = patchedPositions.filter { fromEntries[$0] != toView.filteredEntries[$0] }
                (removed, inserted, updated) = ([], [], changed.reversed().map { (count - 1 - $0, convert(toView.filteredEntries[$0])) })
            } else if let cut = toView.patchedTail(from: fromView), let fromEntries = fromView?.filteredEntries {
                (removed, inserted, updated) = proccessEntries(Array(fromEntries[cut...]), right: Array(toView.filteredEntries[cut...]), convert)
            } else {
                (removed, inserted, updated) = proccessEntries(fromView?.filteredEntries, right: toView.filteredEntries, convert)
            }
            var grouping: Bool = true
            
            var scrollState = state
            if removed.isEmpty, !inserted.isEmpty {
                var addAdded: Bool = true
                for inserted in inserted {
                    if !inserted.1.ignoreAtInitialization {
                        addAdded = false
                        break
                    }
                }
                if addAdded {
                    scrollState = .saveVisible(.lower, false)
                }
            } else if !updated.isEmpty, removed.isEmpty, inserted.isEmpty {
                if let patchedPositions, let fromEntries = fromView?.filteredEntries {
                    for position in patchedPositions {
                        let toEntry = toView.filteredEntries[position]
                        if fromEntries[position].entry.additionalData.summarize != toEntry.entry.additionalData.summarize {
                            scrollState = .saveVisible(.aroundIndex(toEntry.stableId), true)
                            grouping = false
                            break
                        }
                    }
                } else if let fromEntries = fromView?.filteredEntries {
                    var fromByStableId: [ChatHistoryEntryId: ChatWrappedEntry] = [:]
                    fromByStableId.reserveCapacity(fromEntries.count)
                    for entry in fromEntries {
                        fromByStableId[entry.stableId] = entry
                    }
                    for toEntry in toView.filteredEntries {
                        if let fromEntry = fromByStableId[toEntry.stableId] {
                            if fromEntry.entry.additionalData.summarize != toEntry.entry.additionalData.summarize {
                                scrollState = .saveVisible(.aroundIndex(toEntry.stableId), true)
                                grouping = false
                                break
                            }
                        }
                    }
                }
            }
           
            if opening != nil {
                scrollState = .saveVisible(.upper, false)
            }
            subscriber.putNext((ChatHistoryTransition(deleted: removed, inserted: inserted, updated: updated, animated: scrollState.animated, state: scrollState, grouping: grouping, animateVisibleOnly: true), opening))
            subscriber.putCompletion()
        }
        return ActionDisposable {
            _ = cancelled.swap(true)
        }
    }
}
