import Foundation
import SwiftSignalKit
import TelegramCore

public final class PendingPurchases {
    public static let shared = PendingPurchases()
    private let lock = NSLock()
    private var active: [String: AnyObject] = [:]

    private let withdrawals = ValuePromise<[Int64: Int64]>([:])
    public private(set) var withdrawing: [Int64: Int64] = [:] {
        didSet { withdrawals.set(withdrawing) }
    }

    public func withdrawalAmount(_ account: Int64) -> Signal<Int64?, NoError> {
        withdrawals.get() |> map { $0[account] } |> distinctUntilChanged
    }

    public func withdrawal(_ account: Int64, amount: Int64, request: Signal<Void, WithdrawTonRevenueToWalletError>) -> Signal<Void, WithdrawTonRevenueToWalletError> {
        Signal { [self] subscriber in
            guard withdrawing[account] == nil else {
                subscriber.putError(.outcomeUnknown)
                return EmptyDisposable
            }
            withdrawing[account] = amount
            let send = request |> deliverOnMainQueue |> afterDisposed { [self] in withdrawing[account] = nil }
            _ = send.startStandalone(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
            return EmptyDisposable
        }
        |> timeout(60, queue: .mainQueue(), alternate: .fail(.outcomeUnknown))
        |> runOn(.mainQueue())
    }

    private final class Attempt<T> {
        var listeners: [(T?) -> Void] = []
        var selection: [Int64] = []
    }

    public struct Key {
        fileprivate let identity: String
        fileprivate var selection: [Int64] = []

        public init(accountID: Int64, channel: EnginePeer.Id, prepaid: Int64, selection: [Int64]) {
            identity = "\(accountID)/prepaid/\(channel.toInt64())/\(prepaid)"
            self.selection = selection
        }
        public init(_ account: Account, _ source: BotPaymentInvoiceSource, quantity: Int = 1) {
            self.init(accountID: account.id.int64, source, quantity: quantity)
        }
        init(accountID: Int64, _ source: BotPaymentInvoiceSource, quantity: Int = 1) {
            let id: String
            switch source {
            case let .slug(slug): id = "invoice/\(slug)"; selection = [Int64(quantity)]
            case let .message(m): id = "message/\(m.peerId.toInt64())/\(m.namespace)/\(m.id)"
            case let .starsChatSubscription(hash): id = "subscription/\(hash)"
            case let .starGift(_, upgrade, peer, gift, _, _): id = "gift/\(peer.toInt64())/\(gift)"; selection = [Int64(quantity), upgrade ? 1 : 0]
            case let .starGiftAuctionBid(_, _, peer, gift, amount, _, _): id = "bid/\(gift)"; selection = [peer?.toInt64() ?? 0, amount]
            case let .premiumGift(peer, option, _, _): id = "premium/\(peer.toInt64())"; selection = [Int64(option.months)]
            case let .giftCode(users, _, _, option, _, _):
                id = "premium/" + users.map { String($0.toInt64()) }.sorted().joined(separator: "/")
                selection = [Int64(option.months)]
            case let .stars(option, _): id = "top-up"; selection = [option.count]
            case let .starsGift(peer, count, _, _): id = "stars/\(peer.toInt64())"; selection = [count]
            case let .premiumGiveaway(peer, _, _, _, _, _, _, _, _, _, option):
                id = "giveaway/\(peer.toInt64())"; selection = [0, Int64(option.users), Int64(option.months)]
            case let .starsGiveaway(stars, peer, _, _, _, _, _, _, _, _, _, users):
                id = "giveaway/\(peer.toInt64())"; selection = [1, Int64(users), stars]
            default: id = "other"
            }
            identity = "\(accountID)/\(id)"
        }
    }

    public func waits(_ key: Key) -> Bool { run(key, receive: { (_: Never?) in }) }

    public func payment<T, E>(_ key: Key, blocked: Signal<T, E>, _ make: @escaping () -> Signal<T, E>) -> Signal<T, E> {
        Signal { subscriber in
            self.run(key, receive: { (reply: Signal<T, E>?) in
                _ = (reply ?? blocked).startStandalone(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
            }) { finish in
                _ = (make() |> take(1) |> deliverOnMainQueue).startStandalone(next: { finish(.single($0)) }, error: { finish(.fail($0)) }, completed: { finish(.complete()) })
            }
            return EmptyDisposable
        }
    }

    @discardableResult public func run<T>(_ key: Key, receive: @escaping (T?) -> Void, start: ((@escaping (T) -> Void) -> Void)? = nil) -> Bool {
        let identity = key.identity
        let attempt = Attempt<T>()
        lock.lock()
        if let current = active[identity] {
            let existing = (current as? Attempt<T>).flatMap { $0.selection == key.selection ? $0 : nil }
            existing?.listeners.append(receive)
            lock.unlock()
            if existing == nil { receive(nil) }
            return true
        }
        guard let start else { lock.unlock(); return false }
        attempt.selection = key.selection
        attempt.listeners = [receive]
        active[identity] = attempt
        lock.unlock()
        start { [self] value in
            let listeners = lock.withLock { () -> [(T?) -> Void] in
                guard active[identity] === attempt else { return [] }
                active[identity] = nil
                defer { attempt.listeners.removeAll() }
                return attempt.listeners
            }
            for listener in listeners { listener(value) }
        }
        return true
    }
}

public extension InAppPurchaseManagerProtocol {
    func purchase(_ product: InAppPurchaseProduct, quantity: Int32 = 1, purpose: AppStoreTransactionPurpose, key: PendingPurchases.Key) -> Signal<String, NoError> {
        PendingPurchases.shared.payment(key, blocked: .single("pending")) { [self] in
            buyProduct(product, quantity: quantity, purpose: purpose) |> take(1) |> deliverOnMainQueue
            |> map { _ in "paid" } |> `catch` { error in
                switch error {
                case .generic, .assignFailed: return .single("unknown")
                case .network: return .single("network")
                case .notAllowed: return .single("notAllowed")
                case .cantMakePayments: return .single("cantMakePayments")
                case .cancelled: return .single("storeCancelled")
                }
            }
        }
    }
}
