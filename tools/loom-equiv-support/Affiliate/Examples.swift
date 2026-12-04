import AffiliateFixture
import LoomCore
import LoomTelegram

private func program(_ peer: EnginePeer, commission: Int32 = 155, bonus: Int32 = 0, months: Int32 = .max,
                     revenue: StarsAmount = .zero, connection: AffiliateProgram.Connected? = nil) -> AffiliateProgram {
    AffiliateProgram(peer: peer, commission: commission, commission2: bonus, duration: months, date: 0, revenue: revenue, connected: connection)
}

func affiliateProgramExamples() -> [ScreenExample] {
    let target = Peer(99, "Recipient")
    let cases: [(String, Peer?, Peer, Int32, Int32, StarsAmount, String)] = [
        ("missing-target", nil, TelegramUser(1, "", subscribers: nil), 0, .max, .zero, "failed"),
        ("unknown-users", target, Peer(2, "Example Bot"), 5, .max, .zero, "failed"),
        ("joining", target, Peer(2, "Example Bot"), 5, .max, .zero, "connected"),
        ("zero-users", target, TelegramUser(3, "Example Bot", subscribers: 0), 10, 1, StarsAmount(value: 1, nanos: 0), "cancelled"),
        ("one-user", target, TelegramUser(4, FixtureDomain.strings[2], subscribers: 1), 55, 11, StarsAmount(value: 0, nanos: 1), "connected"),
        ("many-users", target, TelegramUser(5, FixtureDomain.strings[3], subscribers: 123_456), 205, 12, StarsAmount(value: 1, nanos: 500_000_000), "connected"),
        ("negative-fraction", target, TelegramUser(6, "Bot", subscribers: 12), 1, 13, StarsAmount(value: 0, nanos: -5_000_000), "cancelled"),
        ("fraction-rounds-to-whole", target, TelegramUser(7, "Bot", subscribers: 21), 999, 25, StarsAmount(value: 9, nanos: 999_999_999), "connected"),
        ("large-revenue", target, TelegramUser(8, "Bot", subscribers: .max), 0, 0, StarsAmount(value: .max, nanos: 1), "connected"),
    ]
    return [ScreenExample(name: "loading", functions: ["affiliateProgram.programPreview": .null])] + cases.map {
        name, target, bot, commission, months, revenue, status in
        ScreenExample(name: name, state: ["joining": .bool(name == "joining")],
                      events: ["join": [], "joinFinished": [.string(status)]], observedSlots: ["joining"], makeLibrary: { _ in
            let library = affiliatePreview(program(bot, commission: commission, months: months, revenue: revenue), target: target)
            library.implementAction("affiliateProgram.join") { args, call in
                call.send(args[0].text, [.string(status)])
            }
            return LoomLibraries.standard.merged(with: library)
        })
    }
}

