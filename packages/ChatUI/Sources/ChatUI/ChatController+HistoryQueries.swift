import Foundation
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import TelegramContext

private func startedPromise<T>(_ signal: Signal<T, NoError>) -> Promise<T> {
    let promise = Promise<T>()
    promise.set(signal)
    return promise
}

extension ChatController {
    public func preloadOpeningComments() -> Signal<Bool, NoError>? {
        let location = chatLocation
        guard hiddenChatsAllowCommentsPreload(location), case let .thread(thread) = location,
              case .automatic = thread.initialAnchor, openingFocusTarget == nil else { return nil }
        let context = self.context
        let locationInput = context.chatLocationInput(for: location, contextHolder: chatLocationContextHolder)
        let updates = context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(
            locationInput, count: Self.initialHistoryCount, tag: nil, orderStatistics: [],
            additionalData: chatHistoryAdditionalData(location, mode: mode)
        ) |> deliverOn(queue)
        let history = startedPromise(updates)
        commentsOpeningView = history.get()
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

    func immediateScrollState() -> ChatInterfaceHistoryScrollState? {
        let history = genericView.history
        guard !historyState.isDownOfHistory || history.documentOffset.y > history.frame.height,
              let row = historyMessages().last(where: { $0.message != nil }), let message = row.message else { return nil }
        return .init(messageIndex: EngineMessage.Index(message), relativeOffset: Double(history.documentOffset.y + history.frame.height - history.rectOf(index: row.index).maxY))
    }

    public func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        switch stableId.base as? ChatHistoryEntryId {
        case let .message(message)?:
            return historyView?.filteredEntries.first { wrapped in
                guard case let .groupedPhotos(entries, _) = wrapped.entry else { return false }
                return entries.contains { $0.message?.id == message.id }
            }?.stableId
        case let .mediaId(_, message)?:
            return ChatHistoryEntryId.message(message)
        default:
            return nil
        }
    }
}
