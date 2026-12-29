import Foundation
import LoomCore
import LoomTelegram
import TelegramMediaImages
import LoomUI
import PlatformServices
import TelegramCore
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
import TelegramTheme

public enum PeerMediaRowPosition {
    static var isPlainMode: Bool {
        theme.colors.listBackground == theme.colors.background
    }
}

func peerMediaDateId(_ timestamp: Int32, timeDifference: TimeInterval) -> Int32 {
    let adjusted = TimeInterval(timestamp) - timeDifference
    return Int32(clamping: mediaDateId(for: Int32(max(TimeInterval(Int32.min), min(TimeInterval(Int32.max), adjusted)))))
}

struct PeerMediaListBatch {
    private struct Index: LoomEncodableRecord {
        let messageId, month: Int32
    }

    let items: [EngineRawMessage]
    let messages: [String: EngineRawMessage]
    let index: Value

    init(_ update: PeerMediaUpdate, tags: EngineMessage.Tags, timeDifference: TimeInterval) {
        items = expandSharedMediaMessages(update.messages, where: sharedMediaPredicate(for: tags))
        messages = Dictionary(items.map { (LoomMediaImages.key($0.id), $0) }, uniquingKeysWith: { _, current in current })
        index = messages.mapValues { Index(messageId: $0.id.id, month: peerMediaDateId($0.timestamp, timeDifference: timeDifference)) }.loomValue
    }
}

public enum PeerMediaUpdateState {
    case search, history, loading
}

struct PeerMediaUpdate {
    let messages: [EngineRawMessage]
    let updateType: PeerMediaUpdateState
    let earlierId: EngineMessage.Index?
    let automaticDownload: AutomaticMediaDownloadSettings
    let searchState: SearchState

    init(messages: [EngineRawMessage] = [], updateType: PeerMediaUpdateState = .loading, earlierId: EngineMessage.Index? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings, searchState: SearchState = SearchState(state: .None, request: nil), contentSettings: ContentSettings = ContentSettings.default) {
        self.messages = messages.filter { $0.restrictedText(contentSettings) == nil }
        self.updateType = updateType
        self.earlierId = earlierId
        self.automaticDownload = automaticDownload
        self.searchState = searchState
    }
}
