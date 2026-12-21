import Foundation
import LoomAppKit
import TelegramCore
import Postbox
import ChatHistoryModel

extension ChatController {
    func installScrollHandling() {
        genericView.history.setScrollHandler({ [weak self] scroll in
            guard let `self` = self else {return}
            
            let view = self.previousView.with { $0?.originalView }
            if let view = view {
                var messageIndex:MessageIndex?

                let visible = self.genericView.history.visibleRows()
                
                switch scroll.direction {
                case .top:
                    if view.laterId != nil {
                        for i in visible.min ..< visible.max {
                            if let item = self.genericView.history.item(at: i) as? ChatHistoryMessageRow, !item.ignoreAtInitialization {
                                messageIndex = item.entry.index
                                break
                            }
                        }
                    } else if view.laterId == nil, !view.holeLater, let locationValue = self.locationValue, !locationValue.content.isAtUpperBound, view.anchorIndex != .upperBound {
                        messageIndex = .upperBound(peerId: self.chatInteraction.peerId)
                    }
                case .bottom:
                    if let contents = self.mode.customChatContents {
                        contents.loadMore()
                    } else if view.earlierId != nil, self.chatInteraction.hiddenChatsFloor == nil {
                        for i in stride(from: visible.max - 1, to: -1, by: -1) {
                            if let item = self.genericView.history.item(at: i) as? ChatHistoryMessageRow, !item.ignoreAtInitialization {
                                messageIndex = item.entry.index
                                break
                            }
                        }
                    }
                case .none:
                    break
                }
                if let messageIndex = messageIndex {
                    let location: ChatHistoryLocation = .Navigation(index: MessageHistoryAnchorIndex.message(messageIndex), anchorIndex: MessageHistoryAnchorIndex.message(messageIndex), count: 90, side: scroll.direction == .bottom ? .upper : .lower)
                    guard location != self.locationValue?.content else {
                        return
                    }
                    self.setLocation(location)
                }
            }
            if let tempPinnedMaxId = self.chatInteraction.presentation.tempPinnedMaxId {
                let tableView = self.genericView.history
                let visibleRows = tableView.visibleRows()
                var isTempPinnedVisible = false
                if visibleRows.length > 0 {
                    for i in visibleRows.min ..< visibleRows.max {
                        if let item = tableView.item(at: i) as? ChatHistoryMessageRow, item.messages.contains(where: { $0.id == tempPinnedMaxId }) {
                            isTempPinnedVisible = true
                            break
                        }
                    }
                }
                if !isTempPinnedVisible {
                    self.chatInteraction.update({$0.withUpdatedTempPinnedMaxId(nil)})
                }
            }
        })

        genericView.history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] position in
            guard let `self` = self else {return}
            self.updateInteractiveReading()
        }))

        genericView.history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: true, { [weak self] position in
            guard let `self` = self else {return}
            let tableView = self.genericView.history
            let chatInteraction = self.chatInteraction
            if self.mode.isThreadMode {
                if let pinnedMessageId = chatInteraction.presentation.pinnedMessageId, position.visibleRows.location != NSNotFound {
                    var hidden: Bool = false
                    for row in position.visibleRows.min ..< position.visibleRows.max {
                        if let item = tableView.item(at: row) as? ChatHistoryMessageRow, item.message?.id == pinnedMessageId.others.first {
                            hidden = true
                            break
                        }
                    }
                    chatInteraction.update({$0.withUpdatedHidePinnedMessage(hidden)})
                }
            }
        }))

        heavyScrollWork = { [weak self] position in
                let tableView = self?.genericView.history

                if let strongSelf = self, let tableView = tableView {
            
                if let row = tableView.topVisibleRow, let item = tableView.item(at: row) as? ChatHistoryMessageRow, let id = item.message?.id {
                    strongSelf.historyState = strongSelf.historyState.withRemovingReplies(max: id)
                }
                if !strongSelf.context.window.isKeyWindow {
                    return
                }
                
                var message:Message? = nil
                var partlyVisibleMessage:Message? = nil
                let inputBandHeight = strongSelf.chatInteraction.bottomInset.with { $0 }
                let clipMinY = tableView.clipBounds.minY
                
                var messageIdsWithViewCount: [MessageId] = []
                var messageIdsWithUnseenPersonalMention: [MessageId] = []
                var messageIdsWithUnseenReactionsOrVotes: [MessageId] = []

                var messageIdsWithReactions:[MessageId] = []
                var unsupportedMessagesIds: [MessageId] = []
                var topVisibleMessageRange: ChatTopVisibleMessageRange?
 
                var messageIdsWithUnsupportedMedia: [MessageId] = []
                var messageIdsWithRefreshMedia: [MessageId] = []
                var messageIdsWithRefreshStories: [MessageId] = []
                var messageIdsWithLiveLocation: [MessageId] = []
                var messageIdsWithInactiveExtendedMedia = Set<MessageId>()
                var messageIdsToFactCheck: [MessageId] = []


                var messagesToTranslate: [Message] = []
                var repliesToTranslate: [Message] = []
                var messagesToTranslateTranscribe: [Message] = []

                
                var allVisibleAnchorMessageIds: [(MessageId, Int)] = []

                var visibleMessageInfos: [MessageReadMetricsManager.VisibleMessageInfo] = []

                var readAds:[Data] = []
                
                let nowTimestamp = Int64(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                let tracksDynamicAds = self?.adMessages?.remainingDynamicAdMessageInterval != nil
                let rowCount = tableView.count
                let viewportHeight = tableView.frame.height
                
                tableView.enumerateVisibleItems(with: { item in
                    if let item = item as? ChatHistoryMessageRow {
                        let visibleRect = tableView.visibleRect(of: item)
                        let height = visibleRect.height
                        let rowMessages = item.messages
                        if message == nil, height >= (item.height - 10) {
                            message = item.lastMessage
                        }
                        if partlyVisibleMessage == nil, height > 0, tableView.rectOf(item: item).maxY - clipMinY > inputBandHeight {
                            partlyVisibleMessage = item.lastMessage
                        }

                        if item.view != nil || height > 0 {
                            for msg in rowMessages {
                                if msg.id.namespace == Namespaces.Message.Cloud {
                                    visibleMessageInfos.append(.init(
                                        messageId: msg.id,
                                        itemHeight: item.height,
                                        visibleRect: visibleRect,
                                        viewportHeight: viewportHeight
                                    ))
                                }
                            }
                        }

                        let isLastRow = item.index == rowCount - 1
                        let isFullyVisible = item.height == height
                        for message in rowMessages {
                            let scanned = ChatScrollVisibleScanner.scanVisibleMessage(message, nowTimestamp: nowTimestamp)
                            if scanned.contentRequiredValidation {
                                messageIdsWithUnsupportedMedia.append(message.id)
                            }
                            if scanned.mediaRequiredValidation {
                                messageIdsWithRefreshMedia.append(message.id)
                            }
                            if scanned.storiesRequiredValidation {
                                messageIdsWithRefreshStories.append(message.id)
                            }
                            if scanned.factCheckRequired {
                                messageIdsToFactCheck.append(message.id)
                            }
                            if scanned.hasLiveLocation {
                                messageIdsWithLiveLocation.append(message.id)
                            }
                            if scanned.hasInactiveExtendedMedia {
                                messageIdsWithInactiveExtendedMedia.insert(message.id)
                            }
                            if scanned.hasUnseenPersonalMention {
                                messageIdsWithUnseenPersonalMention.append(message.id)
                            }
                            for _ in 0 ..< scanned.unseenReactionOrVoteCount {
                                messageIdsWithUnseenReactionsOrVotes.append(message.id)
                            }
                            
                            let lowerBound = topVisibleMessageRange?.lowerBound ?? message.id
                            topVisibleMessageRange = ChatTopVisibleMessageRange(lowerBound: lowerBound, upperBound: message.id, isLast: isLastRow)
                            
                            if message.id.namespace == Namespaces.Message.Cloud, tracksDynamicAds {
                                allVisibleAnchorMessageIds.append((message.id, item.index))
                            }
                            
                            if isFullyVisible, let id = scanned.adOpaqueId {
                                readAds.append(id)
                            }
                        }
                        
                        if let msg = message, let currentMsg = rowMessages.last, msg.id < currentMsg.id,
                           msg.id.namespace == Namespaces.Message.Local, currentMsg.id.namespace == Namespaces.Message.Local {
                            message = currentMsg
                        }
                    }
                    return true
                })
                
                
                let state = strongSelf.uiState.with { $0 }
                
                tableView.enumerateVisibleItems(inset: viewportHeight, with: { item in
                    if let item = item as? ChatHistoryMessageRow {
                        for message in item.messages {
                            let scanned = ChatScrollVisibleScanner.scanBufferedMessage(message)
                            if scanned.hasViewCount {
                                messageIdsWithViewCount.append(message.id)
                            }
                            if scanned.isUnsupportedMedia {
                                unsupportedMessagesIds.append(message.id)
                            }
                            if message.id.peerId.namespace == Namespaces.Peer.CloudChannel || message.id.peerId.namespace == Namespaces.Peer.CloudGroup {
                                messageIdsWithReactions.append(message.id)
                            }
                            if message.id.namespace == Namespaces.Message.Cloud {
                                if !message.text.isEmpty || scanned.hasPollMedia || scanned.hasRichText {
                                    messagesToTranslate.append(message)
                                }
                                if scanned.hasVoiceOrInstantVideo, case .revealed(true) = state.transribe[message.id] {
                                    messagesToTranslateTranscribe.append(message)
                                }
                                if let replyMessageId = scanned.replyMessageId,
                                   let replyMessage = message.associatedMessages[replyMessageId], !replyMessage.text.isEmpty {
                                    repliesToTranslate.append(replyMessage)
                                }
                            }
                        }
                    }
                    return true
                })

                
                if topVisibleMessageRange != nil {
                    strongSelf.topVisibleMessageRange.set(topVisibleMessageRange)
                }

                for data in readAds {
                    strongSelf.adMessages?.markAsSeen(opaqueId: data)
                }
                                
                func process(_ ids: [MessageId], with manager: ChatMessageThrottledProcessingManager) {
                    if !ids.isEmpty {
                        manager.add(ids)
                    }
                }
                process(messageIdsWithViewCount, with: strongSelf.messageProcessingManager)
                process(messageIdsWithLiveLocation, with: strongSelf.seenLiveLocationProcessingManager)
                process(messageIdsWithUnsupportedMedia, with: strongSelf.unsupportedMessageProcessingManager)
                process(messageIdsWithRefreshMedia, with: strongSelf.refreshMediaProcessingManager)
                process(messageIdsWithRefreshStories, with: strongSelf.refreshStoriesProcessingManager)
                process(messageIdsToFactCheck, with: strongSelf.factCheckProcessingManager)
                if !messageIdsWithInactiveExtendedMedia.isEmpty {
                    strongSelf.extendedMediaProcessingManager.update(messageIdsWithInactiveExtendedMedia)
                }
                process(messageIdsWithUnseenPersonalMention, with: strongSelf.messageMentionProcessingManager)
                process(messageIdsWithUnseenReactionsOrVotes, with: strongSelf.messageReactionsMentionProcessingManager)
                process(unsupportedMessagesIds, with: strongSelf.unsupportedMessageProcessingManager)
                process(messageIdsWithReactions, with: strongSelf.reactionsMessageProcessingManager)
                
                if let message = message ?? partlyVisibleMessage {
                    strongSelf.updateMaxVisibleReadIncomingMessageIndex(MessageIndex(message))
                }
                
                if let pinned = strongSelf.chatInteraction.presentation.pinnedMessageId, let message = pinned.message, !message.text.isEmpty {
                    messagesToTranslate.append(message)
                }
                
                if !messagesToTranslate.isEmpty || !repliesToTranslate.isEmpty {
                    strongSelf.liveTranslate?.translate(messagesToTranslate, replies: repliesToTranslate)
                }
                if !messagesToTranslateTranscribe.isEmpty {
                    strongSelf.liveTranslate?.translateTranscription(messagesToTranslateTranscribe.sorted(by: { $0.id < $1.id}))
                }
                
                if !allVisibleAnchorMessageIds.isEmpty {
                    self?.adMessages?.update(items: allVisibleAnchorMessageIds, tableView: tableView, position: position)
                }

                strongSelf.readMetricsManager?.surface = strongSelf.feedEventSurface
                strongSelf.readMetricsManager?.updateVisibleMessages(visibleMessageInfos)
                strongSelf.readMetricsManager?.recordUserActivity()

                }
            }
    }
}

