import Foundation
import TelegramCore
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import TelegramContext

extension ChatController {
    func startOpeningHistory(_ location: ChatLocation) -> EngineChatLocationInput {
        let input = context.chatLocationInput(for: location, contextHolder: chatLocationContextHolder)
        openingView = Self.readOpeningHistory(location, input, mode: mode, read: openingRead, in: context) |> deliverOn(queue)
        return input
    }

    static func readOpeningHistory(_ location: ChatLocation, _ input: EngineChatLocationInput, mode: ChatMode, read: Atomic<Bool>, in context: Context) -> ChatHistoryViewSignal {
        let history = Promise<ChatHistoryViewResult>()
        history.set(context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(
            input, count: initialHistoryCount, tag: nil, orderStatistics: [], additionalData: chatHistoryAdditionalData(location, mode: mode)
        ) |> beforeNext { _ in _ = read.swap(true) })
        return history.get()
    }

    public func preloadOpeningComments() -> Signal<Bool, NoError>? {
        let location = chatLocation
        guard canReadOpeningHistory(location), case let .thread(thread) = location,
              case .automatic = thread.initialAnchor, openingFocusTarget == nil else { return nil }
        let locationInput = startOpeningHistory(location)
        return chatHistoryViewForLocation(
            .Initial(count: Self.initialHistoryCount, scrollPosition: nil), context: context, chatLocation: location,
            fixedCombinedReadStates: { nil }, tag: nil, mode: mode, chatLocationContextHolder: chatLocationContextHolder,
            chatLocationInput: locationInput, initialThreadView: openingView
        )
        |> filter { if case .HistoryView = $0 { return true }; return false }
        |> take(1) |> map { _ in true } |> runOn(queue)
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
