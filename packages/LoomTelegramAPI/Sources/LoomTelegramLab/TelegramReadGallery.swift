import Foundation
import LoomTelegramAPI

public struct TelegramReadDemoPage: Equatable {
    public let id: String
    public let section: String
    public let title: String
    public let summary: String
    public let resourcePath: String
    public let source: String

    public init(id: String, section: String = "Telegram", title: String, summary: String, resourcePath: String, source: String) {
        self.id = id
        self.section = section
        self.title = title
        self.summary = summary
        self.resourcePath = resourcePath
        self.source = source
    }
}

extension TelegramReadLibrary {
    public static var gallerySource: String? {
        Bundle.module.url(forResource: "demo.telegram", withExtension: "loom").flatMap {
            try? String(contentsOf: $0, encoding: .utf8)
        }
    }

    private struct GalleryEntry {
        let id: String
        let title: String
        let summary: String
        let resource: String
        let subdirectory: String?
        let resourcePath: String
    }

    private static let galleryEntries: [GalleryEntry] = [
        GalleryEntry(
            id: "telegram-data",
            title: "Live Chat & Unread Badge",
            summary: "Real-time chat messages, edits, reactions, live unread badge, window pagination, and store persistence",
            resource: "demo.telegram",
            subdirectory: nil,
            resourcePath: "Gallery/demo.telegram.loom"
        ),
        GalleryEntry(
            id: "telegram-day-calendar",
            title: "Messages on a Day",
            summary: "Calendar day picker with timezone offset, pagination, read stats, album, translation, and summary",
            resource: "telegram.day-calendar",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.day-calendar.loom"
        ),
        GalleryEntry(
            id: "telegram-date-range-stats",
            title: "Date-Range Stats & Charts",
            summary: "Messages per day plotted with native Loom line, bar, and pie charts plus live locations and sync checks",
            resource: "telegram.date-range-stats",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.date-range-stats.loom"
        ),
        GalleryEntry(
            id: "telegram-search",
            title: "Filtered Search",
            summary: "Search with media/links/files/voice filters, scopes, hashtags, local chats, and cursor pagination",
            resource: "telegram.search",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.search.loom"
        ),
        GalleryEntry(
            id: "telegram-inbox",
            title: "Pinned, Mentions & Inbox",
            summary: "Read-only unseen counters, pinned messages, unread mentions, unseen reactions, and unread chats",
            resource: "telegram.inbox",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.inbox.loom"
        ),
        GalleryEntry(
            id: "telegram-folders",
            title: "Folders & Filtered Chats",
            summary: "Live folder tabs, chat predicates, cursor pagination, folder updates, and communities",
            resource: "telegram.folders",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.folders.loom"
        ),
        GalleryEntry(
            id: "telegram-profile-members",
            title: "Peer Profile & Members",
            summary: "Live peer info card, presence, photos, common chats, and role-filtered member search",
            resource: "telegram.profile-members",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.profile-members.loom"
        ),
        GalleryEntry(
            id: "telegram-media-gallery",
            title: "Shared Media Gallery",
            summary: "LazyGrid shared media gallery per chat with category counts, albums, and pagination",
            resource: "telegram.media-gallery",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.media-gallery.loom"
        ),
        GalleryEntry(
            id: "telegram-forums",
            title: "Forum Topics & Threads",
            summary: "Forum topics, pinned topics, topic search, paginated thread replies, boosts, and send-as peers",
            resource: "telegram.forums",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.forums.loom"
        ),
        GalleryEntry(
            id: "telegram-channels-feed",
            title: "Channels & Feed Discovery",
            summary: "Administered channels, recommendations, channel ID lookup, interests, and feed post search",
            resource: "telegram.channels-feed",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.channels-feed.loom"
        ),
        GalleryEntry(
            id: "telegram-stickers-search",
            title: "Sticker, Emoji & GIF Search",
            summary: "Progressive sticker/emoji search, paginated GIF grid, emoji categories, and saved/recent shelves",
            resource: "telegram.stickers-search",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.stickers-search.loom"
        ),
        GalleryEntry(
            id: "telegram-sticker-packs",
            title: "Sticker & Emoji Packs",
            summary: "Featured, owned, archived, installed, and remote sticker/emoji pack explorer",
            resource: "telegram.sticker-packs",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.sticker-packs.loom"
        ),
        GalleryEntry(
            id: "telegram-sticker-tools",
            title: "Peer Packs & Reactions",
            summary: "Peer sticker/emoji packs, inline file resolution, pack-name validation, reactions, and message effects",
            resource: "telegram.sticker-tools",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.sticker-tools.loom"
        ),
        GalleryEntry(
            id: "telegram-stories",
            title: "Stories Viewer List",
            summary: "Live story subscriptions, unseen rings, active/pinned/archive viewer lists, and exported story links",
            resource: "telegram.stories",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.stories.loom"
        ),
        GalleryEntry(
            id: "telegram-story-uploads",
            title: "Story Upload Monitor",
            summary: "Live pending story uploads, per-peer progress bars, completion events, and stable-ID lookup",
            resource: "telegram.story-uploads",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.story-uploads.loom"
        ),
        GalleryEntry(
            id: "telegram-gifts-stars",
            title: "Gifts & Stars Balance",
            summary: "Live Stars balance counter, Star Gift catalog grid, peer profile gifts, and collectible traits",
            resource: "telegram.gifts-stars",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.gifts-stars.loom"
        ),
        GalleryEntry(
            id: "telegram-calls",
            title: "Calls History",
            summary: "All/missed call history with cursor pagination, live group call banner, and server clock",
            resource: "telegram.calls",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.calls.loom"
        ),
        GalleryEntry(
            id: "telegram-saved-tags",
            title: "Saved Messages Tags",
            summary: "Live Saved Messages reaction tags, tag distribution PieChart, filtered notes, and saved peers",
            resource: "telegram.saved-tags",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.saved-tags.loom"
        ),
        GalleryEntry(
            id: "telegram-admin-stats",
            title: "Admin Statistics",
            summary: "canViewStats eligibility gate with channel, group, and message analytics plus native charts",
            resource: "telegram.admin-stats",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.admin-stats.loom"
        ),
        GalleryEntry(
            id: "telegram-link-resolver",
            title: "Link & Username Resolver",
            summary: "Resolve t.me message links, export links, check usernames, search remote peers, and deep links",
            resource: "telegram.link-resolver",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.link-resolver.loom"
        ),
        GalleryEntry(
            id: "telegram-contacts-bots",
            title: "Contacts, Presence & Bots",
            summary: "Live contact presence, close friends, top peers, bot commands, inline bots, and mini apps",
            resource: "telegram.contacts-bots",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.contacts-bots.loom"
        ),
        GalleryEntry(
            id: "telegram-themes-locale",
            title: "Themes & Localization",
            summary: "Chat themes, wallpapers, notification sounds, time zones, countries, and language packs",
            resource: "telegram.themes-locale",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.themes-locale.loom"
        ),
        GalleryEntry(
            id: "telegram-events-live",
            title: "Live Event Streams",
            summary: "Typed, filtered, coalesced, hidden-chat-safe background and foreground event streams",
            resource: "telegram.events-live",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.events-live.loom"
        ),
        GalleryEntry(
            id: "telegram-power-analytics",
            title: "Power Analytics & Threads",
            summary: "Off-main message stats, BM25 ranked search, context windows, thread trees, pagination window, and link previews",
            resource: "telegram.power-analytics",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.power-analytics.loom"
        ),
        GalleryEntry(
            id: "telegram-power-insights",
            title: "Power Insights & AI",
            summary: "Who reacted, read receipts, peer similarity, collectible usernames, boosts, translation, and summarization",
            resource: "telegram.power-insights",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.power-insights.loom"
        ),
        GalleryEntry(
            id: "telegram-unread-paging",
            title: "Unread Messages & Paging",
            summary: "Latest unread messages across chats, paged history and contacts, the add-on load-more pattern, quick replies and bot lists",
            resource: "telegram.unread-paging",
            subdirectory: "Pages",
            resourcePath: "Gallery/Pages/telegram.unread-paging.loom"
        ),
    ]

    public static let galleryPages: [TelegramReadDemoPage] = galleryEntries.compactMap { entry in
        guard let url = Bundle.module.url(forResource: entry.resource, withExtension: "loom", subdirectory: entry.subdirectory),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return TelegramReadDemoPage(
            id: entry.id,
            section: "Telegram",
            title: entry.title,
            summary: entry.summary,
            resourcePath: entry.resourcePath,
            source: source
        )
    }

    public static func galleryPage(_ id: String) -> TelegramReadDemoPage? {
        galleryPages.first { $0.id == id }
    }
}
