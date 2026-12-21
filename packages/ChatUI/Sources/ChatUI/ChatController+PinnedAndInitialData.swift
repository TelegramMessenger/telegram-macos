import Foundation
import LoomCore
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
        let ready = page?.ready.get() ?? .complete()

        let getPinned:()-> Signal<ChatPinnedMessage?, NoError> = {

            func pinnedHistory(count: Int) -> Signal<(ChatHistoryViewUpdate, ChatLocation), NoError> {
                return chatLocationValue |> mapToSignal { chatLocation in
                    return preloadedChatHistoryViewForLocation(.Initial(count: count, scrollPosition: nil), context: context, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, tag: .tag(.pinned), additionalData: []) |> map { ($0, chatLocation) }
                }
            }

            let ready = ready |> filter { $0 } |> take(1)

            return combineLatest(queue: prepareQueue, pinnedHistory(count: 6) |> then(ready |> mapToSignal { _ in
                return pinnedHistory(count: 100)
            }), topVisibleMessageRange, dismissedPinnedIds)
                |> map { update, topVisibleMessageRange, dismissed -> ChatPinnedMessage? in
                    guard case let .HistoryView(view, _, _, _) = update.0 else { return nil }
                    let thread = update.1.threadId
                    let pins: [Value] = view.entries.map { entry in
                        let message = entry.message
                        return .record([
                            "sameThread": .bool(thread == message.threadId),
                            "accountThread": .bool(message.threadId == context.peerId.toInt64()),
                            "inRange": .bool(topVisibleMessageRange.map { message.id <= $0.lowerBound } ?? false),
                            "dismissed": .bool(dismissed.ids.contains(message.id)),
                            "atLimit": .bool(dismissed.tempMaxId.map { message.id >= $0 } ?? false)
                        ])
                    }
                    guard let index = ChatModePolicy.output([
                        "kind": .string("pinnedIndex"), "thread": .bool(thread != nil), "pins": .list(pins)
                    ])?.asInt, view.entries.indices.contains(index) else { return nil }
                    let message = view.entries[index].message
                    let offset = view.entries.count - 1 - index
                    return ChatPinnedMessage(messageId: message.id, message: message, others: view.entries.map { $0.message.id },
                                             isLatest: offset == 0, index: offset, totalCount: view.entries.count)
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
                    case let .Loading(_, type), let .HistoryView(_, type, _, _):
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
                topPinnedMessage = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: data.effectiveTopId))
                |> map { result in
                    guard let message = result?._asMessage() else { return nil }
                    return ChatPinnedMessage(messageId: message.id, message: message, others: [message.id], isLatest: true, index: 0, totalCount: 1)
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
                    let cached = combinedInitialData.cachedData
                    if peerId.namespace != Namespaces.Peer.SecretChat {
                        present = ChatHeaderPresenter.applyingMessageSettings(present, cached: cached, showsAsStranger: self.chatInteraction.hiddenChatsFloor != nil)
                    }

                    present = ChatHeaderPresenter.applyingGroupSettings(present, cached: cached, peer: present.peer, callData: present.groupCall?.data, initial: true)
                    present = ChatHeaderPresenter.applyingPeerControls(present, cached: cached, channel: present.peer as? TelegramChannel, peerId: peerId, context: context)
                    present = present.withUpdatedLimitConfiguration(combinedInitialData.limitsConfiguration).withUpdatedCachedData(cached)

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

                    present = present.withUpdatedAlwaysPaidMessage(FastSettings.needConfirmPaid(peerId, price: price ?? 0))
                        .withUpdatedFreezeAccount(freezeAccount, appealAddress: extractUsername(from: freezeAccountAppealAddressName)?.lowercased())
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

            self.chatInteraction.loadPersistentRichTextDraft()

        } |> map {_ in}
        return ChatControllerPinnedAndInitialData(chatLocationValue: chatLocationValue, topPinnedMessage: topPinnedMessage, initialData: initialData)
    }
}
