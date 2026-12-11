import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramMediaImages
import TelegramTheme

final class ChatCalendarMedia {
    private let context: any AccountContextProtocol
    let source: SparseMessageCalendar
    private let disposable = DisposableSet()
    private(set) var messagesByDay: [Int: Message] = [:]

    init(context: any AccountContextProtocol, peerId: PeerId) {
        self.context = context
        self.source = context.engine.messages.sparseMessageCalendar(peerId: peerId, threadId: nil, tag: .photoOrVideo, displayMedia: true)
    }

    func start(updated: @escaping () -> Void) {
        disposable.add((source.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let calendar = Calendar(identifier: .gregorian)
            var messages: [Int: Message] = [:]
            for entry in state.messagesByDay.values {
                let message = entry.message
                guard !message.containsSecretMedia, message.media.contains(where: { media in
                    return media is TelegramMediaImage || (media as? TelegramMediaFile)?.isVideo == true
                }) else { continue }
                let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - self.context.timeDifference)
                let timestamp = Int(calendar.startOfDay(for: date).timeIntervalSince1970)
                if let existing = messages[timestamp], existing.index >= message.index {
                    continue
                }
                messages[timestamp] = message
            }
            self.messagesByDay = messages
            updated()
        }))
        disposable.add((source.isLoadingMore |> distinctUntilChanged |> filter { !$0 } |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.source.loadMore()
        }))
    }

    deinit {
        disposable.dispose()
    }
}

func chatCalendarCanClearRange(_ peer: EnginePeer) -> Bool {
    switch peer {
    case .user, .legacyGroup:
        return true
    case let .channel(channel):
        if channel.flags.contains(.isMonoforum) {
            return false
        }
        if case .broadcast = channel.info {
            return channel.hasPermission(.deleteAllMessages)
        }
        return true
    case .secretChat, .community:
        return false
    }
}

func chatCalendarMessageIds(context: any AccountContextProtocol, peerId: PeerId, fromId: PeerId?, minTimestamp: Int32, maxTimestamp: Int32) -> Signal<[MessageId], NoError> {
    let location: SearchMessagesLocation = .peer(peerId: peerId, fromId: fromId, tags: nil, reactions: nil, threadId: nil, minDate: minTimestamp - 1, maxDate: maxTimestamp)
    func load(_ state: SearchMessagesState?) -> Signal<[MessageId], NoError> {
        return context.engine.messages.searchMessages(location: location, query: "", state: state, limit: 100)
        |> mapToSignal { result, nextState -> Signal<[MessageId], NoError> in
            if result.completed || state == nextState {
                var ids = Set<MessageId>()
                return .single(result.messages.filter { message in
                    guard message.id.peerId == peerId, message.id.namespace == Namespaces.Message.Cloud else {
                        return false
                    }
                    guard message.timestamp >= minTimestamp, message.timestamp < maxTimestamp else {
                        return false
                    }
                    if let fromId, message.author?.id != fromId {
                        return false
                    }
                    return ids.insert(message.id).inserted
                }.map(\.id))
            }
            return load(nextState)
        }
    }
    return load(nil)
}
