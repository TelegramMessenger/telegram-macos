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

enum PeerMediaSharedEntryStableId: Hashable {
    case messageId(EngineMessage.Id)
    case date(EngineMessage.Index)
}

public enum PeerMediaRowPosition: String {
    case first, inner, last, single

    static var isPlainMode: Bool {
        theme.colors.listBackground == theme.colors.background
    }
}

public enum PeerMediaSharedEntry {
    case messageEntry(EngineRawMessage, PeerMediaRowPosition)
    case date(EngineMessage.Index)

    public var stableId: AnyHashable {
        switch self {
        case let .messageEntry(message, _): return PeerMediaSharedEntryStableId.messageId(message.id)
        case let .date(index): return PeerMediaSharedEntryStableId.date(index)
        }
    }

    public var message: EngineRawMessage? {
        if case let .messageEntry(message, _) = self { return message }
        return nil
    }
}

func peerMediaDateId(_ timestamp: Int32, timeDifference: TimeInterval) -> Int32 {
    let adjusted = TimeInterval(timestamp) - timeDifference
    return Int32(clamping: mediaDateId(for: Int32(max(TimeInterval(Int32.min), min(TimeInterval(Int32.max), adjusted)))))
}

struct PeerMediaUpdate {
    private struct Index: LoomEncodableRecord {
        let messageId, month: Int32
    }

    let items: [EngineRawMessage]
    let messages: [String: EngineRawMessage]
    let index: Value
    let loading: Bool
    let earlierId: EngineMessage.Index?
    let automaticDownload: AutomaticMediaDownloadSettings
    let searchState: SearchState

    init(_ input: [EngineRawMessage]?, tags: EngineMessage.Tags, searchState: SearchState, contentSettings: ContentSettings, timeDifference: TimeInterval, earlierId: EngineMessage.Index? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings) {
        let visible = input?.filter { $0.restrictedText(contentSettings) == nil } ?? []
        items = expandSharedMediaMessages(visible, where: sharedMediaPredicate(for: tags))
        messages = Dictionary(items.map { (LoomMediaImages.key($0.id), $0) }, uniquingKeysWith: { _, current in current })
        index = messages.mapValues { Index(messageId: $0.id.id, month: peerMediaDateId($0.timestamp, timeDifference: timeDifference)) }.loomValue
        loading = input == nil
        self.earlierId = earlierId
        self.automaticDownload = automaticDownload
        self.searchState = searchState
    }
}
