import LoomCore
@testable import PreviewGiftFixture

func previewGiftExamples() -> [ScreenExample] {
    func example(_ name: String, _ option: PreviewGiftSource, state: [String: Value] = [:],
                 events: [String: [Value]] = [:], configure: (inout PreviewInput) -> Void = { _ in }) -> ScreenExample {
        var input = PreviewInput(option: option)
        configure(&input)
        var actions: [String: [Value]] = ["primary": [], "rightButton": [], "countPicked": [10]]
        actions.merge(events) { _, value in value }
        return ScreenExample(name: name, state: state, functions: [
            "time.now": 100, "giftPreview.badgeShape": [:],
            "giftPreview.wishPreview": ["spans": [], "textWidth": 0, "textHeight": 0, "bubbleWidth": 42, "bubbleHeight": 36, "accessibility": ""],
            "giftPreview.premiumDraftSpans": []
        ], events: actions, identifiesUnnamedTapsByPath: true, presentationFunctions: [
            "giftPreview.upgradeInfoSpans", "giftPreview.auctionDroppedSpans", "giftPreview.balanceSpans",
            "giftPreview.appendEmoji", "giftPreview.formatTimer", "giftPreview.isEmojiFileId", "giftPreview.captions",
            "format.number"
        ], observedSlots: ["button", "countButton", "titleKey", "auctionClosed", "messageText", "messageEntities"],
        makeInitialState: { GiftPreview.initialState(input) }, makeLibrary: { _ in GiftPreview.fixture(input) })
    }

    func star(_ gift: GenericGift?) -> PreviewGiftSource {
        .starGift(StarOption(native: NativeGift(generic: gift)))
    }
    func auction(_ name: String, drop: Int32, left: Int32, round: Int32, rounds: Int32, next: Int32) -> ScreenExample {
        example(name, star(GenericGift(availability: Availability(remains: 0, total: 0), isAuction: true, auctionGiftsPerRound: drop))) {
            $0.auction = .ongoing(0, 0, 0, 0, 0, 0, next, left, round, rounds, 0, 0)
        }
    }

    let markdownName = "**Alice** [Me](link) 😃"
    let rtlName = String(repeating: "\u{05D0}\u{05D1}\u{05D2} ", count: 32) + "🪷"
    let zero = Availability(remains: 0, total: 0, minResaleStars: 0, resale: 0)
    let one = Availability(remains: 1, total: 1)
    let many = Availability(remains: 25, total: 1234, minResaleStars: 1, resale: 12)
    var examples = [
        example("unknown-gift-no-balance", star(nil)) {
            $0.balance = nil
            $0.peer.displayTitle = ""
        },
        example("empty-inventory-paid-message", star(GenericGift(availability: zero, upgradeStars: 0, perUserLimit: PerUserLimit(remains: 0)))) {
            $0.fee = StarsAmount(value: 0)
            $0.author = EnginePeer(addressName: nil)
            $0.reducedMotion = true
        },
        example("one-remaining-self", star(GenericGift(availability: one, upgradeStars: 5))) {
            $0.peer = $0.myPeer
            $0.dark = true
        },
        example("missing-account-peer", star(GenericGift(upgradeStars: 5))) { $0.myPeer = $0.peer },
        example("limited-upgrade", star(GenericGift(availability: many, upgradeStars: 25)), state: ["includeUpgrade": true, "count": 3]) {
            $0.peer.displayTitle = markdownName
            $0.author = EnginePeer(addressName: "maker")
        },
        example("premium-required-channel", star(GenericGift(availability: many, upgradeStars: 10, flags: [.requiresPremium]))) {
            $0.disallowed = [.unique]
            $0.peer = EnginePeer(displayTitle: rtlName, compactDisplayTitle: rtlName, isChannel: true)
            $0.glass = true
            $0.lite = true
            $0.balance = StarsAmount(value: 0)
        },
        example("emoji-exact-limit", star(GenericGift()), state: ["messageText": "A🪷"],
                events: ["emojiPicked": ["🎉", "9223372036854775807"], "input": ["message", "\n\nA🪷\n\n\nB", [["type": "bold", "offset": 2, "length": 3]]]]) {
            $0.appConfiguration.data = ["stargifts_message_length_max": 5.0]
        },
        example("emoji-over-limit", star(GenericGift()), state: ["messageText": "A🪷"],
                events: ["emojiPicked": ["🎉", .null]]) { $0.appConfiguration.data = ["stargifts_message_length_max": 4.0] },
        example("emoji-invalid-id", star(GenericGift()), events: ["emojiPicked": ["🎉", " 7"]]),
        example("auction-pending", star(GenericGift(availability: many, isAuction: true, auctionGiftsPerRound: 1))),
        example("auction-finished", star(GenericGift(isAuction: true))) { $0.auction = .finished },
        auction("auction-one", drop: 1, left: 1, round: 1, rounds: 1, next: 100),
        auction("auction-many", drop: 6, left: 12, round: 1, rounds: 10, next: 109),
        auction("auction-expired", drop: 0, left: 0, round: 1, rounds: 2, next: 90),
        auction("auction-hours", drop: 1, left: 2, round: 1, rounds: 2, next: 4000),
        auction("auction-day", drop: 1, left: 0, round: 1, rounds: 2, next: 86500),
        auction("auction-week", drop: 1, left: 1, round: 1, rounds: 2, next: 604900),
        auction("auction-month", drop: 1, left: 1, round: 1, rounds: 2, next: 2592100),
        auction("auction-year", drop: 1, left: 1, round: 1, rounds: 2, next: 31104100)
    ]
    for (name, total) in [("below-thousand", 999), ("thousand", 1000), ("million", 1_234_567), ("maximum", Int(Int32.max))] {
        examples.append(example(name, star(GenericGift(availability: Availability(remains: 0, total: Int32(total))))))
    }
    for months: Int32 in [0, 1, 3, 12, 24, 25] {
        let product = PremiumOption(months: months)
        examples.append(example("premium-\(months)", .premium(product, months == 0 ? nil : product),
                                state: ["payWithStars": .bool(months > 0)]) {
            $0.balance = StarsAmount(value: months == 3 ? 1 : 100, nanos: months == 12 ? 125_000_000 : 0)
            $0.fee = StarsAmount(value: 5)
        })
    }
    return examples
}
