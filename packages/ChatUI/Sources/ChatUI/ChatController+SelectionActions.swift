import PlatformServices
import TelegramCore
import SwiftSignalKit
import HiddenChats

private extension TelegramEngine {
    func selectionIds(from first: EngineMessage.Id, to last: EngineMessage.Id, scheduled: Bool, include: @escaping (EngineRawMessage) -> Bool) -> Signal<Set<EngineMessage.Id>, NoError> {
        let cloud = scheduled ? Namespaces.Message.ScheduledCloud : Namespaces.Message.Cloud
        let local = scheduled ? Namespaces.Message.ScheduledLocal : Namespaces.Message.Local
        return messages.messagesInIdRange(peerId: first.peerId, namespaces: [cloud, local], range: min(first.id, last.id) ..< max(first.id, last.id)) |> map { found in
            Set(found.compactMap { include($0._asMessage()) ? $0.id : nil })
        }
    }
}

extension ChatController {
    func installSelectionActions() {
        chatInteraction.withToggledSelectedMessage = { [weak self] update in
            guard let self, !self.chatInteraction.disableSelectAbility else { return }
            let previous = self.chatInteraction.presentation.selectionState?.selectedIds
            self.chatInteraction.update(update)
            guard Platform.current.input.currentEvent?.modifiers.contains(.shift) == true, self.mode.customChatContents == nil,
                  let previous, let selection = self.chatInteraction.presentation.selectionState,
                  let first = selection.lastSelectedId, let last = selection.selectedIds.subtracting(previous).first else { return }
            let thread = self.chatLocation.threadId
            let tag = self.loader?.tag
            let floor = self.chatInteraction.hiddenChatsFloor
            let hidden = HiddenChatsContext.context(for: self.context.account)
            let range = self.context.engine.selectionIds(from: first, to: last, scheduled: self.mode == .scheduled) { message in
                chatHistoryContains(message, threadId: thread, tag: tag) && chatHistoryCanSelect(message)
                    && (floor.map { hidden.isVisibleWithoutHistory(message.id, timestamp: message.timestamp, floor: $0) } ?? true)
            }
            self.run(.selectRange, (range |> deliverOnMainQueue).start(next: { [weak self] ids in
                guard let self, self.chatLocation.threadId == thread, self.loader?.tag == tag else { return }
                self.chatInteraction.update { current in
                    current.withUpdatedSelectedMessages(ids.union(current.selectionState?.selectedIds ?? []))
                }
            }))
        }
    }
}
