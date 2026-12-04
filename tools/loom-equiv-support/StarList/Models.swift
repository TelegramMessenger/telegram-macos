import Foundation

struct CurrencyAmount {
    enum Currency { case stars, ton }
    var currency: Currency
    var amount: StarsAmount
}

struct StarsAmount: Comparable, CustomStringConvertible {
    var value: Int64
    var nanos: Int32 = 0

    static let zero = StarsAmount(value: 0)

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.value, lhs.nanos) < (rhs.value, rhs.nanos)
    }

    var stringValue: String {
        let total = nanos == 0 ? Double(value) : (Double(value) * 1e9 + Double(nanos)) / 1e9
        return String(format: total.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.02f", total)
    }

    var description: String { stringValue }
}

struct PeerId: Equatable {
    var value: Int64 = 1
    func toInt64() -> Int64 { value }
}

struct Peer: Equatable {
    let displayTitle: String
    var id = PeerId()
    func _asPeer() -> Peer { self }
}

typealias EnginePeer = Peer

enum NativePeer { case peer(Peer), unknown }
enum Flag { case isRefund, isStarGiftResale, isStarGiftAuctionBid, isGift, isReaction, isFailed, isPending }

struct MediaId {
    var namespace = 0
    var id: Int64
}

struct TelegramMediaFile {
    var fileId: MediaId
}

struct Gift {
    var generic: File?
    var unique: File?
    struct File { var file: TelegramMediaFile }
}

struct Photo {
    struct Resource {
        struct Id { var stringRepresentation = "photo" }
        var id = Id()
    }
    var resource = Resource()
}

struct NativeTransaction {
    var count = CurrencyAmount(currency: .stars, amount: .zero)
    var media: [Int] = []
    var flags: Set<Flag> = []
    var title: String?
    var paidMessageCount: Int32?
    var premiumGiftMonths: Int32?
    var starrefCommissionPermille: Int32?
    var giveawayMessageId: Int?
    var starGift: Gift?
    var floodskipNumber: Int32?
    var subscriptionPeriod: Int32?
    var description: String?
    var peer: NativePeer = .unknown
    var photo: Photo?
    var paidMessageId: Int?
}

struct Star_Transaction {
    var id: String
    var type: Star_TransactionType
    var peer: Peer?
    var currency: CurrencyAmount.Currency = .stars
    var amount = StarsAmount(value: 50)
    var native = NativeTransaction()
    var date: Int32 = 100
}

struct Star_Subscription {
    enum State { case active, cancelled, expired }
    struct Native {
        var title: String?
        var photo: Photo?
    }
    var id: String
    var peer: Peer
    var amount = StarsAmount(value: 100)
    var renewDate: Int32 = 200
    var state: State
    var native = Native()
}

struct Option {
    var id: String
    var amount: Int64
    var formattedPrice: String
}

enum LocalTelegramCurrency: String { case ton = "TON" }
let TON = "TON"

func stringForFullDate(timestamp: Int32) -> String { "December 2" }
func stringForMediumDate(timestamp: Int32) -> String { "Dec 2" }

enum System { static let blurEnabled = false }

struct Configuration {
    func getGeneralValueDouble(_ key: String, orElse: Double) -> Double { 3 }
}

protocol AccountContextProtocol { var appConfiguration: Configuration { get } }
struct FixtureContext: AccountContextProtocol { let appConfiguration = Configuration() }

struct LoomPeerAvatars {
    func update(_ peers: [Peer]) {}
    static func name(_ id: PeerId) -> String { "avatar:\(id.value)" }
}

struct LoomMediaImages {
    static func name(_ key: String) -> String { "media:" + key }
}