enum ChatScrollVisibleScanner {
    struct VisibleMessageScan {
        var contentRequiredValidation = false
        var mediaRequiredValidation = false
        var storiesRequiredValidation = false
        var factCheckRequired = false
        var hasLiveLocation = false
        var hasInactiveExtendedMedia = false
        var hasUnseenPersonalMention = false
        var unseenReactionOrVoteCount = 0
        var adOpaqueId: Data?
    }

    struct BufferedMessageScan {
        var hasViewCount = false
        var isUnsupportedMedia = false
        var hasPollMedia = false
        var hasRichText = false
        var hasVoiceOrInstantVideo = false
        var replyMessageId: MessageId?
    }

    static func scanVisibleMessage(_ message: Message, nowTimestamp: Int64) -> VisibleMessageScan {
        var result = VisibleMessageScan()
        var hasUnconsumedMention = false
        var hasUnconsumedContent = false
        var hasUnseenReactions = false

        for attribute in message.attributes {
            if attribute is ContentRequiresValidationMessageAttribute {
                result.contentRequiredValidation = true
            } else if attribute is ReplyStoryAttribute {
                result.storiesRequiredValidation = true
            } else if let factCheck = attribute as? FactCheckMessageAttribute {
                if case .Pending = factCheck.content {
                    result.factCheckRequired = true
                }
            } else if let consumable = attribute as? ConsumableContentMessageAttribute {
                if !consumable.consumed {
                    hasUnconsumedContent = true
                }
            } else if let mention = attribute as? ConsumablePersonalMentionMessageAttribute {
                if !mention.consumed && !mention.pending {
                    hasUnconsumedMention = true
                }
            } else if let reactions = attribute as? ReactionsMessageAttribute {
                if reactions.hasUnseen == true {
                    hasUnseenReactions = true
                }
            } else if result.adOpaqueId == nil, let ad = attribute as? AdMessageAttribute {
                result.adOpaqueId = ad.opaqueId
            }
        }

        if hasUnconsumedMention && !hasUnconsumedContent {
            result.hasUnseenPersonalMention = true
        }
        if hasUnseenReactions {
            result.unseenReactionOrVoteCount += 1
        }

        if !message.media.isEmpty {
            let isIncoming = message.flags.contains(.Incoming)
            let isSecretChat = message.id.peerId.namespace == Namespaces.Peer.SecretChat
            for (index, media) in message.media.enumerated() {
                if media is TelegramMediaUnsupported {
                    result.contentRequiredValidation = true
                } else if isIncoming, let map = media as? TelegramMediaMap, let liveBroadcastingTimeout = map.liveBroadcastingTimeout {
                    if Int64(message.timestamp) + Int64(liveBroadcastingTimeout) > nowTimestamp {
                        result.hasLiveLocation = true
                    }
                } else if let telegramFile = media as? TelegramMediaFile {
                    if isSecretChat,
                       telegramFile.isAnimatedSticker,
                       telegramFile.fileId.namespace == Namespaces.Media.CloudFile,
                       let size = telegramFile.size, size > 0 && size <= 128 * 1024 {
                        let isValidated = telegramFile.attributes.contains {
                            if case .hintIsValidated = $0 { true } else { false }
                        }
                        if !isValidated {
                            result.mediaRequiredValidation = true
                        }
                    }
                } else if let invoice = media as? TelegramMediaInvoice, let extendedMedia = invoice.extendedMedia, case .preview = extendedMedia {
                    result.hasInactiveExtendedMedia = true
                    if invoice.version != TelegramMediaInvoice.lastVersion {
                        result.contentRequiredValidation = true
                    }
                } else if let paidContent = media as? TelegramMediaPaidContent, let extendedMedia = paidContent.extendedMedia.first, case .preview = extendedMedia {
                    result.hasInactiveExtendedMedia = true
                } else if media is TelegramMediaStory {
                    result.storiesRequiredValidation = true
                } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, content.story != nil {
                    result.storiesRequiredValidation = true
                } else if index == 0, let poll = media as? TelegramMediaPoll, poll.results.hasUnseenVotes == true {
                    result.unseenReactionOrVoteCount += 1
                }
            }
        }

        return result
    }

    static func scanBufferedMessage(_ message: Message) -> BufferedMessageScan {
        var result = BufferedMessageScan()
        for attribute in message.attributes {
            if attribute is ViewCountMessageAttribute {
                result.hasViewCount = true
            } else if attribute is RichTextMessageAttribute {
                result.hasRichText = true
            } else if result.replyMessageId == nil, let reply = attribute as? ReplyMessageAttribute {
                result.replyMessageId = reply.messageId
            }
        }
        result.isUnsupportedMedia = message.anyMedia is TelegramMediaUnsupported
        if let firstMedia = message.media.first {
            if firstMedia is TelegramMediaPoll {
                result.hasPollMedia = true
            } else if let file = firstMedia as? TelegramMediaFile, file.isVoice || file.isInstantVideo {
                result.hasVoiceOrInstantVideo = true
            }
        }
        return result
    }
}
