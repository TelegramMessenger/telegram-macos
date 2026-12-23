import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramUtils
import ChatHistoryModel
import ChatModeTypes

extension ChatController {
    func installFocusActions() {
        chatInteraction.focusMessageId = { [weak self] fromId, target, state in
            guard let self else { return }
            self.cancelMessageFocus()
            let contents = self.mode.customChatContents
            let isShown = contents != nil && self.messageInCurrentHistoryView(target.messageId) != nil
            if isShown, let row = self.genericView.history.list.first(where: { ($0 as? ChatHistoryMessageRow)?.message?.id == target.messageId }) {
                self.genericView.history.scroll(to: .center(id: row.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), toVisible: true)
                return
            }
            if target.messageId.peerId != self.chatInteraction.peerId, !isShown {
                if contents?.focusExternalMessage(target.messageId) != true { self.openChat(focusing: target) }
                return
            }
            switch self.mode {
            case .history, .thread, .customChatContents:
                self.jump(to: target, from: fromId, state)
            case .scheduled:
                self.navigationController?.back()
                ChatController.binding(self.navigationController?.controller)?.chatInteraction.focusMessageId(fromId, target, state)
            case .pinned, .customLink, .preview:
                break
            }
        }
    }

    private func jump(to target: ChatFocusTarget, from fromId: MessageId?, _ state: TableScrollState) {
        guard let loader else { return }
        let innerId: AnyHashable?
        switch fromId.flatMap({ messageInCurrentHistoryView($0) })?.replyAttribute?.innerSubject {
        case let .todoItem(id): innerId = id
        case let .pollOption(data): innerId = data
        case nil: innerId = nil
        }
        let scroll = state.swap(to: 0) { focus in
            TableScrollFocus(focus: focus.focus, string: target.string, range: target.range, innerId: target.pollOptionId.map { AnyHashable($0) } ?? innerId, action: focus.action)
        }
        let searchIndex: MessageIndex? = {
            guard let message = target.searchMessage, message.id == target.messageId, message.id.peerId == chatInteraction.peerId,
                  chatLocation.threadId == nil || message.threadId == chatLocation.threadId,
                  context.engine.messages.synchronouslyIsMessageDeletedInteractively(ids: [message.id]).isEmpty,
                  context.engine.messages.synchronouslyIsMessageDeletedRemotely(ids: [message.id]).isEmpty else { return nil }
            context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [EngineMessage(message)])
            return MessageIndex(message)
        }()
        let jumpTarget: ChatHistoryMachine.Jump.Target = searchIndex.map { .messageAt($0) } ?? .message(target.messageId)
        let landing = withLoomSpinner(loader.jump(to: jumpTarget, scroll: scroll), progress: LoomSpinnerBinding.current, window: context.window)
        chatInteraction.loadingMessage.set(.single(true) |> delay(0.2, queue: .mainQueue()))
        run(.jump, landing.start(next: { [weak self] in
            if let self, let fromId { self.historyState = self.historyState.withAddingReply(fromId) }
        }, completed: { [weak self] in
            self?.chatInteraction.loadingMessage.set(.single(false))
        }))
    }

    private func openChat(focusing target: ChatFocusTarget) {
        let context = self.context, peerId = target.messageId.peerId
        run(.focus, (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).start(next: { [weak self] peer in
            let isOpen: Bool
            switch peer {
            case let .channel(channel): isOpen = channel.participationStatus == .member || peer?.addressName != nil
            case let .legacyGroup(group): isOpen = group.membership == .Member || peer?.addressName != nil
            default: isOpen = false
            }
            if isOpen, let navigation = self?.navigationController {
                LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(true)],
                                 native: ["focus": target as Any], presentation: .push, navigation: navigation)
            } else if !isOpen, let text = ChatControllerToasts.text(["kind": .string("quoteUnavailable"), "peer": ChatControllerToasts.peer(peer?._asPeer())]) {
                LoomAppUI.toast(text, for: context.window)
            }
        }))
    }
}
