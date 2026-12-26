import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomWalletDestination: AnyObject {
    var walletContext: WalletContext { get }
    var initialQuery: String { get }
    var isCollectible: Bool { get }
    func eligible(_ peer: EnginePeer) -> Bool
    func title(_ peer: EnginePeer) -> String
    func update(_ peers: [EnginePeer])
    func open(_ address: String?, _ key: Data?, _ peer: EnginePeer?, _ typed: Bool, _ amount: Int64?, _ comment: String?)
    func moveToGifts()
    func deposit(_ address: String)
}

@available(macOS 10.15, *)
final class WalletLookup {
    private typealias Results = (peers: [EnginePeer], addresses: [PeerId: String]?)
    private typealias Destination = WalletContext.ResolvedTransferRecipient
    private let engine: TelegramEngine
    private var hooks: LoomAppDataAccountHooks
    private let host: any LoomWalletDestination
    private let emit: (LoomAppDataUpdate) -> Void
    private let lifetime = DisposableSet(), search = MetaDisposable(), selection = MetaDisposable()
    private var recent: Results = ([], nil), local: Results = ([], nil), remote: Results = ([], nil)
    private var query = "", pendingLocal = false, pendingRemote = false, resolving = false, canDeposit = false
    private var destination: Destination?, owner: EnginePeer?, publicKey: Data?, selecting: PeerId?

    init(_ engine: TelegramEngine, _ hooks: LoomAppDataAccountHooks, _ host: any LoomWalletDestination, _ emit: @escaping (LoomAppDataUpdate) -> Void) {
        (self.engine, self.hooks, self.host, self.emit) = (engine, hooks, host, emit)
        self.hooks.features = nil
    }

    func cancel() { lifetime.dispose() }

    func start() {
        lifetime.add(search)
        lifetime.add(selection)
        lookup(host.initialQuery)
        let available = host.walletContext.state |> map { state -> Bool in
            if case .wallet = state.phase { return true }
            return false
        } |> distinctUntilChanged
        lifetime.add((available |> deliverOnMainQueue).start(next: { [weak self] ready in
            self?.canDeposit = ready
            self?.publish()
        }))
        let chats = engine.messages.chatList(group: .root, count: 100) |> take(1) |> map { list in
            list.items.compactMap { $0.renderedPeer.chatMainPeer }
        }
        lifetime.add(users(chats).start(next: { [weak self] result in
            self?.recent = result
            self?.publish()
        }))
    }

    private func users(_ source: Signal<[EnginePeer], NoError>) -> Signal<Results, NoError> {
        combineLatest(source, hooks.visibility) |> mapToSignal { [engine, host] peers, visibility -> Signal<Results, NoError> in
            let candidates = Array(peers.lazy.filter { host.eligible($0) && visibility.isVisible($0.id) }.prefix(100))
            guard !candidates.isEmpty else { return .single(([], [:])) }
            return engine.wallet.getUserAddresses(userIds: candidates.map(\.id), force: false)
            |> map { entries -> Results in
                var found: [PeerId: String] = [:]
                for entry in entries {
                    let address = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let id = entry.userId as PeerId?, !address.isEmpty { found[id] = address }
                }
                return (candidates, found)
            } |> `catch` { _ in Signal<Results, NoError>.single((candidates, nil)) }
        } |> deliverOnMainQueue
    }

    private func lookup(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        let jobs = DisposableSet()
        search.set(jobs)
        let address = WalletContext.transferAddress(from: text, preserveBounce: true)
        let lower = text.lowercased()
        let domain = (lower.hasSuffix(".ton") || lower.hasSuffix(".t.me")) && text.count > 4 && !text.contains(" ")
        pendingLocal = !text.isEmpty && address == nil && !domain
        pendingRemote = pendingLocal
        if !pendingLocal || query.isEmpty { local = ([], nil); remote = ([], nil) }
        query = text
        destination = nil
        owner = nil
        publicKey = nil
        resolving = !text.isEmpty
        publish()
        guard !text.isEmpty else { return }
        let debounce = Signal<Void, NoError>.single(()) |> delay(0.4, queue: .mainQueue())
        if pendingLocal {
            let localPeers = engine.contacts.searchTypedPeers(text) |> map { $0.compactMap(\.chatMainPeer) }
            let remotePeers = debounce |> mapToSignal { [engine] in engine.contacts.searchRemotePeers(query: text) }
            |> map { ($0 + $1).map(\.peer) }
            jobs.add(users(localPeers).start(next: { [weak self] result in
                guard let self, query == text else { return }
                local = result
                pendingLocal = false
                publish()
            }))
            jobs.add(users(remotePeers).start(next: { [weak self] result in
                guard let self, query == text else { return }
                remote = result
                pendingRemote = false
                publish()
            }))
        }
        let target: Signal<Destination?, NoError>
        if let address {
            target = .single(Destination(address: address, displayName: nil))
        } else {
            target = debounce |> mapToSignal { [wallet = host.walletContext] in
                wallet.resolveTransferRecipient(text) |> `catch` { _ in Signal<Destination?, NoError>.single(nil) }
            }
        }
        let resolved = target |> mapToSignal { [engine] recipient -> Signal<(Destination?, EnginePeer?, Data?), NoError> in
            guard let recipient else { return .single((nil, nil, nil)) }
            return engine.walletAddressOwner(recipient.address) |> timeout(5, queue: .mainQueue(), alternate: .single((nil, nil)))
            |> map { (recipient, $0, $1) }
        }
        jobs.add((combineLatest(resolved, hooks.visibility) |> deliverOnMainQueue).start(next: { [weak self] result, visibility in
            guard let self, query == text else { return }
            resolving = false
            destination = result.0
            owner = result.1.flatMap { self.host.eligible($0) && visibility.isVisible($0.id) ? $0 : nil }
            publicKey = owner == nil ? nil : result.2
            publish()
        }))
    }

