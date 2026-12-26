import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class InviteLinkStore {
    public struct State: Equatable {
        var active = PeerExportedInvitationsState(), revoked = PeerExportedInvitationsState(), creators: [ExportedInvitationCreator] = []

        public var totalCount: Int32 { active.count }
        public var effectiveCount: Int32 { creators.reduce(totalCount) { $0 + $1.count } }
        var links: [ExportedInvitation] { active.invitations.filter { $0.link != nil } }
        var revokedLinks: [ExportedInvitation] { revoked.invitations.filter { $0.link != nil }.sorted { ($0.date ?? 0) > ($1.date ?? 0) } }
        func invitation(_ link: String) -> ExportedInvitation? { (active.invitations + revoked.invitations).first { $0.link == link } }
    }
    private struct Key: Hashable { let account: PeerId, peer: PeerId, admin: PeerId? }
    private static var open: [Key: () -> InviteLinkStore?] = [:]

    let adminId: PeerId?, peerId: PeerId
    private let key: Key, peers: TelegramEngine.Peers, active: PeerExportedInvitationsContext, revoked: PeerExportedInvitationsContext
    private let stateValue = ValuePromise(State(), ignoreRepeated: true), creators = Promise<[ExportedInvitationCreator]>([]), disposables = DisposableSet()
    private var importers: [String: (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext)] = [:]
    private(set) var current = State()
    public var state: Signal<State, NoError> { stateValue.get() }

    public static func shared(_ context: any AccountContextProtocol, _ peerId: PeerId, admin: PeerId? = nil) -> InviteLinkStore {
        let key = Key(account: context.peerId, peer: peerId, admin: admin)
        if let store = open[key]?() { return store }
        let store = InviteLinkStore(context, key)
        open = open.filter { $0.value() != nil }
        open[key] = { [weak store] in store }
        return store
    }

    static func holding(_ link: String, _ context: any AccountContextProtocol, _ peerId: PeerId) -> (store: InviteLinkStore, invitation: ExportedInvitation)? {
        open.lazy.filter { $0.key.account == context.peerId && $0.key.peer == peerId }.compactMap { $0.value() }.compactMap { store in store.current.invitation(link).map { (store, $0) } }.first
    }

    private init(_ context: any AccountContextProtocol, _ key: Key) {
        (self.key, adminId, peerId, peers) = (key, key.admin, key.peer, context.engine.peers)
        active = peers.peerExportedInvitations(peerId: key.peer, adminId: key.admin, revoked: false, forceUpdate: true)
        revoked = peers.peerExportedInvitations(peerId: key.peer, adminId: key.admin, revoked: true, forceUpdate: true)
        disposables.add(combineLatest(queue: .mainQueue(), active.state, revoked.state, creators.get()).start(next: { [weak self] active, revoked, creators in
            guard let self else { return }
            current = State(active: active, revoked: revoked, creators: creators)
            stateValue.set(current)
        }))
        guard key.admin == nil else { return }
        loadCreators()
        disposables.add(context.peerChannelMemberCategoriesContextsManager.admins(peerId: key.peer, updated: { [weak self] _ in self?.loadCreators() }).0)
    }

    deinit { disposables.dispose() }

    private func loadCreators() { creators.set(peers.peerExportedInvitationsCreators(peerId: peerId)) }

    func importers(for invitation: ExportedInvitation) -> (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext) {
        let link = invitation.link ?? ""
        if let cached = importers[link] { return cached }
        let made = (joined: peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: invitation, requested: false)),
                    requested: peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: invitation, requested: true)))
        importers[link] = made
        return made
    }

    func loadMore() { (current.active.canLoadMore ? active : revoked).loadMore() }

    func add(_ invitation: ExportedInvitation) {
        active.add(invitation)
        active.reload()
    }

    func update(_ invitation: ExportedInvitation) { active.update(invitation) }

    func revoke(_ invitation: ExportedInvitation) -> Signal<Never, RevokePeerExportedInvitationError> {
        peers.revokePeerExportedInvitation(peerId: peerId, link: invitation.link ?? "") |> deliverOnMainQueue |> mapToSignal { [self] result in
            active.remove(invitation)
            revoked.add(invitation.withUpdated(isRevoked: true))
            if case let .replace(_, replacement)? = result { active.add(replacement) }
            active.reload()
            if adminId != nil { Self.open[Key(account: key.account, peer: peerId, admin: nil)]?()?.loadCreators() }
            return .complete()
        }
    }

    func delete(_ invitation: ExportedInvitation) -> Signal<Never, DeletePeerExportedInvitationError> {
        peers.deletePeerExportedInvitation(peerId: peerId, link: invitation.link ?? "") |> deliverOnMainQueue |> afterCompleted { [revoked] in revoked.remove(invitation) }
    }

    func deleteRevoked() -> Signal<Never, NoError> {
        peers.deleteAllRevokedPeerExportedInvitations(peerId: peerId, adminId: adminId ?? key.account) |> deliverOnMainQueue |> afterCompleted { [revoked] in revoked.clear() }
    }
}
