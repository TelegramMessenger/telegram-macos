import Foundation
import Localization

enum L {
    enum appearanceSettings {
        static var dockIcon: String { Localization.translate(key: "AppearanceSettings.DockIcon", hash: 0xd213ed5159b7b7e5) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
        static var filterArchive: String { Localization.translate(key: "ChatList.Filter.Archive", hash: 0x3dcf490d5a09d52b) }
        static var filterBots: String { Localization.translate(key: "ChatList.Filter.Bots", hash: 0x985d2b060c18757b) }
        static var filterChannels: String { Localization.translate(key: "ChatList.Filter.Channels", hash: 0xedf1ec31eeccbe72) }
        static var filterContacts: String { Localization.translate(key: "ChatList.Filter.Contacts", hash: 0xf19539a2071e3415) }
        static var filterExistingChats: String { Localization.translate(key: "ChatList.Filter.ExistingChats", hash: 0x482a14cf8f9ddc3a) }
        static var filterGroups: String { Localization.translate(key: "ChatList.Filter.Groups", hash: 0x2e6880b42a5391f3) }
        static var filterMiniApps: String { Localization.translate(key: "ChatList.Filter.MiniApps", hash: 0xb39d43ff63889671) }
        static var filterMutedChats: String { Localization.translate(key: "ChatList.Filter.MutedChats", hash: 0xa091afd4ca35590a) }
        static var filterNewChats: String { Localization.translate(key: "ChatList.Filter.NewChats", hash: 0xd9b5e724beae1c2d) }
        static var filterNonContacts: String { Localization.translate(key: "ChatList.Filter.NonContacts", hash: 0x6362fc2b6427f364) }
        static var filterPremiumUsers: String { Localization.translate(key: "ChatList.Filter.PremiumUsers", hash: 0xdc83e385e43f9721) }
        static var filterReadChats: String { Localization.translate(key: "ChatList.Filter.ReadChats", hash: 0xe2f7debcbc51fda1) }
    }

    enum emptyChat {
        static var appIcon: String { Localization.translate(key: "EmptyChat.AppIcon", hash: 0x86c4a2d0c0beee07) }
        static var appIconDesc: String { Localization.translate(key: "EmptyChat.AppIcon.Desc", hash: 0x1a235f3d1dee2b2a) }
        static var appIconShuffle: String { Localization.translate(key: "EmptyChat.AppIcon.Shuffle", hash: 0x43732f27ff406441) }
        static var appearance: String { Localization.translate(key: "EmptyChat.Appearance", hash: 0x356c6ce99132cbbe) }
        static var appearanceChatMode: String { Localization.translate(key: "EmptyChat.Appearance.ChatMode", hash: 0xf7d35ef15639b1ff) }
        static var appearanceColorful: String { Localization.translate(key: "EmptyChat.Appearance.Colorful", hash: 0x1072ed643d3c794c) }
        static var appearanceDark: String { Localization.translate(key: "EmptyChat.Appearance.Dark", hash: 0x109f4706b1f1805e) }
        static var appearanceDesc: String { Localization.translate(key: "EmptyChat.Appearance.Desc", hash: 0xb48d425e6801514e) }
        static var appearanceLight: String { Localization.translate(key: "EmptyChat.Appearance.Light", hash: 0x60fa81f34c7a02f7) }
        static var appearanceMin: String { Localization.translate(key: "EmptyChat.Appearance.Min", hash: 0xdad43b063b8606c0) }
        static var appearanceSystem: String { Localization.translate(key: "EmptyChat.Appearance.System", hash: 0x040852f9277462b1) }
        static var navigationNext: String { Localization.translate(key: "EmptyChat.Navigation.Next", hash: 0x9c23ff72aeb04ff7) }
        static var navigationPrev: String { Localization.translate(key: "EmptyChat.Navigation.Prev", hash: 0xf4a55d1849163df3) }
        static var stickers: String { Localization.translate(key: "EmptyChat.Stickers", hash: 0xbfd30996701362fe) }
        static var stickersAllSets: String { Localization.translate(key: "EmptyChat.Stickers.AllSets", hash: 0x4b32f1537257531d) }
        static var stickersMySets: String { Localization.translate(key: "EmptyChat.Stickers.MySets", hash: 0xfe0a510e4d26632f) }
        static var stickersNone: String { Localization.translate(key: "EmptyChat.Stickers.None", hash: 0x97d5cac1080326d1) }
        static var stickersTrending: String { Localization.translate(key: "EmptyChat.Stickers.Trending", hash: 0x853efe0942132cf4) }
    }

    enum emptyPeer {
        static var description: String { Localization.translate(key: "EmptyPeer.Description", hash: 0xa6bfa2d1a8459708) }
    }

    enum hiddenChats {
        static var phraseTitle: String { Localization.translate(key: "HiddenChats.Phrase.Title", hash: 0xcdb8844b17795a7f) }
        static var widgetAddChats: String { Localization.translate(key: "HiddenChats.Widget.AddChats", hash: 0xfce84c76a17f6b8d) }
        static var widgetCallsText: String { Localization.translate(key: "HiddenChats.Widget.CallsText", hash: 0xa0119c5ab4dc95b2) }
        static var widgetCallsTitle: String { Localization.translate(key: "HiddenChats.Widget.CallsTitle", hash: 0xeb716e2252812e70) }
        static var widgetCloseText: String { Localization.translate(key: "HiddenChats.Widget.CloseText", hash: 0x660a0f5b70b9ee02) }
        static var widgetCloseTitle: String { Localization.translate(key: "HiddenChats.Widget.CloseTitle", hash: 0x1d8a9d89ee33bda7) }
        static var widgetHiddenText: String { Localization.translate(key: "HiddenChats.Widget.HiddenText", hash: 0x4fa233731443770d) }
        static var widgetHiddenTitle: String { Localization.translate(key: "HiddenChats.Widget.HiddenTitle", hash: 0xbffa01c6a5137429) }
        static var widgetHowSafe: String { Localization.translate(key: "HiddenChats.Widget.HowSafe", hash: 0xb9606314c4006048) }
        static var widgetLeave: String { Localization.translate(key: "HiddenChats.Widget.Leave", hash: 0x7f35c86a6d5c8f0a) }
        static var widgetPhraseText: String { Localization.translate(key: "HiddenChats.Widget.PhraseText", hash: 0xe4f051911374596b) }
        static var widgetPhraseTitle: String { Localization.translate(key: "HiddenChats.Widget.PhraseTitle", hash: 0x608da894398e5a3b) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var reportStory: String { Localization.translate(key: "Peer.ReportStory", hash: 0xee11e438f93230e7) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonShowTips: String { Localization.translate(key: "VoiceOver.Common.ShowTips", hash: 0x8508a573f24ddc90) }
    }

    enum widged {
        static var stickersInfoText: String { Localization.translate(key: "Widged.Stickers.InfoText", hash: 0x2cb29dc1904aeec9) }
    }

    enum widget {
        static var recentDesc: String { Localization.translate(key: "Widget.Recent.Desc", hash: 0xa68cc2584825dfc3) }
        static var recentTitle: String { Localization.translate(key: "Widget.Recent.Title", hash: 0x55dc82e9aa2727ca) }
    }
}