func affiliateLinkExamples() -> [ScreenExample] {
    let account = Peer(10, "Account")
    let channel = Peer(11, FixtureDomain.strings[3])
    let long = Peer(12, FixtureDomain.strings[2] + " {commission} {bot}")
    let url = "https://t.me/bot?start=sample"
    let splitSurrogate = String(repeating: "a", count: 16_383) + "😀tail"
    let splitCluster = String(repeating: "a", count: 16_383) + "e\u{0301}tail"
    let cases: [(String, Peer?, [Peer], Peer, Int32, String?, Int64)] = [
        ("missing-link", account, [channel], long, 6, nil, 0),
        ("missing-recipient", nil, [channel], channel, .max, url, 5),
        ("zero-participants", account, [], channel, .max, url, 0),
        ("one-participant", account, [account], long, 1, url, 1),
        ("many-participants", account, [account, channel, long], long, 12, url, 21),
        ("connecting", account, [account, channel], channel, 6, url, 2),
        ("partial-year", channel, [account, channel], channel, 13, url, 2),
        ("two-years", channel, [account], long, 24, url, 2),
        ("empty-link", account, [account, channel], long, 0, "", 0),
        ("utf16-surrogate", account, [], channel, 6, splitSurrogate, 1),
        ("utf16-combining-mark", account, [], channel, 6, splitCluster, 1),
    ]
    return [ScreenExample(name: "loading", functions: ["affiliateLink.recipients": .null])] + cases.map {
        name, initial, choices, bot, months, url, participants in
        var state = AffiliateLinkFixture.state(program: program(bot, months: months, connection: url.map {
            AffiliateProgram.Connected(url: $0, revenue: 0, participants: participants)
        }))
        state["connecting"] = .bool(name == "connecting")
        return ScreenExample(name: name, state: state, events: [
            "recipientPicked": [.string("11")],
            "recipientConnected": [.null, .null],
            "copy": [],
        ], presentationFunctions: ["affiliateLink.displayLink", "affiliateLink.linkText", "affiliateLink.replacePlaceholder"],
           observedSlots: ["connecting", "link", "selected"], makeLibrary: { _ in
            let library = AffiliateLinkFixture.library(initial: initial, choices: choices)
            library.implementAction("affiliateLink.connect") { args, call in
                call.send(args[0].text, [
                    .record(["id": args[1], "title": .string(FixtureDomain.strings[3]), "avatar": .string("peer:11")]),
                    .record(["url": .string("https://t.me/bot?start=new"), "participants": .int(1)]),
                ])
            }
            return LoomLibraries.standard.merged(with: library)
        })
    }
}

func affiliateProgramsExamples() -> [ScreenExample] {
    let first = Peer(101, "Example Bot")
    let second = Peer(102, FixtureDomain.strings[2])
    let third = Peer(103, FixtureDomain.strings[3])
    let joined = program(first, connection: .init(url: "https://t.me/first", revenue: 0, participants: 0))
    let duplicate = program(first, connection: .init(url: "https://t.me/second", revenue: 0, participants: 2))
    let emptyURL = program(third, connection: .init(url: "", revenue: 0, participants: 0))
    let unjoined = program(Peer(104, ""), commission: 0, months: 0)
    let suggestions = [
        program(third, commission: 52, bonus: 5, months: 13),
        program(first, commission: 60, months: .max),
        program(second, commission: 10, months: 1),
        unjoined,
    ]
    let all = ["profitability": suggestions, "revenue": Array(suggestions.reversed()), "date": [suggestions[1]]]
    let cases: [(String, [AffiliateProgram], [String: [AffiliateProgram]], Set<PeerId>, String, Bool)] = [
        ("empty", [], [:], [], "profitability", false),
        ("loaded-empty", [], ["profitability": [], "revenue": [], "date": []], [], "profitability", false),
        ("one", [], ["profitability": [suggestions[0]]], [], "profitability", false),
        ("many", [joined, duplicate, emptyURL, unjoined], all, [], "profitability", false),
        ("hidden-connected", [joined], all, [PeerId(101)], "profitability", false),
        ("newest", [joined], all, [], "date", false),
        ("revenue", [joined], all, [], "revenue", false),
        ("unknown-sort", [joined], all, [], "unknown", false),
        ("demo", [joined], all, [], "profitability", true),
    ]
    return cases.map { name, connected, suggested, hidden, sort, demo in
        ScreenExample(name: name, state: ["sort": .string(sort), "onlyDemo": .bool(demo)], events: [
            "sorted": [.string("revenue")],
            "loadMore": [.string("list")],
            "programMenu": [.string("101"), .string("connected:https://t.me/first")],
            "programAction": [.record(["action": .string("copy"), "linkId": .string("connected:https://t.me/first")])],
            "leaveConfirmed": [],
        ], orderedTapTargets: true, observedSlots: ["sort", "leaving"], makeLibrary: { _ in
            let library = LoomTelegramLibraries.registry().merged(with: AffiliateProgramsFixture.library(connected: connected, suggested: suggested, hidden: hidden))
            library.implementAction("affiliate.copyLink") { args, call in call.send(args[1].text, []) }
            library.implementAction("ui.confirm") { args, call in call.send(args[0].text, []) }
            return LoomLibraries.standard.merged(with: library)
        })
    }
}
