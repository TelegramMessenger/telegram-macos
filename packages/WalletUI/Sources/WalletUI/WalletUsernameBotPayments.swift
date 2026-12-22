import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext

final class WalletUsernameBotPayments {
    private struct Payment: Codable {
        let bot: Int64
        let sent: Int32
    }
    private static let collection = applicationSpecificItemCacheCollectionId(17)
    private static var active: [String: WalletUsernameBotPayments] = [:]
    private static func key(_ context: any AccountContextProtocol, _ username: String) -> String {
        "\(context.account.id.int64):\(username.lowercased())"
    }

    private weak var context: (any AccountContextProtocol)?
    private let key: String
    let username: String
    private let payment: Payment
    private let watcher = MetaDisposable()
    private let events = ValuePipe<String>()
    var bot: String { String(payment.bot) }
    var results: Signal<String, NoError> { events.signal() }

    private init(_ context: any AccountContextProtocol, _ username: String, _ payment: Payment) {
        self.context = context
        self.username = username.lowercased()
        self.payment = payment
        key = Self.key(context, username)
        Self.active[key] = self
    }

    static func pending(_ context: any AccountContextProtocol, _ username: String) -> WalletUsernameBotPayments? {
        active[key(context, username)]
    }

    static func resume(context: any AccountContextProtocol, username: String) {
        _ = load(context, username).startStandalone()
    }

    static func load(_ context: any AccountContextProtocol, _ username: String) -> Signal<WalletUsernameBotPayments?, NoError> {
        let id = EngineDataBuffer(username.lowercased())
        return context.engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: collection, id: id))
        |> deliverOnMainQueue
        |> map { entry in
            if let active = pending(context, username) { return active }
            guard let payment = entry?.get(Payment.self) else { return nil }
            let instance = WalletUsernameBotPayments(context, username, payment)
            guard !instance.expired else { instance.end(); return nil }
            instance.poll()
            return instance
        }
    }

    static func reserve(_ context: any AccountContextProtocol, _ username: String, _ bot: Int64) -> WalletUsernameBotPayments {
        WalletUsernameBotPayments(context, username, Payment(bot: bot, sent: context.timestamp))
    }

    func persist(_ engine: TelegramEngine) -> Signal<Never, NoError> {
        engine.itemCache.put(collectionId: Self.collection, id: EngineDataBuffer(username), item: payment)
    }

    private var expired: Bool { (context?.timestamp ?? .max) - payment.sent >= 3600 }

    func end(_ result: String? = nil) {
        guard Self.active[key] === self else { return }
        Self.active[key] = nil
        watcher.dispose()
        _ = context?.engine.itemCache.remove(collectionId: Self.collection, id: EngineDataBuffer(username)).startStandalone()
        if let result { events.putNext(result) }
    }

    func poll() {
        guard let context, !expired else { return end("failed") }
        let username = self.username, engine = context.engine, botId = EnginePeer.Id(payment.bot)
        let check = engine.peers.getCollectibleUsernameInfo(username: username)
        |> mapToSignal { info -> Signal<String?, NoError> in
            guard let info, info.isBotAllowed else { return .single(nil) }
            if info.assignedToPeerId == botId { return .single("assigned") }
            return engine.peers.assignCollectibleUsername(username: username, to: botId, previousPeerId: info.assignedToPeerId)
            |> map { result -> String? in result == .assigned ? "assigned" : nil }
            |> `catch` { error -> Signal<String?, NoError> in
                if case .activeLimitReached = error { return .single("limit") }
                return .single(nil)
            }
        }
        watcher.set((Signal<Void, NoError>.single(())
        |> delay(5, queue: .mainQueue())
        |> mapToSignal { _ in check }
        |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            if let result { self?.end(result) } else { self?.poll() }
        }))
    }
}
