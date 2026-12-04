import AppKit
import LoomCore

struct FixturePeer {
    let id = FixtureID()
    func _asPeer() -> Self { self }
}
struct FixtureID { func toInt64() -> Int64 { 10 } }

enum WalletContext {
    enum Owner { case address(String) }
    struct Gift { let owner: Owner? = .address("owner") }
    struct NFT { let gift: Gift? = Gift() }
    struct Collectible {
        enum Kind { case other }
        let kind = Kind.other
        let nft: NFT? = NFT()
        let giftSlug: String? = nil
        let collectionName: String? = "Collection"
        let collectionUrl: String? = nil
        let name = "Gift"
        let description: String? = nil
    }
    struct Transaction {
        enum Direction { case incoming, outgoing, unknown }
        enum Kind { case keyChange, transfer }
        enum Peer {
            case user(FixturePeer, String, String?), channel(FixturePeer, String, String?)
            case address(String, String?), onramp(String, String?, String), telegramGift(Bool), unsupported
            var address: String? { if case let .address(text, _) = self { return text }; return nil }
            var domain: String? { if case let .address(_, text) = self { return text }; return nil }
        }
        var direction = Direction.outgoing
        var kind = Kind.transfer
        var peer = Peer.unsupported
        var onchainGiftAction: WalletOnchainGiftAction?
        var collectible: Collectible?
        let timestamp: Int32 = 123
        var commentEncrypted = false
        var comment: String?
    }
    static func isSelfTransfer(recipient: String, walletAddress: String?) -> Bool { recipient == walletAddress }
}

struct FixtureOffer: Equatable {
    let offerAddress = "offer address"
    let counterpartyAddress: String?
}
enum WalletOnchainGiftAction: Equatable {
    case buy, list, delist, changePrice(Int64?, Int64)
    case offerCreate(FixtureOffer, Int64?, Int64?, Int64?, Int32?)
    case offerAccept(FixtureOffer, Bool, Int64?, Int64?)
    case offerCancel(FixtureOffer, Int64?, Int64?, Int64?)
    case offerDecline(FixtureOffer, Int64?, Int64?), offerExpire(FixtureOffer, Int64?, Int64?)
    var offer: FixtureOffer? {
        switch self {
        case let .offerCreate(offer, _, _, _, _), let .offerAccept(offer, _, _, _), let .offerCancel(offer, _, _, _),
             let .offerDecline(offer, _, _), let .offerExpire(offer, _, _): return offer
        case .buy, .list, .delist, .changePrice: return nil
        }
    }
    func isSoldLot(direction: WalletContext.Transaction.Direction) -> Bool { self == .buy && direction == .incoming }
}
struct FixtureEnvironment {
    func peerTitle(_ peer: FixturePeer, compact: Bool) -> String { "Named peer" }
}
func walletTransactionDateText(_ time: Int32, environment: FixtureEnvironment) -> String { String(time) }
let walletTransactionAvatarPrefix = "fixture:"
enum Subject { case preview(String, Int64, Bool, String?, Bool), collectiblePreview, transaction(WalletContext.Transaction) }
enum Origin { case chat, wallet }
struct FixtureState {
    enum Operation { case ready, finished, preparing; var isTerminal: Bool { self == .finished } }
    struct Info { let canSign = true }
    enum Phase { case wallet(Info) }
    struct Wallet { let phase = Phase.wallet(Info()) }
    struct Prepared { let amount: Int64 }
    let walletState: Wallet? = Wallet()
    var previewOperation = Operation.ready
    var preparedTransfer: Prepared?
    var displayedFee: Int64? = 1
    var decryptedComment: String?
    var encryptComment = false
    var isDecryptingComment = false
    let accountAvatar: Bool? = nil
    let comment = ""
    let isAuthorizingComment = false
}
struct LongComment {
    func record(text: String, modalWidth: CGFloat, incoming: Bool) -> Value { .null }
}
public func transactionExample(_ index: Int) -> Value {
    var transaction = WalletContext.Transaction()
    var state = FixtureState()
    let peers: [WalletContext.Transaction.Peer] = [.address("EQ001", nil), .address("EQ001", "sample.ton"), .user(FixturePeer(), "EQ002", nil), .channel(FixturePeer(), "", nil), .onramp("EQ003", nil, "Provider"), .telegramGift(false), .telegramGift(true), .unsupported]
    let offer = FixtureOffer(counterpartyAddress: index.isMultiple(of: 3) ? nil : "partner")
    let actions: [WalletOnchainGiftAction?] = [
        nil, .buy, .list, .delist, .changePrice(nil, 1), .changePrice(1, 2),
        .offerCreate(offer, 100, 101, 1, 123), .offerAccept(offer, true, 100, nil), .offerAccept(offer, false, 200, 2),
        .offerCancel(offer, 100, 99, 1), .offerDecline(offer, 100, 99), .offerExpire(offer, 100, nil),
    ]
    let isPreview = index < 8
    let amount: Int64 = [0, 1_000_000_000, 1_234_567_891][index % 3]
    transaction.peer = peers[index % peers.count]
    transaction.direction = [.incoming, .outgoing, .unknown][(index + index / 12) % 3]
    transaction.onchainGiftAction = index < 16 ? nil : actions[(index - 16) % actions.count]
    transaction.collectible = (index >= 16 && !(28..<40).contains(index)) || index == 7 ? WalletContext.Collectible() : nil
    transaction.comment = index.isMultiple(of: 4) ? nil : " a message "
    transaction.commentEncrypted = index.isMultiple(of: 2)
    state.encryptComment = index.isMultiple(of: 2)
    state.decryptedComment = index.isMultiple(of: 3) ? "decrypted" : nil
    state.isDecryptingComment = index.isMultiple(of: 5)
    state.previewOperation = index == 5 || index == 6 ? .finished : .ready
    let subject: Subject = isPreview ? (index >= 6 ? .collectiblePreview : .preview("", amount, index == 3, nil, false)) : .transaction(transaction)
    return transactionRecord(transaction: transaction, state: state, subject: subject, origin: index.isMultiple(of: 2) ? .chat : .wallet, isPreview: isPreview, usesGiftReceipt: !isPreview && transaction.onchainGiftAction != nil, usesCollectibleModalHeader: !isPreview && transaction.collectible != nil, fee: index % 4, namedOwner: index < 16)
}
