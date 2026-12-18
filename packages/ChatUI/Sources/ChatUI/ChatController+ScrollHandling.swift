import Cocoa
import TGUIKit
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
                    } else {
                        if view.earlierId != nil, self.chatInteraction.hiddenChatsFloor == nil {
                            for i in stride(from: visible.max - 1, to: -1, by: -1) {
                                if let item = self.genericView.history.item(at: i) as? ChatHistoryMessageRow, !item.ignoreAtInitialization {
                                    messageIndex = item.entry.index
                                    break
                                }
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
                        if let item = tableView.item(at: row) as? ChatHistoryMessageRow {
                            if item.message?.id == pinnedMessageId.others.first {
                                hidden = true
                                break
                            }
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

                let refreshPending = strongSelf.unreadReactionRefresh.pending
                var reactionCandidates = Set<MessageId>()
                var hasVisibleUnseenReaction = false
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
                
                tableView.enumerateVisibleItems(with: { item in
                    if let item = item as? ChatHistoryMessageRow {
                        let visibleRect = tableView.visibleRect(of: item)
                        let height = visibleRect.height
                        if message == nil, height >= (item.height - 10) {
                            message = item.lastMessage
                        }
                        if partlyVisibleMessage == nil, height > 0, tableView.rectOf(item: item).maxY - clipMinY > inputBandHeight {
                            partlyVisibleMessage = item.lastMessage
                        }

                        if item.view != nil || height > 0 {
                            for msg in item.messages {
                                if msg.id.namespace == Namespaces.Message.Cloud {
                                    visibleMessageInfos.append(.init(
                                        messageId: msg.id,
                                        itemHeight: item.height,
                                        visibleRect: visibleRect,
                                        viewportHeight: tableView.frame.height
                                    ))
                                }
                            }
                        }

                        for message in item.messages {
                            var hasUncocumedMention: Bool = false
                            var hasUncosumedContent: Bool = false
                            
                            var contentRequiredValidation = false
                            var mediaRequiredValidation = false
                            var storiesRequiredValidation = false
                            var factCheckRequired = false
                            
                            for attribute in message.attributes {
                                if let _ = attribute as? ContentRequiresValidationMessageAttribute {
                                    contentRequiredValidation = true
                                }  else if let _ = attribute as? ReplyStoryAttribute {
                                    storiesRequiredValidation = true
                                } else if let attribute = attribute as? FactCheckMessageAttribute, case .Pending = attribute.content {
                                    factCheckRequired = true
                                }
                            }
                            
                            for media in message.media {
                                if let _ = media as? TelegramMediaUnsupported {
                                    contentRequiredValidation = true
                                } else if message.flags.contains(.Incoming), let media = media as? TelegramMediaMap, let liveBroadcastingTimeout = media.liveBroadcastingTimeout {
                                    let timestamp = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                                    if Int(message.timestamp) + Int(liveBroadcastingTimeout) > Int(timestamp) {
                                        messageIdsWithLiveLocation.append(message.id)
                                    }
                                } else if let telegramFile = media as? TelegramMediaFile {
                                    if telegramFile.isAnimatedSticker, (message.id.peerId.namespace == Namespaces.Peer.SecretChat || !telegramFile.previewRepresentations.isEmpty), let size = telegramFile.size, size > 0 && size <= 128 * 1024 {
                                        if message.id.peerId.namespace == Namespaces.Peer.SecretChat {
                                            if telegramFile.fileId.namespace == Namespaces.Media.CloudFile {
                                                var isValidated = false
                                                attributes: for attribute in telegramFile.attributes {
                                                    if case .hintIsValidated = attribute {
                                                        isValidated = true
                                                        break attributes
                                                    }
                                                }
                                                
                                                if !isValidated {
                                                    mediaRequiredValidation = true
                                                }
                                            }
                                        }
                                    }
                                } else if let invoice = media as? TelegramMediaInvoice, let extendedMedia = invoice.extendedMedia, case .preview = extendedMedia {
                                    messageIdsWithInactiveExtendedMedia.insert(message.id)
                                    if invoice.version != TelegramMediaInvoice.lastVersion {
                                        contentRequiredValidation = true
                                    }
                                } else if let paidContent = media as? TelegramMediaPaidContent, let extendedMedia = paidContent.extendedMedia.first, case .preview = extendedMedia {
                                    messageIdsWithInactiveExtendedMedia.insert(message.id)
                                } else if let _ = media as? TelegramMediaStory {
                                    storiesRequiredValidation = true
                                } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let _ = content.story {
                                    storiesRequiredValidation = true
                                }
                            }

                            if contentRequiredValidation {
                                messageIdsWithUnsupportedMedia.append(message.id)
                            }
                            if mediaRequiredValidation {
                                messageIdsWithRefreshMedia.append(message.id)
                            }
                            if storiesRequiredValidation {
                                messageIdsWithRefreshStories.append(message.id)
                            }
                            if factCheckRequired {
                                messageIdsToFactCheck.append(message.id)
                            }
                            
                            for attribute in message.attributes {
                                if let attribute = attribute as? ConsumableContentMessageAttribute, !attribute.consumed {
                                    hasUncosumedContent = true
                                }
                                if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed, !attribute.pending {
                                    hasUncocumedMention = true
                                }
                            }
                            if hasUncocumedMention && !hasUncosumedContent {
                                messageIdsWithUnseenPersonalMention.append(message.id)
                            }
                            if message.attributes.contains(where: { ($0 as? ReactionsMessageAttribute)?.hasUnseen == true }) {
                                messageIdsWithUnseenReactionsOrVotes.append(message.id)
                                if height > 0 { hasVisibleUnseenReaction = true }
                            } else if refreshPending, height > 0, message.id.namespace == Namespaces.Message.Cloud, !message.flags.contains(.Incoming) {
                                reactionCandidates.insert(message.id)
                            }
                            if let poll = message.media.first as? TelegramMediaPoll, poll.results.hasUnseenVotes == true {
                                messageIdsWithUnseenReactionsOrVotes.append(message.id)
                            }
                            
                            if let topVisibleMessageRangeValue = topVisibleMessageRange {
                                topVisibleMessageRange = ChatTopVisibleMessageRange(lowerBound: topVisibleMessageRangeValue.lowerBound, upperBound: message.id, isLast: item.index == tableView.count - 1)
                            } else {
                                topVisibleMessageRange = ChatTopVisibleMessageRange(lowerBound: message.id, upperBound: message.id, isLast: item.index == tableView.count - 1)
                            }
                            
                            if message.id.namespace == Namespaces.Message.Cloud, self?.adMessages?.remainingDynamicAdMessageInterval != nil {
                                allVisibleAnchorMessageIds.append((message.id, item.index))
                            }
                            
                            if let id = message.adAttribute?.opaqueId {
                                if item.height == tableView.visibleHeight(of: item) {
                                    readAds.append(id)
                                }
                            }
                            
                        }
                        
                        if let msg = message, let currentMsg = item.messages.last {
                            if msg.id.namespace == Namespaces.Message.Local && currentMsg.id.namespace == Namespaces.Message.Local {
                                if msg.id < currentMsg.id {
                                    message = currentMsg
                                }
                            }
                        }
                    }
                    return true
                })
                
                
                let state = strongSelf.uiState.with { $0 }
                
                tableView.enumerateVisibleItems(inset: tableView.frame.height, with: { item in
                    if let item = item as? ChatHistoryMessageRow {
                        for message in item.messages {
                            inner: for attribute in message.attributes {
                                if attribute is ViewCountMessageAttribute {
                                    messageIdsWithViewCount.append(message.id)
                                    break inner
                                }
                            }
                            if message.anyMedia is TelegramMediaUnsupported {
                                unsupportedMessagesIds.append(message.id)
                            }
                            if message.id.peerId.namespace == Namespaces.Peer.CloudChannel || message.id.peerId.namespace == Namespaces.Peer.CloudGroup {
                                messageIdsWithReactions.append(message.id)
                            }
                            if message.id.namespace == Namespaces.Message.Cloud {
                                if !message.text.isEmpty {
                                    messagesToTranslate.append(message)
                                } else if let _ = message.media.first as? TelegramMediaPoll {
                                    messagesToTranslate.append(message)
                                } else if message.attributes.contains(where: { $0 is RichTextMessageAttribute }) {
                                    messagesToTranslate.append(message)
                                }
                                if let media = message.media.first as? TelegramMediaFile, media.isVoice || media.isInstantVideo {
                                    if case .revealed(true) = state.transribe[message.id] {
                                        messagesToTranslateTranscribe.append(message)
                                    }
                                }
                                if let reply = message.replyAttribute, let replyMessage = message.associatedMessages[reply.messageId] {
                                    if !replyMessage.text.isEmpty {
                                        repliesToTranslate.append(replyMessage)
                                    }
                                }
                            }
                        }
                    }
                    return true
                })

                
                if topVisibleMessageRange != nil {
                    strongSelf.topVisibleMessageRange.set(topVisibleMessageRange)
                }

                if !readAds.isEmpty {
                    for data in readAds {
                        strongSelf.adMessages?.markAsSeen(opaqueId: data)
                    }
                }
                                
                if !messageIdsWithViewCount.isEmpty {
                    strongSelf.messageProcessingManager.add(messageIdsWithViewCount)
                }
                if !messageIdsWithLiveLocation.isEmpty {
                    strongSelf.seenLiveLocationProcessingManager.add(messageIdsWithLiveLocation)
                }
                if !messageIdsWithUnsupportedMedia.isEmpty {
                    strongSelf.unsupportedMessageProcessingManager.add(messageIdsWithUnsupportedMedia)
                }
                if !messageIdsWithRefreshMedia.isEmpty {
                    strongSelf.refreshMediaProcessingManager.add(messageIdsWithRefreshMedia)
                }
                if !messageIdsWithRefreshStories.isEmpty {
                    strongSelf.refreshStoriesProcessingManager.add(messageIdsWithRefreshStories)
                }
                if !messageIdsToFactCheck.isEmpty {
                    strongSelf.factCheckProcessingManager.add(messageIdsToFactCheck)
                }
                if !messageIdsWithInactiveExtendedMedia.isEmpty {
                    strongSelf.extendedMediaProcessingManager.update(messageIdsWithInactiveExtendedMedia)
                }

                if !messageIdsWithUnseenPersonalMention.isEmpty {
                    strongSelf.messageMentionProcessingManager.add(messageIdsWithUnseenPersonalMention)
                }
                if !messageIdsWithUnseenReactionsOrVotes.isEmpty {
                    strongSelf.messageReactionsMentionProcessingManager.add(messageIdsWithUnseenReactionsOrVotes)
                }
                if !unsupportedMessagesIds.isEmpty {
                    strongSelf.unsupportedMessageProcessingManager.add(unsupportedMessagesIds)
                }
                
                if refreshPending, strongSelf.unreadReactionRefresh.consume(
                    threadId: strongSelf.chatLocation.threadId,
                    canRead: strongSelf.canProcessVisibleMessageReads,
                    hasCandidates: !reactionCandidates.isEmpty,
                    hasVisibleUnseen: hasVisibleUnseenReaction
                ) {
                    strongSelf.context.account.viewTracker.updateReactionsForMessageIds(messageIds: reactionCandidates, force: true)
                }
                if !messageIdsWithReactions.isEmpty {
                    strongSelf.reactionsMessageProcessingManager.add(messageIdsWithReactions)
                }
                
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
