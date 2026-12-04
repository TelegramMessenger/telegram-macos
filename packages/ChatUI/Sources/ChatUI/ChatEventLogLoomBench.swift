#if LOOM_BENCH
import AppKit
import ChatHistoryModel
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import HostedRows
import TGUIKit

public enum ChatEventLogLoomBench {
    public static func supergroup(_ id: Int64, title: String) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                        title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    public static let texts = [
        "Welcome to the group, please read the rules before posting",
        "Short one",
        "A longer message that wraps over a couple of lines in the event log so the compact row has to lay out more than one line of text at this width",
        "Link: https://telegram.org and a second sentence",
        "Line one\nLine two\nLine three",
        "ok",
        "Pinned announcement: the meeting moves to Thursday at 18:00",
    ]

    public static func media(_ kind: String, seed: Int32) -> [Media] {
        switch kind {
        case "photo": return [ChatLoomDrawnVisualCorpus.photo(seed, family: .photo)]
        case "video": return [ChatLoomDrawnVisualCorpus.video(seed, family: .video)]
        case "gif": return [ChatLoomDrawnVisualCorpus.video(seed, family: .gif, gif: true)]
        case "file": return ChatBubbleCorpus.audioMedia(seed * 4 + 1, family: .file)
        case "voice": return ChatBubbleCorpus.audioMedia(seed, family: .voice)
        case "music": return ChatBubbleCorpus.audioMedia(seed, family: .music)
        case "round": return ChatBubbleCorpus.audioMedia(seed, family: .round)
        case "location": return [ChatLoomDrawnVisualCorpus.map(seed)]
        default: return []
        }
    }

    public static func frameReport(legacy: [LoomChatRows.Row], compact: [LoomChatRows.Row], interaction: ChatInteraction, width: CGFloat) {
        let size = NSMakeSize(width, 800)
        var drawn = 0
        var mismatches = 0
        for (old, new) in zip(legacy, compact) {
            let legacyItem: HostedRowItem
            let compactItem: HostedRowItem
            let label: String
            switch (old, new) {
            case let (.message(entry, _, _), .message):
                legacyItem = ChatEventLogHistory.makeItem(size, entry: entry, interaction: interaction, presentation: theme, compact: false)
                compactItem = ChatEventLogHistory.makeItem(size, entry: entry, interaction: interaction, presentation: theme, compact: true)
                label = "message \(entry.message?.id.id ?? 0)"
            case let (.item(id, _, makeLegacy), .item(_, _, makeCompact)):
                legacyItem = makeLegacy(size)
                compactItem = makeCompact(size)
                _ = legacyItem.makeSize(width, oldWidth: 0)
                _ = compactItem.makeSize(width, oldWidth: 0)
                label = "service \(id)"
            default:
                print("eventlog-frames row kinds differ")
                mismatches += 1
                continue
            }
            guard ChatEventLogHistory.isCompact(compactItem) else {
                print("eventlog-frames \(label) legacy-only \(type(of: legacyItem))")
                continue
            }
            drawn += 1
            var diffs: [String] = []
            if legacyItem.height != compactItem.height { diffs.append("height legacy \(legacyItem.height) compact \(compactItem.height)") }
            if let legacyRow = legacyItem as? ChatHistoryMessageRow, let compactRow = compactItem as? ChatHistoryMessageRow {
                if legacyRow.renderType == .bubble {
                    let a = legacyRow.drawnBubbleFrame(rowWidth: width)
                    let b = compactRow.drawnBubbleFrame(rowWidth: width)
                    if a != b { diffs.append("bubble legacy \(a) compact \(b)") }
                    if legacyRow.canHasFloatingPhoto != compactRow.canHasFloatingPhoto { diffs.append("floatingPhoto") }
                }
                if legacyRow.isSelectable != compactRow.isSelectable { diffs.append("isSelectable") }
            }
            if diffs.isEmpty {
                print("eventlog-frames \(label) \(type(of: compactItem)) height \(compactItem.height) ok")
            } else {
                mismatches += 1
                print("eventlog-frames \(label) \(type(of: compactItem)) MISMATCH \(diffs.joined(separator: "; "))")
            }
        }
        print("eventlog-frames compact \(drawn)/\(compact.count) mismatches \(mismatches)")
    }
}
#endif
