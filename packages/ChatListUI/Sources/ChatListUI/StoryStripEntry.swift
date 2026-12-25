import Foundation
import LoomCore
import Postbox
import TelegramCore

struct StoryStripEntry {
    let story: EngineStorySubscriptions.Item
    let title: String
    let mine: Bool
    let opensComposer: Bool

    var id: String { String(story.peer.id.toInt64()) }

    static func all(_ stories: EngineStorySubscriptions, account: EngineStorySubscriptions.Item?, showsAddStory: Bool, accountTitle: String, title: (Peer) -> String) -> [StoryStripEntry] {
        let own = account.map { StoryStripEntry(story: $0, title: accountTitle, mine: true, opensComposer: showsAddStory && $0.storyCount == 0 && !$0.hasPending) }
        return (own.map { [$0] } ?? []) + stories.items.filter { $0.storyCount > 0 }.map { StoryStripEntry(story: $0, title: title($0.peer._asPeer()), mine: false, opensComposer: false) }
    }

    var record: Value {
        .record([
            "id": .string(id), "title": .string(title), "mine": .bool(mine), "opensComposer": .bool(opensComposer),
            "storyCount": .int(story.storyCount), "unseenCount": .int(story.unseenCount),
            "unseen": .bool(story.hasUnseen), "closeFriends": .bool(story.hasUnseenCloseFriends), "live": .bool(story.hasLiveItems),
        ])
    }

    func menu(account: PeerId) -> Value {
        let channel = story.peer._asPeer() as? TelegramChannel, user = story.peer._asPeer() as? TelegramUser
        var isBroadcast = false
        if case .broadcast? = channel?.info { isBroadcast = true }
        return .record([
            "owner": .bool(story.peer.id == account), "service": .bool(story.peer.isService), "channel": .bool(isBroadcast),
            "supergroup": .bool(channel != nil && !isBroadcast), "archived": .bool(user?.storiesHidden ?? channel?.storiesHidden ?? false),
        ])
    }
}
