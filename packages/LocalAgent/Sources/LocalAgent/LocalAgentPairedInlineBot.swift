import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

extension LocalAgentTelegramBotSource {
    public static let shared = LocalAgentTelegramBotSource(socketPath: { LocalAgentClient.defaultSocketPath }, fetch: { LocalAgentClient().telegramBot() })
}

public final class LocalAgentPairedInlineBot {
    public static let shared = LocalAgentPairedInlineBot(source: .shared)
    public static let retryInterval: TimeInterval = 600

    private struct Resolved {
        let key: String
        let peerId: PeerId
    }

    private struct Attempt {
        let key: String
        let at: TimeInterval
    }

    private let source: LocalAgentTelegramBotSource
    private let lock = NSLock()
    private weak var context: AccountContextProtocol?
    private var stopObserving: (() -> Void)?
    private var resolved: [PeerId: Resolved] = [:]
    private var attempts: [PeerId: Attempt] = [:]
    private var inFlight: Set<PeerId> = []
    private let disposables = DisposableDict<PeerId>()

    public init(source: LocalAgentTelegramBotSource) {
        self.source = source
    }

    deinit {
        stopObserving?()
        disposables.dispose()
    }

    public func start(context: any AccountContextProtocol) {
        lock.lock()
        self.context = context
        if stopObserving == nil {
            stopObserving = source.observe { [weak self] bot in
                self?.botChanged(bot)
            }
        }
        lock.unlock()
        source.start()
        if let bot = source.cached {
            prepare(context: context, bot: bot)
        }
    }

    public func peer(context: any AccountContextProtocol) -> Signal<Peer?, NoError> {
        lock.lock()
        let started = self.context === context
        lock.unlock()
        if !started {
            start(context: context)
        }
        guard let bot = source.current, bot.suggestedUsername != nil else {
            return .single(nil)
        }
        guard let peerId = candidate(account: context.peerId, bot: bot) else {
            prepare(context: context, bot: bot)
            return .single(nil)
        }
        return context.account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        }
        |> map { [weak self] peer -> Peer? in
            if let peer, LocalAgentPairedInlineBot.accepts(peer, bot: bot) {
                return peer
            }
            self?.prepare(context: context, bot: bot)
            return nil
        }
    }

    public static func accepts(_ peer: Peer, bot: LocalAgentTelegramBot) -> Bool {
        guard let user = peer as? TelegramUser, user.id.namespace == Namespaces.Peer.CloudUser, let botInfo = user.botInfo else {
            return false
        }
        var usernames = user.usernames.filter { $0.flags.contains(.isActive) }.map(\.username)
        if let addressName = user.addressName {
            usernames.append(addressName)
        }
        return bot.accepts(userId: user.id.id._internalGetInt64Value(), usernames: usernames, isBot: true, supportsInline: botInfo.inlinePlaceholder != nil, supportsGuest: botInfo.flags.contains(.isGuestChat))
    }

    private func botChanged(_ bot: LocalAgentTelegramBot?) {
        lock.lock()
        let context = self.context
        lock.unlock()
        guard let context, let bot else {
            return
        }
        prepare(context: context, bot: bot)
    }

    private func candidate(account: PeerId, bot: LocalAgentTelegramBot) -> PeerId? {
        lock.lock()
        let known = resolved[account].flatMap { $0.key == bot.key ? $0.peerId : nil }
        lock.unlock()
        if let known {
            return known
        }
        return bot.userId.map { PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value($0)) }
    }

    private func beginNetworkAttempt(account: PeerId, key: String) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        if let attempt = attempts[account], attempt.key == key, now >= attempt.at, now - attempt.at < LocalAgentPairedInlineBot.retryInterval {
            return false
        }
        attempts[account] = Attempt(key: key, at: now)
        return true
    }

    private func prepare(context: any AccountContextProtocol, bot: LocalAgentTelegramBot) {
        guard let username = bot.suggestedUsername else {
            return
        }
        let account = context.peerId
        let key = bot.key
        let known = candidate(account: account, bot: bot)
        lock.lock()
        guard !inFlight.contains(account) else {
            lock.unlock()
            return
        }
        inFlight.insert(account)
        lock.unlock()

        let postbox = context.account.postbox
        let engine = context.engine
        let local: Signal<Bool, NoError>
        if let known {
            local = postbox.transaction { transaction -> Bool in
                return transaction.getPeer(known).map { LocalAgentPairedInlineBot.accepts($0, bot: bot) } ?? false
            }
        } else {
            local = .single(false)
        }
        let resolution = local |> mapToSignal { [weak self] accepted -> Signal<PeerId?, NoError> in
            if accepted, let known {
                return .single(known)
            }
            guard let self, self.beginNetworkAttempt(account: account, key: key) else {
                return .complete()
            }
            return engine.peers.resolvePeerByName(name: username, referrer: nil, ageLimit: 0)
            |> mapToSignal { result -> Signal<PeerId?, NoError> in
                guard case let .result(peer) = result else {
                    return .complete()
                }
                guard let peer = peer?._asPeer(), LocalAgentPairedInlineBot.accepts(peer, bot: bot) else {
                    return .single(nil)
                }
                return .single(peer.id)
            }
            |> take(1)
        }
        disposables.set(resolution.start(next: { [weak self] peerId in
            self?.finish(account: account, key: key, peerId: peerId)
        }, completed: { [weak self] in
            self?.complete(account: account)
        }), forKey: account)
    }

    private func finish(account: PeerId, key: String, peerId: PeerId?) {
        lock.lock()
        if let peerId {
            resolved[account] = Resolved(key: key, peerId: peerId)
        } else if resolved[account]?.key == key {
            resolved.removeValue(forKey: account)
        }
        lock.unlock()
    }

    private func complete(account: PeerId) {
        lock.lock()
        inFlight.remove(account)
        lock.unlock()
    }
}
