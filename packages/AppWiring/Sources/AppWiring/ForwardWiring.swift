import ChatCore
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import FeatureScreensUI
import Postbox
import SwiftSignalKit
import TelegramCore

extension ForwardMessagesObject: @retroactive ChatHistoryForwardMessagesObject {
    public func chatHistoryPerform(to peerIds: [PeerId], threadId: Int64?) -> Signal<Never, String> {
        return self.perform(to: peerIds, threadId: threadId)
    }

    public func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> {
        return self.performObserved(to: peerId, threadId: threadId) |> map { result in
            switch result {
            case .draftPrepared: return .draftPrepared
            case .destinationReady: return .destinationReady
            case .accepted: return .accepted
            case .partiallyAccepted: return .partiallyAccepted
            case .rejected: return .rejected
            case .acceptanceUnknown: return .acceptanceUnknown
            case .sourceUnavailable: return .sourceUnavailable
            case .targetUnavailable: return .targetUnavailable
            case .restricted: return .restricted
            case .completionUnknown: return .completionUnknown
            }
        }
    }
}

extension EmojiesSectionRowItem.SelectedItem {
    public init(source: ChatEmojiSelection.Source, style: ChatEmojiSelection.Style) {
        let nativeSource: Source
        switch source {
        case let .builtin(emoji):
            nativeSource = .builtin(emoji)
        case let .custom(fileId):
            nativeSource = .custom(fileId)
        }
        let nativeStyle: Selection = switch style {
        case .normal: .normal
        case .transparent: .transparent
        }
        self.init(source: nativeSource, type: nativeStyle)
    }
}
