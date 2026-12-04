import LoomCore
@testable import FragmentCollectibleFixture

func fragmentCollectibleExamples() -> [ScreenExample] {
    func example(_ name: String, subject: String, phone: Bool = false, formatted: String? = nil,
                 peer: EnginePeer? = .user(TelegramUser("Pavel", "Durov")), url: String = "https://fragment.com/sample",
                 date: String = "Oct 27, 2022", crypto: String = "1,000.1234", fiat: String = "$1,500") -> ScreenExample {
        let type: CollectibleData.Subject = phone ? .phoneNumber(.init(phoneNumber: subject)) : .username(.init(username: subject))
        let data = CollectibleData(peer: peer, subject: type,
                                   collectibleItemInfo: .init(date: date, crypto: crypto, fiat: fiat, url: url))
        return ScreenExample(name: name, events: ["primary": []], observedSlots: ["submitted"], makeLibrary: { _ in
            collectibleFixtureLibrary(data: data, context: .init(formattedPhone: formatted))
        })
    }

    return [
        ScreenExample(name: "loading", functions: ["collectible.info": ["ready": false]], events: ["primary": []]),
        example("username", subject: "durov"),
        example("phone", subject: "88801234567", phone: true, formatted: "+888 0123 4567"),
        example("phone-format-unavailable", subject: "88801234567", phone: true),
        example("empty-username", subject: "", peer: .user(TelegramUser(""))),
        example("empty-formatted-phone", subject: "88801234567", phone: true, formatted: ""),
        example("unknown-peer", subject: "durov", peer: nil),
        example("unknown-peer-and-empty-url", subject: "durov", peer: nil, url: ""),
        example("empty-url", subject: "durov", url: ""),
        example("zero-prices", subject: "durov", crypto: "0", fiat: "$0"),
        example("long-names", subject: String(repeating: "username", count: 9), peer: .user(TelegramUser(FixtureDomain.strings[2]))),
        example("rtl-names", subject: "اسم_المستخدم", peer: .user(TelegramUser(FixtureDomain.strings[3])), date: "٢٧ أكتوبر ٢٠٢٢", fiat: "١٬٥٠٠٫٠٠ ج.م."),
        example("deleted-user", subject: "durov", peer: .user(TelegramUser(nil, phone: "88801234567"))),
        example("hidden-author", subject: "durov", peer: .user(TelegramUser("Hidden", "Author", anonymous: true))),
        example("last-name-only", subject: "durov", peer: .user(TelegramUser(nil, "Durov"))),
        example("phone-name-fallback", subject: "durov", peer: .user(TelegramUser(nil, "", phone: "+888 0123 4567"))),
        example("two-empty-names", subject: "durov", peer: .user(TelegramUser("", "", phone: "88801234567"))),
        example("empty-first-name-with-last-name", subject: "durov", peer: .user(TelegramUser("", "Durov"))),
        example("group-title", subject: "durov", peer: .legacyGroup(TelegramGroup("Group One"))),
        example("empty-channel-title", subject: "durov", peer: .channel(TelegramChannel(""))),
        example("community-title", subject: "durov", peer: .community(TelegramCommunity(FixtureDomain.strings[3]))),
        example("secret-chat-title", subject: "durov", peer: .secretChat),
    ]
}
