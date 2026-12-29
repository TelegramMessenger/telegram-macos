import TelegramCore
import SwiftSignalKit
import TelegramContext

private func chatDateMessageCount(context: any AccountContextProtocol, location: SearchMessagesLocation, state: SearchMessagesState?) -> Signal<Int?, NoError> {
    return context.engine.messages.searchMessages(location: location, query: "", state: state, limit: 100)
    |> mapToSignal { result, nextState -> Signal<Int?, NoError> in
        if result.completed {
            guard case let .peer(_, _, _, _, _, minDate?, maxDate?) = location else {
                return .single(nil)
            }
            var ids = Set<EngineMessage.Id>()
            for message in result.messages where message.timestamp >= minDate && message.timestamp <= maxDate {
                ids.insert(message.id)
            }
            return .single(ids.count)
        }
        guard state != nextState else {
            return .single(nil)
        }
        return chatDateMessageCount(context: context, location: location, state: nextState)
    }
}

public func chatDateMessageCount(context: any AccountContextProtocol, location: SearchMessagesLocation) -> Signal<Int?, NoError> {
    chatDateMessageCount(context: context, location: location, state: nil)
}
