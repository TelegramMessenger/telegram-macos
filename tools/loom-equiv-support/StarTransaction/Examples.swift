import LoomCore
import LoomTelegram
@testable import StarTransactionFixture

private func gift(_ gift: StarGift = .generic(.init(title: "Rose", upgradeStars: 0)), amount: Int64? = 42,
                  text: String? = nil, entities: [MessageTextEntity]? = nil, hidden: Bool = false, saved: Bool = false, converted: Bool = false,
                  profile: Bool = false, upgraded: Bool = false, hash: String? = nil, sender: Peer? = nil,
                  canUpgrade: Bool = false, number: Int32? = nil, refunded: Bool = false, upgradeStars: Int64? = nil) -> Star_TransactionPurpose {
    .starGift(gift: gift, convertStars: amount, text: text, entities: entities, nameHidden: hidden, savedToProfile: saved,
              converted: converted, fromProfile: profile, upgraded: upgraded, prepaidUpgradeHash: hash, transferStars: nil,
              canExportDate: nil, reference: nil, sender: sender, saverId: nil, canTransferDate: nil, canResaleDate: nil,
              dropOriginalDetailsStars: nil, canUpgrade: canUpgrade, number: number, isRefunded: refunded, canCraftAt: nil,
              craftChancePermille: nil, upgradeStars: upgradeStars)
}

