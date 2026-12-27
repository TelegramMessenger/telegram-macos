import ChatCore
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import FeatureScreensUI
import Postbox
import SwiftSignalKit
import TelegramCore

extension ForwardMessagesObject: @retroactive ChatHistoryForwardMessagesObject {
    public func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> {
        return self.performObserved(to: peerId, threadId: threadId)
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
