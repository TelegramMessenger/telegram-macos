import Postbox
import TelegramCore
@testable import WalletContext

enum WalletSamples {
    static let own = "UQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAJKZ"
    static let ownForContracts = "EQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAM9c"
    static let ownRaw = "0:" + String(repeating: "0", count: 64)
    static let otherRaw = "0:" + String(repeating: "ab", count: 32)

    static func state(address: String? = own, publicKey: String = "made up", canSign: Bool = false, balance: Int64? = nil, items: [WalletContext.Transaction] = [],
                      rate: WalletContext.FiatRate? = nil, gasless: WalletGaslessInfo? = nil) -> WalletContext.State {
        WalletContext.State(
            phase: address.map { .wallet(WalletContext.WalletInfo(address: $0, publicKey: publicKey, canSign: canSign)) } ?? .empty,
            balance: balance.map { .value($0, updatedAt: 1) } ?? .idle,
            transactions: WalletContext.TransactionsState(items: items, offset: 0, canLoadMore: false, isLoadingMore: false, error: nil),
            pendingTransfers: [], activeOperation: nil,
            fiat: WalletContext.FiatState(selectedCurrency: .eur, rates: rate.map { .value([.eur: $0], updatedAt: 1) } ?? .idle),
            gaslessInfo: gasless.map { .value($0, updatedAt: 1) } ?? .stale(previous: nil, error: .unavailable, lastSuccessfulAt: nil)
        )
    }
}

extension WalletContext.Transaction {
    static func sample(_ id: String = "1:made up", presentationId: String? = nil, direction: Direction = .outgoing, amount: Int64 = 20, fee: Int64 = 1,
                       peer: Peer = .unsupported, comment: String? = nil, encrypted: Bool = false, currency: Currency = .ton, status: Status = .completed,
                       kind: Kind = .transfer, gift: WalletOnchainGiftAction? = nil) -> Self {
        Self(id: id, presentationId: presentationId, logicalTime: "1", timestamp: 100, direction: direction, amount: amount, fee: fee, peer: peer, comment: comment,
             commentEncrypted: encrypted, currency: currency, status: status, kind: kind, onchainGiftAction: gift)
    }
}

extension Peer where Self == TelegramUser {
    static func sample(_ value: Int64, _ name: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
