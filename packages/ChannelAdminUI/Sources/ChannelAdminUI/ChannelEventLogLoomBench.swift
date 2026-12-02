#if LOOM_BENCH
import AppKit
import ChatHistoryModel
import ChatUI
import InputDataUI
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public final class ChannelEventLogLoomBench {
    private struct EventLayout {
        let id: AdminLogEventId
        let peerId: PeerId
        let date: Int32
        let action: AdminLogEventAction
    }

    private struct EntryLayout {
        let stableId: UInt32
        let headerStableId: UInt32
        let event: AdminLogEvent
        let peers: [PeerId: Peer]
    }

    public static let sets = ["text", "service", "edit", "editmedia", "media", "audio", "delete"]

    public let view: NSView
    private let history: ChatEventLogHistory

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, group: Peer, members: [Peer], size: CGSize, compact: Bool, set: String) {
        let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, isLogInteraction: true)
        interaction.update { $0.updatedPeer { _ in group } }
        guard let history = ChatEventLogHistory(context: context, interaction: interaction, environment: environment,
                                                frame: CGRect(origin: .zero, size: size), insets: NSEdgeInsets(top: 24, left: 0, bottom: 60, right: 0), compact: compact) else { return nil }
        self.history = history
        self.view = history.view
        let me = context.myPeer ?? members[0]
        let entries = Self.entries(set, group: group, members: members, me: me, accountPeerId: context.peerId)
        let rows = { (compact: Bool) in
            ChannelEventLogLoomLibrary.makeRows(entries, reveals: .init(), isGroup: true, interaction: interaction, query: "", compact: compact)
        }
        view.wantsLayer = true
        view.layer?.backgroundColor = theme.chatBackground.cgColor
        history.update(rows(compact))
        if ProcessInfo.processInfo.environment["SCREENLAB_EVENTLOG_FRAMES"] != nil {
            ChatEventLogLoomBench.frameReport(legacy: rows(false), compact: rows(true), interaction: interaction, width: size.width)
        }
    }

    public var ready: Bool {
        history.isReady
    }

    private static func entry(_ id: Int64, peerId: PeerId, action: AdminLogEventAction, peers: [PeerId: Peer]) -> ChannelAdminEventLogEntry {
        let event = unsafeBitCast(EventLayout(id: id, peerId: peerId, date: 1_700_000_000 + Int32(id) * 60, action: action), to: AdminLogEvent.self)
        return unsafeBitCast(EntryLayout(stableId: UInt32(id), headerStableId: UInt32(id), event: event, peers: peers), to: ChannelAdminEventLogEntry.self)
    }

    private static func entries(_ set: String, group: Peer, members: [Peer], me: Peer, accountPeerId: PeerId) -> [ChannelAdminEventLogEntry] {
        var peers: [PeerId: Peer] = [group.id: group, me.id: me]
        for member in members { peers[member.id] = member }
        var simple = SimpleDictionary<PeerId, Peer>()
        for (id, peer) in peers { simple[id] = peer }
        var next: Int32 = 0
        func message(_ author: Peer, _ text: String, media: [Media] = [], attributes: [MessageAttribute] = []) -> Message {
            next += 1
            let incoming = author.id != accountPeerId
            return Message(stableId: UInt32(next), stableVersion: 0, id: MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: next),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                           timestamp: 1_700_000_000 + next * 60, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                           customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes,
                           media: media, peers: simple, associatedMessages: SimpleDictionary(),
                           associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let actions: [(Peer, AdminLogEventAction)]
        let alice = members[0]
        let bob = members[1 % members.count]
        let carol = members[2 % members.count]
        switch set {
        case "service":
            let photo = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: LocalFileMediaResource(fileId: 7_770_399), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            actions = [
                (alice, .participantJoin),
                (bob, .changeTitle(prev: "Event Log Lab", new: "Event Log Lab Renamed")),
                (carol, .changeAbout(prev: "The old description of the group", new: "A new description of the group that is long enough to wrap onto a second line in the event log")),
                (alice, .toggleInvites(true)),
                (bob, .changePhoto(prev: ([], []), new: ([photo], []))),
                (carol, .editRank(peerId: alice.id, prev: "", new: "Moderator")),
                (alice, .participantLeave),
            ]
        case "edit":
            actions = [
                (alice, .editMessage(prev: message(alice, "Original text before the edit"), new: message(alice, "Edited text after the edit"))),
                (bob, .editMessage(prev: message(bob, "A much longer original message that wraps over several lines in the original message block shown under the edited text"), new: message(bob, "Short"))),
                (me, .editMessage(prev: message(me, "Mine before"), new: message(me, "Mine after the edit with a few more words"))),
                (carol, .editMessage(prev: message(carol, "Link https://telegram.org in the original"), new: message(carol, "Line one\nLine two"))),
            ]
        case "editmedia":
            actions = [
                (alice, .editMessage(prev: message(alice, "Caption before", media: ChatEventLogLoomBench.media("photo", seed: 1)), new: message(alice, "Caption after the edit"))),
                (bob, .editMessage(prev: message(bob, "", media: ChatEventLogLoomBench.media("file", seed: 2)), new: message(bob, "Replaced the file with text"))),
                (me, .editMessage(prev: message(me, "Old video caption", media: ChatEventLogLoomBench.media("video", seed: 3)), new: message(me, "New caption"))),
                (carol, .editMessage(prev: message(carol, "", media: ChatEventLogLoomBench.media("photo", seed: 4)), new: message(carol, "Photo removed, text kept"))),
            ]
        case "media":
            actions = [
                (alice, .sendMessage(message(alice, "", media: ChatEventLogLoomBench.media("photo", seed: 1)))),
                (bob, .sendMessage(message(bob, "A photo caption", media: ChatEventLogLoomBench.media("photo", seed: 2)))),
                (me, .sendMessage(message(me, "", media: ChatEventLogLoomBench.media("video", seed: 3)))),
                (carol, .sendMessage(message(carol, "", media: ChatEventLogLoomBench.media("gif", seed: 4)))),
                (alice, .sendMessage(message(alice, "", media: ChatEventLogLoomBench.media("location", seed: 5)))),
            ]
        case "audio":
            actions = [
                (alice, .sendMessage(message(alice, "", media: ChatEventLogLoomBench.media("file", seed: 1)))),
                (bob, .sendMessage(message(bob, "", media: ChatEventLogLoomBench.media("voice", seed: 2)))),
                (me, .sendMessage(message(me, "", media: ChatEventLogLoomBench.media("music", seed: 3)))),
                (carol, .sendMessage(message(carol, "", media: ChatEventLogLoomBench.media("round", seed: 4)))),
                (alice, .sendMessage(message(alice, "", media: ChatEventLogLoomBench.media("voice", seed: 5)))),
            ]
        case "delete":
            actions = [
                (alice, .deleteMessage(message(bob, "Spam message number one"))),
                (alice, .deleteMessage(message(bob, "Spam message number two"))),
                (alice, .deleteMessage(message(bob, "Spam message number three"))),
                (carol, .sendMessage(message(carol, "Thanks for cleaning up"))),
                (me, .deleteMessage(message(alice, "A single deleted message"))),
            ]
        default:
            actions = ChatEventLogLoomBench.texts.enumerated().map { index, text in
                let author = index % 3 == 1 ? me : members[index % members.count]
                return (author, .sendMessage(message(author, text)))
            }
        }
        return actions.enumerated().map { index, action in
            entry(Int64(index + 1), peerId: action.0.id, action: action.1, peers: peers)
        }
    }
}
#endif