func starTransactionExamples() -> [ScreenExample] {
    let long = String(repeating: "Avery ", count: 24) + "\u{2067}\u{05d0}\u{05d1}\u{05d2}\u{2069} **[Name](link)**"
    let mine = Peer(id: 1)
    let channel = Peer(id: 3, displayTitle: long, isChannel: true, groupAccess: .init(isCreator: true, canManageGifts: true))
    let generic = StarGift.generic(.init(title: long, availability: .init(), soldOut: .init(firstSale: 10, lastSale: 20), upgradeStars: 0))
    let unique = StarGift.unique(.init(title: long, attributes: [.model("Model", 1, .permille(25), 0), .other, .pattern("Pattern", 2, .rare), .backdrop("Backdrop", 0, 0, 0, 0, 0, .permille(0)),
        .model("Another", 1, .epic, 0), .pattern("Symbol", 2, .legendary), .pattern("", 3, .uncommon), .pattern("Whole", 4, .permille(100))]))
    var models: [(String, State)] = []
    func example(_ name: String, _ configure: (inout State) -> Void) {
        var state = State()
        configure(&state)
        models.append((name, state))
    }
    for (name, peer) in [("store", TransactionPeer.appStore), ("fragment", .fragment), ("play", .playMarket), ("bot", .premiumBot),
                         ("ads", .ads), ("unknown", .unsupported), ("peer", .peer(mine)), ("api", .apiLimitExtension)] {
        example(name) { $0.transaction.peer = peer }
    }
    example("empty") { $0.purpose = .unavailableGift }
    example("no-title") { $0.purpose = .gift; $0.author = Peer() }
    example("numbered-empty-title") { $0.purpose = gift(.generic(.init()), number: 0) }
    example("numbered-long-title") { $0.purpose = gift(generic, text: long, number: 9); $0.author = channel }
    example("giveaway") { $0.transaction.giveawayMessageId = MessageId(); $0.peer = channel; $0.author = Peer(addressName: "Museum") }
    example("auction") { $0.transaction.flags = [.isStarGiftAuctionBid, .isGift] }
    example("reaction") { $0.transaction.flags = [.isReaction]; $0.transaction.subscriptionPeriod = 86400; $0.peer = channel }
    for period: Int32 in [2592000, 604800, 86400, 0] {
        example("subscription-\(period)") { $0.transaction.subscriptionPeriod = period; $0.peer = mine }
    }
    example("commission") { $0.transaction.starrefCommissionPermille = 25; $0.peer = channel }
    example("referral") { $0.transaction.starrefCommissionPermille = 100; $0.transaction.starrefPeerId = 1; $0.starrefPeer = mine; $0.peer = channel }
    for count: Int32 in [0, 1, 15] {
        example("messages-\(count)") { $0.transaction.paidMessageCount = count; $0.transaction.starrefCommissionPermille = 25; $0.transaction.starrefPeerId = 1 }
    }
    example("media") { $0.transaction.media = [1]; $0.transaction.photo = 0 }
    example("paid-media") { $0.transaction.media = [1, TelegramMediaFile()]; $0.transaction.paidMessageId = MessageId(); $0.paidPeer = channel; $0.peer = mine }
    example("videos") { $0.transaction.media = [TelegramMediaFile(), TelegramMediaFile()] }
    example("single-video") { $0.transaction.media = [TelegramMediaFile()] }
    example("photos") { $0.transaction.media = [1, 2, 3] }
    example("broadcast") { $0.transaction.floodskipNumber = 6500 }
    example("premium") { $0.transaction.premiumGiftMonths = 6 }
    example("empty-description") { $0.transaction.description = ""; $0.transaction.title = ""; $0.peer = channel }
    example("rtl-description") { $0.transaction.description = "\n 🤡 " + long + " 🤡\n"; $0.transaction.flags = [.isRefund]; $0.transaction.id = long; $0.transaction.transactionUrl = long }
    example("fraction") { $0.transaction.count.amount = .init(value: 0, nanos: 234567890) }
    example("zero") { $0.transaction.count.amount.value = 0 }
    example("ton") { $0.transaction.peer = .unsupported; $0.transaction.count = .init(amount: .init(value: -2000000000), currency: .ton); $0.transaction.title = long }
    example("negative-fraction-ton") {
        $0.transaction.count = .init(amount: .init(value: 0, nanos: -1), currency: .ton)
        $0.transaction.flags = [.isPending]
    }
    example("ton-gift") { $0.purpose = .tonGift }
    example("currency-ton") { $0.currency = .ton }
    example("sold-out") { $0.purpose = .unavailableGift; $0.transaction.starGift = generic }
    example("resale") { $0.transaction.starGift = unique; $0.transaction.flags = [.isStarGiftResale]; $0.purpose = gift(unique); $0.peer = mine; $0.author = channel }
    example("resale-ton") { $0.transaction.starGift = unique; $0.purpose = gift(unique, profile: true); $0.transaction.flags = [.isStarGiftResale, .isRefund]; $0.transaction.count.currency = .ton }
    example("refund") { $0.purpose = gift(refunded: true); $0.transaction.flags = [.isRefund] }
    example("upgrade") { $0.purpose = gift(canUpgrade: true); $0.transaction.peer = .peer(mine) }
    example("free-upgrade") { $0.purpose = gift(generic, saved: true, canUpgrade: true, upgradeStars: 1); $0.transaction.starGift = generic; $0.transaction.peer = .peer(channel); $0.peer = channel }
    example("saved") { $0.purpose = gift(saved: true, sender: channel); $0.transaction.peer = .peer(mine) }
    example("hidden") { $0.purpose = gift(hidden: true); $0.transaction.peer = .peer(mine) }
    example("converted") { $0.purpose = gift(converted: true, sender: channel); $0.transaction.peer = .peer(channel) }
    example("profile") { $0.purpose = gift(profile: true); $0.author = Peer(addressName: ""); $0.peer = Peer(id: 777000) }
    example("no-conversion") { $0.purpose = gift(amount: nil); $0.transaction.peer = .peer(mine) }
    example("outgoing") { $0.purpose = gift(); $0.transaction.count.amount.value = -100; $0.transaction.peer = .peer(channel) }
    example("upgraded") { $0.purpose = gift(upgraded: true); $0.transaction.peer = .peer(mine) }
    for hash in ["", "prepaid"] {
        example("prepaid-\(hash)") { $0.purpose = gift(hash: hash, canUpgrade: true) }
    }
    example("prepaid-unavailable") { $0.purpose = gift(.generic(.init()), hash: "prepaid", canUpgrade: true) }
    example("failed-ton") { $0.transaction.count = .init(amount: .init(value: -1), currency: .ton); $0.transaction.flags = [.isFailed, .isPending] }
    example("pending-ton") { $0.transaction.count = .init(amount: .init(value: -1), currency: .ton); $0.transaction.flags = [.isPending] }
    example("comment-links-and-code") {
        $0.purpose = gift(text: "Code link peer 🤡 hide", entities: [.init(range: 0..<4, type: .code), .init(range: 5..<9, type: .TextUrl("https://t.me/fixture")),
            .init(range: 10..<14, type: .TextMention(9)), .init(range: 15..<17, type: .emoji), .init(range: 18..<22, type: .spoiler)])
    }
    example("large-id-and-url") {
        let target = String(repeating: "x", count: 16_383) + "🤡" + long
        $0.transaction.id = target
        $0.transaction.transactionUrl = target
    }
    for name in ["convert-deadline", "convert-expired"] {
        example(name) { $0.purpose = gift(); $0.transaction.peer = .peer(mine) }
    }
    return models.map { name, state in
        var events: [String: [Value]] = [:]
        switch name {
        case "resale": events["actionPicked"] = ["copyNft"]
        case "resale-ton": events["actionPicked"] = ["transferUnique"]
        case "free-upgrade": events["actionPicked"] = ["deleteGift"]
        case "profile": events["authorPeerPicked"] = ["777000"]
        case "paid-media": events["rowLink"] = ["messageId", "https://t.me/c/3/1"]
        case "giveaway": events["rowLink"] = ["peer", "peer:3"]
        case "commission": events["rowLink"] = ["affiliate", "affiliate"]
        case "messages-15": events["descLink"] = ["changeFee"]
        case "large-id-and-url": events["rowLink"] = ["txId", "copy:🤡"]
        default: break
        }
        return ScreenExample(name: name, events: events, identifiesUnnamedTapsByPath: true,
                      presentationQueries: ["starTransaction.layoutTable", "starTransaction.descriptionText", "starTransaction.groupedNumber", "starTransaction.speechPart"], makeLibrary: { observation in
            let session = Session()
            session.state = state
            session.reference = name == "free-upgrade" ? .peer(3, 1) : .message
            session.locale = observation.environment.loomLocale
            session.timeZone = observation.environment.loomTimeZone
            session.context.timestamp = state.transaction.date + (name == "convert-deadline" ? 300 : name == "convert-expired" ? 301 : 299)
            return session.fixtureLibraries()
        })
    }
}
