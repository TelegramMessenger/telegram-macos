import LoomCore
import LoomTelegram
@testable import StarListFixture

func starListExamples() -> [ScreenExample] {
    let sources: [Star_TransactionType.Source] = [.appstore, .fragment, .playmarket, .peer, .premiumbot, .ads, .unknown, .apiLimitExtension]
    let longName = FixtureDomain.strings[2]
    let rtlName = FixtureDomain.strings[3]
    let sticker = Gift.File(file: TelegramMediaFile(fileId: MediaId(id: 97)))
    let cases: [(inout Star_Transaction) -> Void] = [
        { $0.native.flags = [.isStarGiftResale, .isStarGiftAuctionBid] },
        { row in
            row.native.flags = [.isStarGiftResale]
            row.amount.value = -50
        },
        { row in
            row.native.flags = [.isStarGiftAuctionBid]
            row.native.starGift = Gift(unique: sticker)
        },
        { row in
            row.native.paidMessageCount = 1
            row.native.premiumGiftMonths = 3
        },
        { $0.native.paidMessageCount = 0 },
        { $0.native.paidMessageCount = 12 },
        { row in
            row.native.premiumGiftMonths = 3
            row.native.starrefCommissionPermille = 35
        },
        { $0.native.starrefCommissionPermille = 35 },
        { row in
            row.native.media = [1]
            row.type = .outgoing(.peer)
            row.peer = Peer(displayTitle: rtlName)
            row.native.paidMessageId = 1
        },
        { row in
            row.native.media = [1]
            row.native.giveawayMessageId = 1
        },
        { row in
            row.native.giveawayMessageId = 1
            row.native.starGift = Gift(generic: sticker)
        },
        { $0.native.starGift = Gift(unique: sticker) },
        { row in
            row.native.floodskipNumber = 12345
            row.native.flags = [.isGift]
        },
        { $0.native.flags = [.isGift, .isReaction] },
        { row in
            row.native.flags = [.isReaction]
            row.native.subscriptionPeriod = 60
        },
        { $0.native.subscriptionPeriod = 2592000 },
        { $0.native.subscriptionPeriod = 604800 },
        { $0.native.subscriptionPeriod = 86400 },
        { $0.native.subscriptionPeriod = 60 },
        { row in
            row.native.description = ""
            row.native.photo = Photo()
        },
        { $0.native.description = longName },
        { $0.native.flags = [.isRefund] },
        { row in
            row.native.title = ""
            row.currency = .ton
            row.native.flags = [.isPending]
            row.amount = StarsAmount(value: 0, nanos: -1)
        },
        { $0.amount.value = 0 },
        { row in
            row.native.title = rtlName
            row.type = .outgoing(.unknown)
            row.currency = .ton
            row.amount.value = -50
            row.native.flags = [.isFailed, .isPending, .isRefund]
        },
        { $0.native.starrefCommissionPermille = -10 },
        { row in
            row.native.description = rtlName
            row.native.flags = [.isPending]
            row.currency = .ton
            row.native.title = "Incoming"
            row.amount.value = 50
        },
        { $0.peer = Peer(displayTitle: longName) },
    ]
    let rows = cases.enumerated().map { index, configure in
        let source = sources[index % sources.count]
        var row = Star_Transaction(id: String(index), type: .incoming(source))
        row.amount.value = index.isMultiple(of: 2) ? 50 : -50
        if source == .peer { row.peer = Peer(displayTitle: "Alice") }
        configure(&row)
        row.type = row.amount.value > 0 ? .incoming(row.type.source) : .outgoing(row.type.source)
        row.native.count = CurrencyAmount(currency: row.currency, amount: row.amount)
        if let peer = row.peer { row.native.peer = .peer(peer) }
        return row
    }

    func example(_ name: String, rows: [Star_Transaction]? = nil, currency: CurrencyAmount.Currency = .stars,
                 source: Star_ListScreenSource = .account, balance: Int64? = 0,
                 options: [Option]? = nil, subscriptions: [Star_Subscription] = [], stats: Bool = false,
                 withdrawal: Int64? = nil, mode: Int = 0) -> ScreenExample {
        ScreenExample(name: name, state: ["transactionMode": .int(mode)], functions: ["starsList.scrolled": false],
                      identifiesUnnamedTapsByPath: true, presentationFunctions: ["format.number"], makeLibrary: { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("starsList.data") { _, _, update in
                var previews: [String: TelegramMediaFile] = [:]
                update(StarListPresenter.buildDataValue(
                    context: FixtureContext(), currency: currency, source: source,
                    myBalance: balance.map { StarsAmount(value: $0) }, options: options, transactions: rows,
                    subscriptions: subscriptions, canWithdraw: stats && withdrawal == nil,
                    walletWithdrawalAvailable: stats, walletWithdrawalAmount: withdrawal, affiliateEnabled: stats,
                    hasRevenueStats: stats, overviewAvailable: .init(ton: 1_234_500_000, usdRate: 1.5),
                    overviewTotal: .init(ton: 4_000_000_000, usdRate: 2), isLoading: false,
                    canLoadMoreSubscriptions: true, canLoadMoreTransactions: true,
                    avatars: LoomPeerAvatars(), mediaImages: LoomMediaImages(), previewFiles: &previews
                ))
                return {}
            }
            return libraries
        })
    }

    let groups = stride(from: 0, to: rows.count, by: 4).map { index in
        example("rows-\(index)", rows: Array(rows[index..<min(index + 4, rows.count)]))
    }
    let options = [15, 75, 100, 250, 500, 1000, 2500].map {
        Option(id: String($0), amount: Int64($0), formattedPrice: "$1.99")
    }
    return groups + [
        example("loading", balance: nil),
        example("empty", rows: []),
        example("one", rows: [rows[0]], balance: 12345),
        example("unknown-outgoing", rows: Array(rows[20...24]), currency: .ton, balance: 2_050_000_000, stats: true, mode: 2),
        example("ton-grouped", currency: .ton, balance: 1_250_100_000_000, stats: true),
        example("withdrawing", currency: .ton, stats: true, withdrawal: 5_123_000_000),
        example("incoming", rows: Array(rows[0...3]), mode: 1),
        example("subscriptions", balance: 1000, subscriptions: [
            Star_Subscription(id: "1", peer: Peer(displayTitle: rtlName), state: .active),
            Star_Subscription(id: "2", peer: Peer(displayTitle: longName), state: .cancelled, native: .init(title: "Product", photo: Photo())),
            Star_Subscription(id: "3", peer: Peer(displayTitle: ""), state: .expired)
        ], stats: true),
        example("gift", source: .gift(Peer(displayTitle: rtlName)), options: options),
        example("purchase", source: .purchase(Peer(displayTitle: longName), 500), balance: 150, options: options),
        example("buy", source: .buy(suffix: "unrecognized", amount: nil), balance: 9_007_199_254_740_993),
        example("ton-gift", currency: .ton, source: .gift(Peer(displayTitle: rtlName)), options: [])
    ]
}