    func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .searchRecipients(let inputQuery): lookup(inputQuery)
        case .walletRecipient(let inputAmount, let inputComment):
            if let destination { host.open(destination.address, publicKey, owner, true, inputAmount.map(Int64.init), Optional(inputComment)) }
        case .walletReceive:
            if case let .wallet(info) = host.walletContext.stateValue.phase { host.deposit(info.address) }
        case .moveToGifts: host.moveToGifts()
        case .walletPeer(let inputId, let inputEvent):
            guard selecting == nil, let peer = peers.first(where: { String($0.id.toInt64()) == inputId }) else { return }
            guard host.isCollectible else { return host.open(nil, nil, peer, false, nil, nil) }
            selecting = peer.id
            publish()
            selection.set((engine.transferTarget(peer.id)
            |> deliverOnMainQueue).start(next: { [weak self] target in
                guard let self, selecting == peer.id else { return }
                selecting = nil
                publish()
                let address = target?.address ?? ""
                if address.isEmpty { call.send(inputEvent, []) }
                else { host.open(address, nil, peer, false, nil, nil) }
            }))
        default: break
        }
    }

    static func record(_ peer: EnginePeer, title: String, address: String?, avatar: String) -> Value {
        ["id": .peerKey(peer.id), "title": .string(title), "username": .optionalString(peer.addressName),
         "address": .optionalString(address), "avatar": .string(avatar),
         "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "premium": .bool(peer.isPremium),
         "emojiStatus": .bool(peer.emojiStatus != nil), "verificationIcon": .bool(peer.verificationIconFileId != nil)]
    }

    private var peers: [EnginePeer] { recent.peers + local.peers + remote.peers }
    private func publish() {
        host.update(peers + [owner].compactMap { $0 })
        func record(_ peer: EnginePeer, _ address: String?) -> Value {
            Self.record(peer, title: host.title(peer), address: address, avatar: hooks.avatarName(peer.id))
        }
        func records(_ results: Results) -> Value { .list(results.peers.map { record($0, results.addresses?[$0.id]) }) }
        let recipient: Value = destination.map { item in
            ["address": .string(item.address), "displayName": .optionalString(item.displayName), "peer": owner.map { record($0, item.address) } ?? .null]
        } ?? .null
        emit(LoomAppDataUpdate(["address": .string(query), "resolving": .bool(resolving), "resolveFailed": .bool(!query.isEmpty && !resolving && destination == nil),
            "searchingLocal": .bool(pendingLocal), "searchingRemote": .bool(pendingRemote), "recipient": recipient, "canDeposit": .bool(canDeposit),
            "recent": records(recent), "recentChecked": .bool(recent.addresses != nil), "local": records(local), "localChecked": .bool(local.addresses != nil),
            "remote": records(remote), "remoteChecked": .bool(remote.addresses != nil), "resolvingPeerId": selecting.map(Value.peerKey) ?? .null]))
    }
}

@available(macOS 10.15, *)
extension TelegramEngine {
    func transferTarget(_ id: PeerId) -> Signal<(address: String, key: Data?)?, NoError> {
        wallet.getUserAddresses(userIds: [id], force: true)
        |> `catch` { _ in Signal<[WalletUserAddress], NoError>.single([]) }
        |> map { entries in
            guard let entry = entries.first(where: { $0.userId == id }) else { return nil }
            let address = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
            return address.isEmpty ? nil : (address, entry.publicKey.isEmpty ? nil : entry.publicKey)
        }
    }

    func walletAddressOwner(_ address: String) -> Signal<(EnginePeer?, Data?), NoError> {
        guard let key = WalletContext.transferAddress(from: address) else { return .single((nil, nil)) }
        return wallet.getUserAddresses(addresses: [address], force: false)
        |> `catch` { _ in Signal<[WalletUserAddress], NoError>.single([]) }
        |> mapToSignal { [data] entries -> Signal<(EnginePeer?, Data?), NoError> in
            guard let match = entries.first(where: { WalletContext.transferAddress(from: $0.address) == key }),
                  let id = match.userId as PeerId? else { return .single((nil, nil)) }
            return data.get(EngineItem.Peer.Peer(id: id)) |> map { ($0, match.publicKey.isEmpty ? nil : match.publicKey) }
        }
    }
}
