import Foundation
import Localization

enum L {
    enum chat {
        static func searchCount(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.SearchCount", hash: 0x6e3fddac3863ea42, [p1, p2]) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum instantPage {
        static func relatedArticleAuthorAndDateTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "InstantPage.RelatedArticleAuthorAndDateTitle", hash: 0xe0d58119dc335a03, [p1, p2]) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedWebEmbeds: String { Localization.translate(key: "Lockdown.Blocked.WebEmbeds", hash: 0xc61b92cf979d5fed) }
    }

    enum pageFind {
        static var noResults: String { Localization.translate(key: "PageFind.NoResults", hash: 0x28dd1b15f77c2be6) }
        static var unavailable: String { Localization.translate(key: "PageFind.Unavailable", hash: 0xbe849a2d83f473cc) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonCancelDownload: String { Localization.translate(key: "VoiceOver.Common.CancelDownload", hash: 0xd72b7328e2066b58) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonDownload: String { Localization.translate(key: "VoiceOver.Common.Download", hash: 0x5f68edcf508bd044) }
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonOpenInSafari: String { Localization.translate(key: "VoiceOver.Common.OpenInSafari", hash: 0xba78c42a7c3f8234) }
        static var commonOptions: String { Localization.translate(key: "VoiceOver.Common.Options", hash: 0xe98848e19e09cbd9) }
        static func commonPageOf(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "VoiceOver.Common.PageOf", hash: 0x7e072d437008ff2a, [p1, p2]) }
        static var commonPause: String { Localization.translate(key: "VoiceOver.Common.Pause", hash: 0x7d79834c965487b8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonPlaybackPosition: String { Localization.translate(key: "VoiceOver.Common.PlaybackPosition", hash: 0x8e12d421c098b79d) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}
