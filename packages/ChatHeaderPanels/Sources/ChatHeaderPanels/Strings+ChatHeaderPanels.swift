import Foundation
import Localization

enum L {
    enum chat {
        static var adWhatThis: String { Localization.translate(key: "Chat.Ad.WhatThis", hash: 0x3b819da3cce414de) }
        static var botAdAd: String { Localization.translate(key: "Chat.BotAd.Ad", hash: 0xe6c468850a9e7c34) }
        static var proxySponsoredCapDesc: String { Localization.translate(key: "Chat.ProxySponsored.CapDesc", hash: 0xd4b84582a8fe093b) }
        static var proxySponsoredCapTitle: String { Localization.translate(key: "Chat.ProxySponsored.CapTitle", hash: 0x6b1e3865c36c8147) }
        static var searchFrom: String { Localization.translate(key: "Chat.SearchFrom", hash: 0x99a196a4cefc6c79) }
    }

    enum psa {
        static var chatTitle: String { Localization.translate(key: "psa.chat.title", hash: 0xb9281d17b6750696) }
    }
}
