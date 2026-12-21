import ChatCore

extension ChatCompactMediaItem {
    var historyRowActions: ChatHistoryRowActions {
        .compactMedia(self, message: parent, sending: sending, isFailed: isFailed)
    }
}
