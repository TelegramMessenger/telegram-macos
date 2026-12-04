import LoomCore
import PremiumFixture

func premiumExamples() -> [ScreenExample] {
    let peers: [(String, EnginePeer)] = FixtureDomain.strings.enumerated().map { index, name in
        ("name-\(index)", .user(TelegramUser(firstName: name, lastName: name.isEmpty ? nil : "Surname")))
    } + [
        ("last-name", .user(TelegramUser(firstName: "", lastName: "Surname", phone: "12345"))),
        ("no-first-name", .user(TelegramUser(firstName: nil, lastName: "Surname"))),
        ("phone-only", .user(TelegramUser(firstName: nil, phone: "12345"))),
        ("no-fields", .user(TelegramUser(firstName: nil))),
        ("empty-fields", .user(TelegramUser(firstName: "", lastName: "", phone: ""))),
        ("anonymous", .user(TelegramUser(firstName: "Ignored", lastName: "Name", phone: "12345", anonymous: true))),
        ("group", .legacyGroup(TelegramGroup(title: "Group"))),
        ("empty-group", .legacyGroup(TelegramGroup(title: ""))),
        ("channel", .channel(TelegramChannel(title: "Channel"))),
        ("community", .community(TelegramCommunity(title: FixtureDomain.strings[3]))),
        ("secret-chat", .secretChat(TelegramSecretChat())),
    ]
    return FixtureDomain.product(FixtureDomain.booleans, peers).flatMap { read, peer in
        FixtureDomain.product(FixtureDomain.booleans, FixtureDomain.booleans).map { submitted, shimmer in
            ScreenExample(name: "read-\(read)-\(peer.0)-submitted-\(submitted)-shimmer-\(shimmer)",
                          state: privacyState(peer: peer.1, readTime: read, submitted: submitted, shimmer: shimmer),
                          makeLibrary: { log in
                let (library, finish) = privacyFixture { [weak log] name, args in log?.effect(name, args) }
                log.finish = finish
                return library
            })
        }
    }
}
