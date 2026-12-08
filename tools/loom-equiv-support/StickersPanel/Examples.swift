import LoomCore
import LoomTelegram
@testable import StickersPanelFixture

func stickersPanelExamples() -> [ScreenExample] {
    typealias Records = StickerPanelRecords
    let first = TelegramMediaFile(fileId: .init(id: 1), stickerText: "Cat", stickerReference: .id(id: 4, accessHash: 1))
    let wide = TelegramMediaFile(fileId: .init(id: 2), isPremiumSticker: true, dimensions: .init(width: 91, height: 23))
    let tall = TelegramMediaFile(fileId: .init(id: 3), isAnimatedSticker: true, dimensions: .init(width: 17, height: 51))
    let zero = TelegramMediaFile(fileId: .init(id: 4), dimensions: .init(width: 0, height: 13))
    let other = TelegramMediaFile(fileId: .init(id: 5), isStaticSticker: false)
    let groups = [
        Group(id: 7, kind: .generic, title: "Cats", identifiers: ["a", "b"]),
        Group(id: 8, kind: .greeting, title: "Hello", identifiers: ["hello"]),
        Group(id: 9, kind: .premium, title: "Premium", identifiers: ["ignored"]),
        Group(id: 10, kind: .greeting, title: "Another greeting"),
    ]

    func example(_ name: String, mode: EntertainmentViewControllerMode = .common, saved: [TelegramMediaFile?] = [],
                 recent: [TelegramMediaFile?] = [], installed: [Records.InstalledPack] = [],
                 specific: (PeerSpecificStickerPackData, Peer)? = nil, blocked: Bool = false, create: Bool = false,
                 groups: [Group] = [], featuredCount: Int = 0, loaded: Bool = true, noticeLimit: Int = 2, paidMessageStars: Int? = nil,
                 result: Value? = nil, state: [String: Value] = [:], events: [String: [Value]] = [:]) -> ScreenExample {
        var state = state
        state["mode"] = .string(mode.rawValue)
        state["canCreate"] = .bool(create)
        if case var .record(search)? = result {
            search["request"] = "cats"
            state["query"] = "cats"
            state["search"] = .record(search)
        }
        return ScreenExample(name: name, state: state, functions: [
            "stickerPanel.featured": Records.featured(count: featuredCount, loaded: loaded, unread: true),
            "stickerPanel.categories": .list(Records.categories(groups, mode: mode)),
            "stickerPanel.chat": Records.chat(stars: paidMessageStars), "stickerPanel.released": false,
            "stickerPanel.topSection": "", "account.isPremium": false,
        ], events: events, presentationFunctions: ["stickerPanel.rows"], makeLibrary: { observations in
            let library = LoomLibraries([LoomTelegramLibraries.stickerPanel])
            library.implementSource("stickerPanel.packs") { args, _, update in
                if args.first?.isTruthy == true {
                    let limit = args.dropFirst().first?.asInt ?? 20
                    update(Records.packs(saved: saved, recent: recent, installed: installed, specific: specific, blocked: blocked,
                                         mode: mode, canCreate: create && mode == .common, recentLimit: limit))
                }
                return {}
            }
            Records.installRows(library)
            installFavoriteNotice(library, context: NoticeContext(premiumLimits: .init(stickers_faved_limit_premium: noticeLimit), window: {
                observations.effect("showModalText", $0)
            }))
            return library
        })
    }

    func info(_ id: Int64, _ title: String, count: Int = 0) -> StickerPackCollectionInfo {
        StickerPackCollectionInfo(id: .init(id: id), title: title, count: count)
    }
    func specific(_ title: String, _ files: [TelegramMediaFile]) -> (PeerSpecificStickerPackData, Peer) {
        (PeerSpecificStickerPackData(packInfo: (info(17, title), files.map(StickerPackItem.init))), Peer())
    }
    let pack = Records.pack(info(9, ""), files: [first, tall, wide])
    let emptyPack = Records.pack(info(10, "Empty"), files: [])
    var examples = [
        example("Empty"),
        example("Favorite limit", saved: [first], state: ["picked": ["id": "2", "media": "stickerPanel:c:recent:2"]],
                events: ["cellMenuPicked": ["favorite"]]),
        example("Favorite limit changes before the notice", saved: [first], noticeLimit: 43, state: ["picked": ["id": "2", "media": "stickerPanel:c:recent:2"]],
                events: ["cellMenuPicked": ["favorite"]]),
        example("Unknown entries and blocked premium", saved: [nil, wide], recent: [other, wide, nil],
                installed: [emptyPack, pack], specific: specific("", [wide, other]), blocked: true, create: true),
        example("Overlapping lists", saved: [wide, first, first], recent: [first, tall, wide, other],
                installed: [emptyPack, pack], specific: specific("Group", [wide, tall, zero]), create: true,
                featuredCount: 1, events: ["movePack": [0, 1]]),
        example("Create in group", recent: [nil], installed: [pack], specific: specific("", [first]), create: true),
        example("Create in installed pack", saved: [first], installed: [emptyPack, pack], create: true),
        example("Recent cap and multiple lines", recent: (0..<22).map { TelegramMediaFile(fileId: .init(id: Int64(100 + $0))) },
                create: true),
        example("Intro categories", mode: .intro, installed: [pack], create: true, groups: groups, loaded: false),
        example("Avatar mode", mode: .selectAvatar, installed: [pack], groups: groups),
        example("Category order", groups: groups, loaded: false),
    ]
    let recentMenu: [String: [Value]] = ["cellMenu": [
        ["id": "recent", "kind": "recent", "installed": false], ["id": "1", "media": "stickerPanel:c:recent:1", "set": true, "premium": false],
    ]]
    examples.append(example("Schedule in a free chat", recent: [first], events: recentMenu))
    examples.append(example("Paid chat with zero stars", recent: [first], paidMessageStars: 0, events: recentMenu))
    examples.append(example("Paid chat", recent: [first], paidMessageStars: 5, events: recentMenu))
    for (index, title) in FixtureDomain.strings.enumerated() {
        examples.append(example("Pack titles " + String(index), installed: [Records.pack(info(9, title), files: [wide])],
                                specific: specific(title, [tall])))
    }
    for count in FixtureDomain.pluralCounts {
        let packInfo = info(9, count == 0 ? "" : "Cats", count: count)
        let found = FoundStickerSets(infos: [(packInfo.id, packInfo, 0, count == 1), (packInfo.id, packInfo, 0, false)], entries:
            [wide, tall, zero, first, other, TelegramMediaFile(fileId: .init(id: 99))].map {
                .init(index: .init(collectionId: packInfo.id), item: StickerPackItem(file: $0))
            })
        func result(_ mode: EntertainmentViewControllerMode) -> Value {
            Records.search(sets: found, related: [wide, first, tall, first].map(FoundStickerItem.init),
                           premium: [wide, tall], mode: mode)
        }
        examples.append(example("Found " + String(count), result: result(.common)))
        if count == 1 {
            examples.append(example("Standalone search", mode: .stories, result: result(.stories)))
        }
    }
    for loading in FixtureDomain.booleans {
        let result = Records.search(sets: FoundStickerSets(), relatedFinal: !loading)
        examples.append(example(loading ? "Loading" : "Empty search", result: result))
    }
    let previousResult = Records.search(sets: FoundStickerSets(), related: [FoundStickerItem(file: first)])
    let nextResult = Records.search(sets: FoundStickerSets(), related: [FoundStickerItem(file: tall)])
    let unmatched = FoundStickerSets(entries: [.init(index: .init(collectionId: .init(id: 77)), item: "Unknown")])
    examples += [
        example("Updated results for the same query", result: previousResult, events: ["searched": [0, nextResult]]),
        example("Stale results for a previous query", result: previousResult, events: ["searched": [-1, nextResult]]),
        example("Pending with unmatched entries", result: Records.search(sets: unmatched, remoteReady: false)),
        example("Final category without remote sets", result: Records.search(sets: FoundStickerSets(), categorySearch: true, remoteReady: false)),
        example("Pending standalone with unused premium", mode: .intro,
                result: Records.search(sets: FoundStickerSets(), premium: [wide], relatedFinal: false, mode: .intro)),
        example("Greeting shares its ID", mode: .intro, groups: [groups[0], Group(id: 7, kind: .greeting, title: "Hello", identifiers: ["hello"])],
                state: ["query": "typed"], events: ["selectCategory": ["7"]]),
    ]
    return examples
}
