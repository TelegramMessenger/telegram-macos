import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomAppDataInviteLinkStore {
    public struct State: Equatable {
        public var list: [ExportedInvitation]?, next: ExportedInvitation?, creators: [ExportedInvitationCreator]?
        public var totalCount: Int32, activeLoaded: Bool, revokedList: [ExportedInvitation]?, nextRevoked: ExportedInvitation?
        public var totalRevokedCount: Int32, revokedLoaded: Bool
        public var effectiveCount: Int32 { totalCount + (creators?.reduce(0) { $0 + $1.count } ?? 0) }
        public var canLoadMore: Bool { !activeLoaded || !revokedLoaded }
        public func invitation(_ link: String) -> ExportedInvitation? { (list ?? []).first { $0.link == link } ?? (revokedList ?? []).first { $0.link == link } }
        package init(list: [ExportedInvitation]?, next: ExportedInvitation?, creators: [ExportedInvitationCreator]?, totalCount: Int32, activeLoaded: Bool, revokedList: [ExportedInvitation]?, nextRevoked: ExportedInvitation?, totalRevokedCount: Int32, revokedLoaded: Bool) {
            (self.list, self.next, self.creators, self.totalCount, self.activeLoaded) = (list, next, creators, totalCount, activeLoaded)
            (self.revokedList, self.nextRevoked, self.totalRevokedCount, self.revokedLoaded) = (revokedList, nextRevoked, totalRevokedCount, revokedLoaded)
        }
        static let initial = State(list: nil, next: nil, creators: nil, totalCount: 0, activeLoaded: false, revokedList: nil, nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: false)
    }
    public let peerId: PeerId, adminId: PeerId?
    private let engine: TelegramEngine
    private let listDisposable = DisposableDict<Bool>(), creatorsDisposable = MetaDisposable(), adminsDisposable = MetaDisposable()
    private let stateValue = Atomic(value: State.initial), statePromise = ValuePromise(State.initial, ignoreRepeated: true)
    private var importers: [String: (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext)] = [:]
    public var state: Signal<State, NoError> { statePromise.get() }
    public var current: State { stateValue.with { $0 } }
    init(engine: TelegramEngine, peerId: PeerId, adminId: PeerId?, admins: Signal<Void, NoError>?) {
        (self.engine, self.peerId, self.adminId) = (engine, peerId, adminId)
        loadNext()
        loadNext(true)
        if adminId == nil {
            loadCreators()
            if let admins { adminsDisposable.set((admins |> deliverOnMainQueue).start(next: { [weak self] in self?.loadCreators() })) }
        }
    }
    deinit {
        listDisposable.dispose()
        creatorsDisposable.dispose()
        adminsDisposable.dispose()
    }
    static func isLink(_ invitation: ExportedInvitation) -> Bool {
        if case .link = invitation { return true }
        return false
    }
    package static func revoked(_ invitation: ExportedInvitation) -> ExportedInvitation {
        guard case let .link(link, title, isPermanent, requestApproval, _, adminId, date, startDate, expireDate, usageLimit, count, requestedCount, _) = invitation else { return invitation }
        return .link(link: link, title: title, isPermanent: isPermanent, requestApproval: requestApproval, isRevoked: true, adminId: adminId, date: date, startDate: startDate, expireDate: expireDate, usageLimit: usageLimit, count: count, requestedCount: requestedCount, pricing: nil)
    }
    package static func applyingUpdate(_ invitation: ExportedInvitation, to state: State) -> State {
        var state = state
        state.list = state.list ?? []
        if isLink(invitation) {
            state.revokedList = state.revokedList ?? []
            state.list?.removeAll { $0.link == invitation.link }
            state.revokedList?.append(invitation)
            state.revokedList?.sort { ($0.date ?? 0) > ($1.date ?? 0) }
            state.totalCount -= 1
        }
        return state
    }
    package static func applyingReplace(_ previous: ExportedInvitation, with new: ExportedInvitation, to state: State) -> State {
        var state = state
        state.list = state.list ?? []
        if isLink(previous), isLink(new) {
            state.revokedList = state.revokedList ?? []
            state.list?.removeAll { $0.link == previous.link }
            state.list?.insert(new, at: 0)
            state.revokedList?.insert(revoked(previous), at: 0)
            state.revokedList?.sort { ($0.date ?? 0) > ($1.date ?? 0) }
        }
        return state
    }
    static func applying(_ result: RevokeExportedInvitationResult?, to state: State) -> State {
        switch result {
        case let .update(invitation)?: return applyingUpdate(invitation, to: state)
        case let .replace(previous, new)?: return applyingReplace(previous, with: new, to: state)
        case nil: return state
        }
    }
    private func update(_ f: (State) -> State) { statePromise.set(stateValue.modify(f)) }
    public func importers(for invitation: ExportedInvitation) -> (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext) {
        let key = invitation.link ?? ""
        if let cached = importers[key] { return cached }
        let made = (joined: engine.peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: invitation, requested: false)),
                    requested: engine.peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: invitation, requested: true)))
        importers[key] = made
        return made
    }
    public func create(title: String?, expireDate: Int32?, usageLimit: Int32?, requestNeeded: Bool?, pricing: StarsSubscriptionPricing?) -> Signal<ExportedInvitation?, NoError> {
        engine.peers.createPeerExportedInvitation(peerId: peerId, title: title, expireDate: expireDate, usageLimit: usageLimit, requestNeeded: requestNeeded, subscriptionPricing: pricing)
        |> `catch` { _ in Signal<ExportedInvitation?, NoError>.single(nil) } |> deliverOnMainQueue |> map { [weak self] invitation -> ExportedInvitation? in
            let created = invitation.flatMap { Self.isLink($0) ? $0 : nil }
            self?.update { state in
                var state = state
                state.list = state.list ?? []
                if let created {
                    state.list?.insert(created, at: 0)
                    state.totalCount += 1
                }
                return state
            }
            return created
        } |> take(1)
    }
    public func edit(link: String, title: String?, expireDate: Int32?, usageLimit: Int32?, requestNeeded: Bool?) -> Signal<Never, EditPeerExportedInvitationError> {
        engine.peers.editPeerExportedInvitation(peerId: peerId, link: link, title: title, expireDate: expireDate, usageLimit: usageLimit, requestNeeded: requestNeeded)
        |> deliverOnMainQueue |> mapToSignal { [weak self] invitation -> Signal<Never, EditPeerExportedInvitationError> in
            self?.update { state in
                var state = state
                state.list = state.list ?? []
                if let invitation, Self.isLink(invitation), let index = state.list?.firstIndex(where: { $0.link == invitation.link }) { state.list?[index] = invitation }
                return state
            }
            return .complete()
        }
    }
    public func revoke(link: String) -> Signal<Never, RevokePeerExportedInvitationError> {
        revoke(link: link, onCountChanged: nil)
    }
    func revoke(link: String, onCountChanged: (() -> Void)?) -> Signal<Never, RevokePeerExportedInvitationError> {
        engine.peers.revokePeerExportedInvitation(peerId: peerId, link: link) |> deliverOnMainQueue
        |> mapToSignal { [weak self] result -> Signal<Never, RevokePeerExportedInvitationError> in
            self?.update { Self.applying(result, to: $0) }
            if case let .update(invitation)? = result, Self.isLink(invitation) {
                onCountChanged?()
            }
            return .complete()
        }
    }
    public func delete(link: String) -> Signal<Never, DeletePeerExportedInvitationError> {
        engine.peers.deletePeerExportedInvitation(peerId: peerId, link: link) |> deliverOnMainQueue |> afterCompleted { [weak self] in
            self?.update { state in
                var state = state
                state.revokedList = state.revokedList ?? []
                state.revokedList?.removeAll { $0.link == link }
                state.totalRevokedCount -= 1
                return state
            }
        }
    }
    public func deleteAllRevoked() -> Signal<Never, NoError> {
        engine.peers.deleteAllRevokedPeerExportedInvitations(peerId: peerId, adminId: adminId ?? engine.account.peerId)
        |> deliverOnMainQueue |> afterCompleted { [weak self] in
            self?.update { state in
                var state = state
                state.revokedList?.removeAll()
                (state.totalRevokedCount, state.nextRevoked, state.revokedLoaded) = (0, nil, true)
                return state
            }
        }
    }
    func loadCreators() {
        creatorsDisposable.set((engine.peers.peerExportedInvitationsCreators(peerId: peerId) |> deliverOnMainQueue).start(next: { [weak self] creators in
            self?.update { state in
                var state = state
                state.creators = creators
                return state
            }
        }))
    }
    public func loadNext(_ forceRevoked: Bool = false) {
        let revoked = forceRevoked || stateValue.with { $0.activeLoaded }
        guard stateValue.with({ revoked ? !$0.revokedLoaded : !$0.activeLoaded }) else { return }
        let offset = stateValue.with { revoked ? $0.nextRevoked : $0.next }
        let signal = engine.peers.direct_peerExportedInvitations(peerId: peerId, revoked: revoked, adminId: adminId, offsetLink: offset) |> deliverOnMainQueue
        listDisposable.set(signal.start(next: { [weak self] page in
            self?.update { state in
                var state = state
                let items = (page?.list ?? []).filter(Self.isLink)
                if revoked {
                    (state.revokedList, state.totalRevokedCount) = ((state.revokedList ?? []) + items, page?.totalCount ?? 0)
                    (state.revokedLoaded, state.nextRevoked) = (state.revokedList?.count == Int(state.totalRevokedCount), state.revokedList?.last)
                } else {
                    (state.list, state.totalCount) = ((state.list ?? []) + items, page?.totalCount ?? 0)
                    (state.activeLoaded, state.next) = (state.list?.count == Int(state.totalCount), state.list?.last)
                }
                return state
            }
        }), forKey: revoked)
    }
}
