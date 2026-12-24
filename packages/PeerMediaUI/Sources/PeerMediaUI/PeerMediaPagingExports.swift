import PeerMediaPaging
import Postbox
import SwiftSignalKit
import TelegramCore

public func peerMediaSearchMessages(loadMore: Signal<Void, NoError>, request: @escaping (SearchMessagesState?) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError>) -> Signal<[Message]?, NoError> {
    PeerMediaPaging.peerMediaSearchMessages(loadMore: loadMore, request: request)
}

public func sendAudioBotSearchResults(loadMore: Signal<Void, NoError>, request: @escaping (String) -> Signal<ChatContextResultCollection?, NoError>) -> Signal<[ChatContextResult], NoError> {
    PeerMediaPaging.sendAudioBotSearchResults(loadMore: loadMore, request: request)
}
