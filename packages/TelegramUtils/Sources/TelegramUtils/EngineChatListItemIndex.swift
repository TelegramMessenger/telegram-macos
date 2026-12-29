import TelegramCore

public extension EngineChatList.Item {
    var chatListIndex: EngineChatListIndex {
        switch index {
        case let .chatList(index):
            return index
        case let .forum(pinnedIndex, timestamp, threadId, namespace, id):
            let pinning: UInt16?
            if threadId == 1, threadData?.isHidden == true {
                pinning = 0
            } else if case let .index(value) = pinnedIndex {
                pinning = UInt16(value + 1)
            } else {
                pinning = nil
            }
            return EngineChatListIndex(pinningIndex: pinning, messageIndex: EngineMessage.Index(id: EngineMessage.Id(peerId: renderedPeer.peerId, namespace: namespace, id: id), timestamp: timestamp))
        }
    }
}
