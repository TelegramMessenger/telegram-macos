import Foundation
import Localization

enum L {
    enum chatList {
        static var monoforumTabBarList: String { Localization.translate(key: "ChatList.Monoforum.TabBar.List", hash: 0x8e04acd39961c974) }
        static var monoforumTabBarTabs: String { Localization.translate(key: "ChatList.Monoforum.TabBar.Tabs", hash: 0x13c0ac34bad4fa1c) }
    }

    enum customEmoji {
        static var premiumAlert: String { Localization.translate(key: "CustomEmoji.PremiumAlert", hash: 0x7a785608c660fc14) }
    }

    enum forumSettings {
        static var displayAs: String { Localization.translate(key: "ForumSettings.DisplayAs", hash: 0xb9c69ea3ca771821) }
        static var displayAsInfo: String { Localization.translate(key: "ForumSettings.DisplayAs.Info", hash: 0xdc8f17f686f70e83) }
        static var enable: String { Localization.translate(key: "ForumSettings.Enable", hash: 0x8af4ead808da566f) }
        static var title: String { Localization.translate(key: "ForumSettings.Title", hash: 0xec9965331e82fa34) }
        static var topicInfo: String { Localization.translate(key: "ForumSettings.TopicInfo", hash: 0xef70f89e701ab1d4) }
    }

    enum forumTopic {
        static var doneNew: String { Localization.translate(key: "ForumTopic.Done.New", hash: 0x9dee64f5ab27d3b1) }
        static var editGeneralInfo: String { Localization.translate(key: "ForumTopic.Edit.General.Info", hash: 0x78d04abea81f45ae) }
        static var editGeneralShow: String { Localization.translate(key: "ForumTopic.Edit.General.Show", hash: 0x23685b89851a2178) }
        static var editTopicIcon: String { Localization.translate(key: "ForumTopic.Edit.TopicIcon", hash: 0x7d9da3a5a0c6432f) }
        static var editTopicName: String { Localization.translate(key: "ForumTopic.Edit.TopicName", hash: 0x9b3283c8edbd6ea2) }
        static func errorCreate(_ p1: String) -> String { Localization.translate(key: "ForumTopic.Error.Create", hash: 0xe70ae39826e61338, [p1]) }
        static func errorEdit(_ p1: String) -> String { Localization.translate(key: "ForumTopic.Error.Edit", hash: 0xb3c043a5e4a8c614, [p1]) }
        static var namePlaceholder: String { Localization.translate(key: "ForumTopic.Name.Placeholder", hash: 0x6846c981a1c7568b) }
        static var newTopicIcon: String { Localization.translate(key: "ForumTopic.New.TopicIcon", hash: 0xe1e4cf1b2293183c) }
        static var newTopicName: String { Localization.translate(key: "ForumTopic.New.TopicName", hash: 0xe234e14fb9aa410e) }
        static var titleCreate: String { Localization.translate(key: "ForumTopic.Title.Create", hash: 0xdf1610aca497080f) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonNotSelected: String { Localization.translate(key: "VoiceOver.Common.NotSelected", hash: 0x268cc34a021ce27c) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var forumSidebar: String { Localization.translate(key: "VoiceOver.Forum.Sidebar", hash: 0x21013fc68e382232) }
    }
}
