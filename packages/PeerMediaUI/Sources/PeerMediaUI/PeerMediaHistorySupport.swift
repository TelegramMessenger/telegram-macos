import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

func sharedMediaAppearance(_ appearance: Appearance, isEmbeddedInProfile: Bool, profileTheme: PeerMediaProfileColors?) -> Appearance {
    guard isEmbeddedInProfile else { return appearance }
    let current = appearance.presentation
    let presentation = current.bubbled ? current : current.withUpdatedChatMode(true)
    if let profileTheme {
        let colors = current.colors.withMediaBubbleColors(fill: profileTheme.backgroundColor, text: profileTheme.textColor, accent: profileTheme.accentColor)
        return .init(language: appearance.language, presentation: presentation.withUpdatedColors(colors))
    }
    return current.bubbled ? appearance : .init(language: appearance.language, presentation: presentation)
}

enum PeerMediaHistoryDirection: String {
    case newer
    case older
}

struct PeerMediaScrollAnchor: Equatable {
    let row: Int
    let offset: CGFloat
}

enum PeerMediaHistorySupport {
    static var latestLocation: ChatHistoryLocation {
        .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .upper)
    }

    static func record(loading: Bool, wallpaper: Bool, rows: [Value]) -> Value {
        .record(["ready": .bool(true), "loading": .bool(loading), "wallpaper": .bool(wallpaper), "rows": .list(rows)])
    }

    static func decodeBase64Options(_ encoded: [String]) -> [Data]? {
        let options = encoded.compactMap { Data(base64Encoded: $0) }
        guard options.count == encoded.count else { return nil }
        return options
    }

    static func decodePollOptions(_ value: Value) -> [Data]? {
        guard let encoded = value.asList else { return nil }
        return decodeBase64Options(encoded.map(\.text))
    }

    static func visibleAnchor(
        in view: LoomView?,
        entries: [(id: Int, entry: ChatHistoryEntry)],
        rowIdPrefix: String,
        direction: PeerMediaHistoryDirection,
        hasMessage: (ChatHistoryEntry) -> Bool
    ) -> PeerMediaScrollAnchor? {
        guard let view, let scroll = view.firstScroll() else { return nil }
        let viewport = view.rect(of: scroll)
        let ordered = direction == .newer ? entries : Array(entries.reversed())
        for (id, entry) in ordered where hasMessage(entry) {
            guard let element = view.element(id: "\(rowIdPrefix)\(id)") else { continue }
            let rect = view.rect(of: element)
            if rect.intersects(viewport) {
                return PeerMediaScrollAnchor(row: id, offset: rect.minY - viewport.minY)
            }
        }
        return nil
    }

    static func restoreAnchor(_ anchor: PeerMediaScrollAnchor, in view: LoomView?, rowIdPrefix: String) {
        guard let view else { return }
        view.updateNow()
        guard let scroll = view.firstScroll(), let element = view.element(id: "\(rowIdPrefix)\(anchor.row)") else { return }
        let offset = view.rect(of: element).minY - view.rect(of: scroll).minY
        view.scroll(scroll, toOffset: scroll.scrollOffset.y + offset - anchor.offset, animated: false)
    }

    static func nextLocation(
        direction: PeerMediaHistoryDirection,
        laterId: MessageIndex?,
        earlierId: MessageIndex?,
        holeLater: Bool,
        anchorIndex: MessageHistoryAnchorIndex,
        currentLocation: ChatHistoryLocation,
        anchorMessageIndex: () -> MessageIndex?
    ) -> ChatHistoryLocation? {
        let index: MessageHistoryAnchorIndex
        if direction == .newer, laterId == nil {
            guard !holeLater, anchorIndex != .upperBound else { return nil }
            index = .upperBound
        } else {
            guard direction == .newer || earlierId != nil,
                  let messageIndex = anchorMessageIndex() else { return nil }
            index = .message(messageIndex)
        }
        let next = ChatHistoryLocation.Navigation(index: index, anchorIndex: index, count: 100, side: .lower)
        return next != currentLocation ? next : nil
    }

    static func selectedPollOptions(in poll: TelegramMediaPoll) -> Set<Data> {
        Set(poll.results.voters?.filter(\.selected).map(\.opaqueIdentifier) ?? [])
    }

    static func deliverPendingVoteFeedback(entries: [ChatHistoryEntry], pending: inout [MessageId: Set<Data>], rows: any PeerMediaChatRowsHost) {
        for (id, expected) in pending {
            guard let entry = entries.first(where: { $0.message?.id == id }) else {
                pending[id] = nil
                continue
            }
            guard let message = entry.message,
                  let poll = message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll,
                  selectedPollOptions(in: poll) == expected else { continue }
            pending[id] = nil
            DispatchQueue.main.async { [weak rows] in
                rows?.givePollVoteFeedback(message)
            }
        }
    }
}
