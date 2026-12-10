import Cocoa
import ChatPermissions
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import FoundationUtils
import ChatHistoryModel
import ChatModeTypes
import TelegramContext
import TelegramUtils
import HiddenChats

struct ChatControllerPinnedAndInitialData {
    let chatLocationValue: Signal<ChatLocation, NoError>
    let topPinnedMessage: Signal<ChatPinnedMessage?, NoError>
    let initialData: Signal<Void, NoError>
}

extension ChatController {
    func startPinnedAndInitialData(chatLocation: @escaping () -> ChatLocation) -> ChatControllerPinnedAndInitialData {
        let context = self.context
        let mode = self.mode
        let peerId: PeerId = self.chatInteraction.peerId
        let chatLocationContextHolder = self.chatLocationContextHolder
        let chatLocationValue = self.chatLocationValue |> distinctUntilChanged
        let topVisibleMessageRange = self.topVisibleMessageRange.get()
        let dismissedPinnedIds = self.dismissedPinnedIds.get()
        let ready = self.ready.get()

        let getPinned:()-> Signal<ChatPinnedMessage?, NoError> = {

            let replyHistoryFirst: Signal<(ChatHistoryViewUpdate, ChatLocation), NoError> = chatLocationValue |> mapToSignal { chatLocation in
                return preloadedChatHistoryViewForLocation(.Initial(count: 6, scrollPosition: nil), context: context, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, tag: .tag(.pinned), additionalData: []) |> map { ($0, chatLocation) }
            }

            let ready = ready |> filter { $0 } |> take(1)

            let replyHistory: Signal<(ChatHistoryViewUpdate, ChatLocation), NoError> = chatLocationValue |> mapToSignal { chatLocation in
                return preloadedChatHistoryViewForLocation(.Initial(count: 100, scrollPosition: nil), context: context, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, tag: .tag(.pinned), additionalData: []) |> map { ($0, chatLocation) }
            }

            return combineLatest(queue: prepareQueue, replyHistoryFirst |> then(ready |> mapToSignal { _ in
                return  replyHistory
            }), topVisibleMessageRange, dismissedPinnedIds)
                |> map { update, topVisibleMessageRange, dismissed -> ChatPinnedMessage? in
                    let chatLocation = update.1
                    var message: ChatPinnedMessage?
                    switch update.0 {
                    case .Loading:
                        break
                    case let .HistoryView(view, _, _, _):
                        let isInLocation: (Message) -> Bool = { message in
                            return chatLocation.threadId == nil || chatLocation.threadId == message.threadId || message.threadId == context.peerId.toInt64()
                        }
                        let lastIndexInLocation = view.entries.lastIndex(where: { isInLocation($0.message) })
                        for i in 0 ..< view.entries.count {
                            let entry = view.entries[i]
                            var matches = false
                            if let topVisibleMessageRange = topVisibleMessageRange {
                                if entry.message.id <= topVisibleMessageRange.lowerBound {
                                    matches = !dismissed.ids.contains(entry.message.id)
                                }
                            }
                            if let tempMaxId = dismissed.tempMaxId {
                                var effectiveMatches = matches && entry.message.id < tempMaxId

                                if matches, message == nil, i == lastIndexInLocation {
                                    effectiveMatches = true
                                }
                                matches = effectiveMatches
                            }
                            if i == lastIndexInLocation, message == nil {
                                matches = true
                            }
                            if matches, isInLocation(entry.message) {
                                message = ChatPinnedMessage(messageId: entry.message.id, message: entry.message, others: view.entries.map { $0.message.id }, isLatest: i == view.entries.count - 1, index: view.entries.count - 1 - i, totalCount: view.entries.count)
                            }
                        }
                        break
                    }
                    return message
                }
                |> distinctUntilChanged
        }

        var topPinnedMessage: Signal<ChatPinnedMessage?, NoError>
        switch mode {
        case .history:
            topPinnedMessage = getPinned()
        case .pinned:
            let replyHistory: Signal<ChatHistoryViewUpdate, NoError> = (chatLocationValue |> mapToSignal { chatLocation in
                    return chatHistoryViewForLocation(.Initial(count: 90, scrollPosition: nil), context: context, chatLocation: chatLocation, fixedCombinedReadStates: nil, tag: .tag(.pinned), additionalData: [], chatLocationContextHolder: chatLocationContextHolder)
                }
                |> castError(Bool.self)
                |> mapToSignal { update -> Signal<ChatHistoryViewUpdate, Bool> in
                    switch update {
                    case let .Loading(_, type):
                        if case .Generic(.FillHole) = type {
                            return .fail(true)
                        }
                    case let .HistoryView(_, type, _, _):
                        if case .Generic(.FillHole) = type {
                            return .fail(true)
                        }
                    }
                    return .single(update)
                })
                |> restartIfError

            topPinnedMessage = replyHistory
                |> map { update -> ChatPinnedMessage? in
                    switch update {
                    case .Loading:
                        break
                    case let .HistoryView(view, _, _, _):
                        if let first = view.entries.first {
                            return ChatPinnedMessage(messageId: first.message.id, message: first.message, others: view.entries.map { $0.message.id }, isLatest: true, index: 0, totalCount: view.entries.count)
                        }
                    }
                    return nil
                }
                |> distinctUntilChanged
        case .thread:
            if mode.isThreadMode, case let .thread(data) = chatLocation() {
                topPinnedMessage = context.account.postbox.messageView(data.effectiveTopId) |> map { view in
                    if let message = view.message {
                        return ChatPinnedMessage(messageId: message.id, message: message, others: [message.id], isLatest: true, index: 0, totalCount: 1)
                    } else {
                        return nil
                    }
                }
            } else {
                topPinnedMessage = getPinned()
            }

        default:
            if let contents = mode.customChatContents {
                topPinnedMessage = combineLatest(contents.pinnedMessages, customPinnedIndex.get()) |> map { messages, index -> ChatPinnedMessage? in
                    guard !messages.isEmpty else {
                        return nil
                    }
                    let position = messages.count - 1 - index % messages.count
                    let message = messages[position]
                    return ChatPinnedMessage(messageId: message.id, message: message, others: messages.map { $0.id }, isLatest: position == messages.count - 1, index: messages.count - 1 - position, totalCount: messages.count)
                }
            } else {
                topPinnedMessage = .single(nil)
            }
        }
        if let floor = self.chatInteraction.hiddenChatsFloor {
            let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
            topPinnedMessage = topPinnedMessage |> map { pinned in
                guard let pinned = pinned, let message = pinned.message, hiddenChatsContext.isVisibleWithoutHistory(message, floor: floor) else {
                    return nil
                }
                return pinned
            }
        }

        let initialData = initialDataHandler.get() |> take(1) |> beforeNext { [weak self] (combinedInitialData) in

            guard let `self` = self else {
                return
            }
            guard let initialData = combinedInitialData.initialData else {
                self.genericView.inputView.updateInterface(with: self.chatInteraction)
                self.chatInteraction.loadPersistentRichTextDraft()
                return
            }

            let opaqueState = self.chatInteraction.hiddenChatsFloor == nil ? initialData.storedInterfaceState.flatMap(_internal_decodeStoredChatInterfaceState) : nil

            let interfaceState = ChatInterfaceState.parse(opaqueState, peerId: self.chatLocation.peerId, threadId: self.chatLocation.threadId, context: context)

            self.chatInteraction.update(animated:false, { present in
                var present = present
                present = present.updatedInterfaceState({ value in
                    return mode.customChatContents is ChatCustomComposer ? value : interfaceState ?? value
                }).withUpdatedContentSettings(context.contentSettings)

                switch mode {
                case .history, .thread, .preview:
                    let isLiveCall: Bool
                    if let peer = present.peer {
                        isLiveCall = peer.isGigagroup || peer.isChannel
                    } else {
                        isLiveCall = false
                    }
                    if peerId.namespace == Namespaces.Peer.SecretChat {

                    } else if let cachedData = combinedInitialData.cachedData as? CachedChannelData {
                        present = present.withUpdatedMessageSecretTimeout(cachedData.autoremoveTimeout)
                            .withUpdatedAllowedReactions(cachedData.reactionSettings.knownValue?.allowedReactions)
                    } else if let cachedData = combinedInitialData.cachedData as? CachedGroupData {
                        present = present.withUpdatedMessageSecretTimeout(cachedData.autoremoveTimeout)
                            .withUpdatedAllowedReactions(cachedData.reactionSettings.knownValue?.allowedReactions)
                    } else if let cachedData = combinedInitialData.cachedData as? CachedUserData {
                        present = present.withUpdatedMessageSecretTimeout(self.chatInteraction.hiddenChatsFloor != nil ? .known(nil) : cachedData.autoremoveTimeout)
                    }

                    if let cachedData = combinedInitialData.cachedData as? CachedGroupData {
                        present = present.updatedGroupCall({ currentValue in
                            if let call = cachedData.activeCall {
                                return ChatActiveGroupCallInfo(activeCall: call, data: currentValue?.data, callJoinPeerId: cachedData.callJoinPeerId, joinHash: currentValue?.joinHash, isLive: isLiveCall)
                            } else {
                                return nil
                            }
                        }).withUpdatedInviteRequestsPending(cachedData.inviteRequestsPending)
                    }
                    if let cachedData = combinedInitialData.cachedData as? CachedUserData {
                        present = present
                            .withUpdatedBlocked(cachedData.isBlocked)
                            .withUpdatedCanPinMessage(cachedData.canPinMessages || context.peerId == peerId)
                            .updateBotMenu { current in
                                if let botInfo = cachedData.botInfo {
                                    var current = current ?? .init(commands: [], revealed: false, menuButton: botInfo.menuButton)
                                    current.commands = botInfo.commands
                                    current.menuButton = botInfo.menuButton
                                    return current
                                }
                                return nil
                            }
                    } else if let cachedData = combinedInitialData.cachedData as? CachedChannelData {
                        present = present
                            .withUpdatedIsNotAccessible(cachedData.isNotAccessible)
                            .withUpdatedInviteRequestsPending(cachedData.inviteRequestsPending)
                            .withUpdatedCurrentSendAsPeerId(cachedData.sendAsPeerId)
                            .updatedGroupCall({ currentValue in
                                if let call = cachedData.activeCall {
                                    return ChatActiveGroupCallInfo(activeCall: call, data: currentValue?.data, callJoinPeerId: cachedData.callJoinPeerId, joinHash: currentValue?.joinHash, isLive: isLiveCall)
                                } else {
                                    return nil
                                }
                            })
                        if let peer = present.peer as? TelegramChannel {
                            switch peer.info {
                            case let .group(info):
                                if info.flags.contains(.slowModeEnabled), peer.adminRights == nil && !peer.flags.contains(.isCreator), !canBypassChatRestrictions(cachedData) {
                                    present = present.updateSlowMode({ value in
                                        var value = value ?? SlowMode()
                                        value = value.withUpdatedValidUntil(cachedData.slowModeValidUntilTimestamp)
                                        if let timeout = cachedData.slowModeValidUntilTimestamp {
                                            if timeout > context.timestamp {
                                                value = value.withUpdatedTimeout(timeout - context.timestamp)
                                            } else {
                                                value = value.withUpdatedTimeout(nil)
                                            }
                                        }
                                        return value
                                    })
                                } else {
                                    present = present.updateSlowMode { _ in return nil }
                                }
                            default:
                                present = present.updateSlowMode { _ in return nil }
                            }
                        }
                    }

                    present = present.withUpdatedLimitConfiguration(combinedInitialData.limitsConfiguration).withUpdatedCachedData(combinedInitialData.cachedData)

                    let price = present.sendPaidMessageStars.flatMap({ Int($0.value) })

                    let freezeAccount = context.appConfiguration.getGeneralValue("freeze_since_date", orElse: 0)
                    let freezeAccountAppealAddressName = context.appConfiguration.getStringValue("freeze_appeal_url", orElse: "https://t.me/spambot")

                    func extractUsername(from url: String) -> String? {
                        let pattern = "(?:https?://)?t\\.me/([a-zA-Z0-9_]+)"

                        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                            let range = NSRange(location: 0, length: url.utf16.count)
                            if let match = regex.firstMatch(in: url, options: [], range: range) {
                                if let usernameRange = Range(match.range(at: 1), in: url) {
                                    return String(url[usernameRange])
                                }
                            }
                        }
                        return nil
                    }

                    present = present.withUpdatedAlwaysPaidMessage(FastSettings.needConfirmPaid(peerId, price: price ?? 0)).withUpdatedFreezeAccount(freezeAccount).withUpdatedFreezeAccountAddressName(extractUsername(from: freezeAccountAppealAddressName)?.lowercased())
                case .scheduled:
                    if let cachedData = combinedInitialData.cachedData as? CachedChannelData {
                        present = present.withUpdatedCurrentSendAsPeerId(cachedData.sendAsPeerId)
                            .withUpdatedCachedData(cachedData)
                    }
                case .pinned:
                    break
                case .customChatContents:
                    break
                case .customLink:
                    break
                }
                return present
            })

            if let modalAction = self.navigationController?.modalAction {
                self.invokeNavigation(action: modalAction)
            }

            self.state = self.chatInteraction.presentation.isSelecting ? .Edit : .Normal
            self.chatInteraction.loadPersistentRichTextDraft()

        } |> map {_ in}
        return ChatControllerPinnedAndInitialData(chatLocationValue: chatLocationValue, topPinnedMessage: topPinnedMessage, initialData: initialData)
    }
}
