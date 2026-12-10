import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
import TelegramContext
import TelegramTheme

extension ChatController {
    static func historyAdditionalData(_ peerId: PeerId, location: ChatLocation, mode: ChatMode) -> [AdditionalMessageHistoryViewData] {
        var data: [AdditionalMessageHistoryViewData] = [
            .cachedPeerData(peerId),
            .peerNotificationSettings(peerId),
            .preferencesEntry(PreferencesKeys.limitsConfiguration),
            .preferencesEntry(ApplicationSpecificPreferencesKeys.autoplayMedia),
            .preferencesEntry(ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings)
        ]
        switch peerId.namespace {
        case Namespaces.Peer.CloudChannel:
            data.append(.cacheEntry(cachedChannelAdminRanksEntryId(peerId: peerId)))
            data.append(.peer(peerId))
        case Namespaces.Peer.CloudUser, Namespaces.Peer.SecretChat:
            data.append(.peerIsContact(peerId))
        default:
            break
        }
        switch location {
        case let .thread(thread):
            if mode.isThreadMode {
                data.append(.message(thread.effectiveTopId))
            }
        case .peer:
            data.append(.cachedPeerDataMessages(peerId))
        }
        return data
    }

    public func preloadOpeningComments() -> Signal<Bool, NoError>? {
        let location = chatLocation
        guard hiddenChatsAllowCommentsPreload(location), case let .thread(thread) = location,
              case .automatic = thread.initialAnchor, openingFocusTarget == nil else { return nil }
        let context = self.context
        let locationInput = context.chatLocationInput(for: location, contextHolder: chatLocationContextHolder)
        let history = Promise<InitialThreadView>()
        let updates = context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(
            locationInput, count: Self.initialHistoryCount, tag: nil, orderStatistics: [],
            additionalData: Self.historyAdditionalData(location.peerId, location: location, mode: mode)
        ) |> deliverOn(queue)
        history.set(updates)
        _ = commentsOpeningView.swap(history)
        return chatHistoryViewForLocation(
            .Initial(count: Self.initialHistoryCount, scrollPosition: nil), context: context, chatLocation: location,
            fixedCombinedReadStates: { nil }, tag: nil, mode: mode, chatLocationContextHolder: chatLocationContextHolder,
            chatLocationInput: locationInput, initialThreadView: history.get()
        )
        |> filter {
            if case .HistoryView = $0 { return true }
            return false
        }
        |> take(1)
        |> map { _ in true }
        |> runOn(queue)
    }

    func subscribeForNewTopicEvents(peerId: PeerId?) {
        if subscribedToPeerId != peerId {
            if let peerId {
                self.newTopicEventsDisposable.set((self.context.account.pendingMessageManager.newTopicEvents(peerId: peerId)
                |> mapToSignal { event -> Signal<Int64, NoError> in
                    if case let .didMove(fromThreadId, toThreadId) = event {
                        if fromThreadId == EngineMessage.newTopicThreadId {
                            return .single(toThreadId)
                        }
                    }
                    return .never()
                }
                |> deliverOnMainQueue).startStrict(next: { [weak self] threadId in
                    guard let self else {
                        return
                    }
                    self.carryComposerOnThreadSwitch = true
                    self.chatInteraction.updateChatLocationThread(threadId)
                }))
            } else {
                self.newTopicEventsDisposable.set(nil)
            }
        }
        self.subscribedToPeerId = peerId
    }

    func setImageDecodeVisible(_ visible: Bool) {
        imageDecodeVisible = visible
        imageDecodeVisibilityObservers.forEach { NotificationCenter.default.removeObserver($0) }
        imageDecodeVisibilityObservers.removeAll()
        if visible, let window = self.window {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
                imageDecodeVisibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.updateImageDecodeVisibility()
                })
            }
            imageDecodeVisibilityObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.setImageDecodeVisible(false)
            })
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                imageDecodeVisibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.updateImageDecodeVisibility()
                })
            }
        }
        updateImageDecodeVisibility()
    }

    func anchorMessageInCurrentHistoryView() -> Message? {
        
        let historyView = self.previousView.with { $0 }
        if let historyView = historyView {
            let visibleRange = self.genericView.history.visibleRows()
            var index = 0
            for entry in historyView.filteredEntries.reversed() {
                if index >= visibleRange.min && index <= visibleRange.max {
                    if case let .MessageEntry(message, _, _, _, _, _, _) = entry.entry {
                        return message
                    }
                }
                index += 1
            }
            
            for entry in historyView.filteredEntries {
                if let message = entry.appearance.entry.message {
                    return message
                }
            }
        }
        return nil
    }

    func isSearchAvailable(_ presentation: ChatPresentationInterfaceState) -> Bool {
        if presentation.reportMode != nil {
            return false
        }
        if chatInteraction.mode == .preview {
            return false
        }
        if presentation.chatMode.customChatContents != nil {
            return false
        }
        if let user = presentation.mainPeer as? TelegramUser,
           user.botInfo?.flags.contains(.hasForum) == true {
            return ChatBotForumControls.navigationAction(
                hasForum: true,
                isPreview: chatInteraction.mode == .preview,
                isPinned: chatInteraction.mode == .pinned,
                historyCount: presentation.historyCount,
                threadId: presentation.chatLocation.threadId
            ) == .search
        }
        var isEmpty: Bool = genericView.history.isEmpty
        if chatInteraction.mode.isThreadMode {
            isEmpty = genericView.history.count == (theme.bubbled ? 4 : 3)
        }
        if chatInteraction.mode == .scheduled || isEmpty {
            return false
        } else {
            return true
        }
    }

    func immediateScrollState() -> ChatInterfaceHistoryScrollState? {
        
        var message:Message?
        var index:Int?
        self.genericView.history.enumerateVisibleItems(reversed: true, with: { item -> Bool in
            
            if let item = item as? ChatHistoryMessageRow {
                message = item.message
                index = item.index
            }
            return message == nil
        })
        
        if let visibleIndex = index, let message = message {
            let rect = genericView.history.rectOf(index: visibleIndex)
            let top = genericView.history.documentOffset.y + genericView.history.frame.height
            if genericView.history.frame.height >= genericView.history.documentOffset.y && historyState.isDownOfHistory {
                return nil
            } else {
                let relativeOffset: CGFloat = top - rect.maxY
                return ChatInterfaceHistoryScrollState(messageIndex: MessageIndex(message), relativeOffset: Double(relativeOffset))
            }
        }
        
        return nil
    }

    public func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        return previousView.with { view in
            if let view = view, let stableId = stableId.base as? ChatHistoryEntryId {
                switch stableId {
                case let .message(message):
                    for entry in view.filteredEntries {
                        s: switch entry.entry {
                        case let .groupedPhotos(entries, _):
                            for groupedEntry in entries {
                                if message.id == groupedEntry.message?.id {
                                    return entry.stableId
                                }
                            }
                        default:
                            break s
                        }
                    }
                case let .mediaId(_, message):
                    return ChatHistoryEntryId.message(message)
                default:
                    break
                }
            }
            return nil
        }
    }
}
