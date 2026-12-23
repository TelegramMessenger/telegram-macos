import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

protocol ClientInviteLinkBackend: AnyObject {
    func inviteLinks(_ id: PeerId, adminId: PeerId?) -> Signal<LoomAppDataUpdate, NoError>
    func inviteLinkDetails(_ id: PeerId, link: String) -> Signal<LoomAppDataUpdate, NoError>
    func moreInviteLinks(_ id: PeerId, adminId: PeerId?)
    func moreInviteImporters(_ id: PeerId, link: String, requested: Bool)
    func create(_ id: PeerId, _ spec: LoomAppDataInviteRecords.CreateSpec) -> Signal<String?, NoError>
    func edit(_ id: PeerId, link: String, _ spec: LoomAppDataInviteRecords.EditSpec) -> Signal<Bool, NoError>
    func revoke(_ id: PeerId, link: String) -> Signal<Void, ClientFailure>
    func delete(_ id: PeerId, link: String) -> Signal<Void, ClientFailure>
    func deleteAllRevoked(_ id: PeerId, adminId: PeerId?) -> Signal<Void, ClientFailure>
}

final class ClientEngineInviteLinks: ClientInviteLinkBackend {
    private let engine: TelegramEngine
    private let avatars: ClientAvatars
    private var stores: [String: WeakInviteStore] = [:]

    init(_ engine: TelegramEngine, avatars: ClientAvatars) {
        (self.engine, self.avatars) = (engine, avatars)
    }

    private func store(_ id: PeerId, adminId: PeerId?) -> LoomAppDataInviteLinkStore {
        let key = LoomAppDataInviteRecords.storeKey(id, adminId: adminId)
        if let existing = stores[key]?.store { return existing }
        let made = LoomAppDataInviteLinkStore(engine: engine, peerId: id, adminId: adminId, admins: nil)
        stores = stores.filter { $0.value.store != nil }
        stores[key] = WeakInviteStore(made)
        return made
    }

    private func holding(_ id: PeerId, link: String) -> (LoomAppDataInviteLinkStore, ExportedInvitation)? {
        for entry in stores.values {
            if let store = entry.store, store.peerId == id, let invitation = store.current.invitation(link) {
                return (store, invitation)
            }
        }
        return nil
    }

    func inviteLinks(_ id: PeerId, adminId: PeerId?) -> Signal<LoomAppDataUpdate, NoError> {
        let store = store(id, adminId: adminId)
        let chat = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
        let creator = adminId.map { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) } ?? .single(nil)
        return combineLatest(store.state, chat, creator) |> mapToSignal { [avatars] state, chat, creator -> Signal<LoomAppDataUpdate, NoError> in
            guard let chat else { return .complete() }
            let isAdmin = adminId != nil
            let permanent = isAdmin || chat.addressName == nil ? state.list?.first(where: \.isPermanent) : nil
            let joined: Signal<[Peer], NoError> = permanent.map { permanent in
                store.importers(for: permanent).joined.state |> map { $0.importers.prefix(3).compactMap(\.peer.peer) }
            } ?? .single([])
            let creators = (state.creators ?? []).compactMap { entry in entry.peer.peer.map { LoomAppDataInviteRecords.Creator(peer: $0, count: entry.count) } }
            return joined |> map { joined in
                let value = LoomAppDataInviteRecords.inviteLinks(state: state, chat: chat._asPeer(), creator: creator?._asPeer(), isAdmin: isAdmin, joined: joined, creators: creators, prefix: "https://t.me/", avatar: { avatars.name($0) })
                return LoomAppDataUpdate(value, native: joined + creators.map(\.peer))
            }
        }
    }

    func inviteLinkDetails(_ id: PeerId, link: String) -> Signal<LoomAppDataUpdate, NoError> {
        let source: Signal<(LoomAppDataInviteLinkStore, ExportedInvitation)?, NoError>
        if let found = holding(id, link: link) {
            source = .single(found)
        } else {
            source = engine.data.get(TelegramEngine.EngineData.Item.Peer.ExportedInvitation(id: id)) |> deliverOnMainQueue |> map { [weak self] invitation in
                guard let self, let invitation, invitation.link == link else { return nil }
                return (self.store(id, adminId: nil), invitation)
            }
        }
        return source |> mapToSignal { [weak self, avatars] found -> Signal<LoomAppDataUpdate, NoError> in
            guard let self, let (store, invitation) = found else { return .single(LoomAppDataUpdate(.null)) }
            guard case let .link(_, _, _, _, _, adminId, _, _, _, _, _, _, _) = invitation else { return .single(LoomAppDataUpdate(.null)) }
            let importers = store.importers(for: invitation)
            let admin = self.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: adminId))
            return combineLatest(admin, importers.joined.state, importers.requested.state) |> map { admin, joined, requested in
                func pack(_ state: PeerInvitationImportersState) -> LoomAppDataInviteRecords.Importers {
                    let items = state.importers.compactMap { importer in importer.peer.peer.map { LoomAppDataInviteRecords.Importer(peer: $0, date: importer.date, viaFolder: importer.joinedViaFolderLink) } }
                    return LoomAppDataInviteRecords.Importers(count: state.count, canLoadMore: state.canLoadMore, items: items)
                }
                let projected = LoomAppDataInviteRecords.inviteLinkDetails(url: link, invitation: invitation, admin: admin?._asPeer(), joined: pack(joined), requested: pack(requested), isVisible: { _ in true }, avatar: { avatars.name($0) })
                return LoomAppDataUpdate(projected.value, native: projected.native)
            }
        }
    }

    func moreInviteLinks(_ id: PeerId, adminId: PeerId?) {
        let store = store(id, adminId: adminId)
        if store.current.canLoadMore { store.loadNext() }
    }

    func moreInviteImporters(_ id: PeerId, link: String, requested: Bool) {
        guard let (store, invitation) = holding(id, link: link) else { return }
        let importers = store.importers(for: invitation)
        (requested ? importers.requested : importers.joined).loadMore()
    }

    func create(_ id: PeerId, _ spec: LoomAppDataInviteRecords.CreateSpec) -> Signal<String?, NoError> {
        store(id, adminId: nil).create(title: spec.title, expireDate: spec.expireDate, usageLimit: spec.usageLimit, requestNeeded: spec.requestNeeded, pricing: spec.pricing) |> map { $0?.link }
    }

    func edit(_ id: PeerId, link: String, _ spec: LoomAppDataInviteRecords.EditSpec) -> Signal<Bool, NoError> {
        guard let (store, _) = holding(id, link: link) else { return .single(false) }
        return store.edit(link: link, title: spec.title, expireDate: spec.expireDate, usageLimit: spec.usageLimit, requestNeeded: spec.requestNeeded)
            |> map { _ in true }
            |> then(.single(true))
            |> `catch` { _ in .single(false) }
            |> take(1)
    }

    func revoke(_ id: PeerId, link: String) -> Signal<Void, ClientFailure> {
        let signal: Signal<Never, RevokePeerExportedInvitationError>
        if let (store, _) = holding(id, link: link) {
            if store.adminId != nil {
                signal = store.revoke(link: link) { [weak self] in
                    self?.stores[LoomAppDataInviteRecords.storeKey(id, adminId: nil)]?.store?.loadCreators()
                }
            } else {
                signal = store.revoke(link: link)
            }
        } else {
            signal = engine.peers.revokePeerExportedInvitation(peerId: id, link: link) |> ignoreValues
        }
        return signal |> map { _ in } |> mapError { _ in .text("failed") } |> then(.single(()))
    }

    func delete(_ id: PeerId, link: String) -> Signal<Void, ClientFailure> {
        guard let (store, invitation) = holding(id, link: link), invitation.isRevoked else { return .fail(.text("failed")) }
        return store.delete(link: link) |> map { _ in } |> mapError { _ in .text("failed") } |> then(.single(()))
    }

    func deleteAllRevoked(_ id: PeerId, adminId: PeerId?) -> Signal<Void, ClientFailure> {
        let store = store(id, adminId: adminId)
        guard store.current.revokedList?.isEmpty == false else { return .fail(.text("failed")) }
        return store.deleteAllRevoked() |> map { _ in } |> castError(ClientFailure.self) |> then(.single(()))
    }
}

private final class WeakInviteStore {
    weak var store: LoomAppDataInviteLinkStore?
    init(_ store: LoomAppDataInviteLinkStore) { self.store = store }
}

final class ClientInviteLinks {
    static let screens: Set<String> = ["invite.links", "invite.edit", "invite.details"]
    private let backend: any ClientInviteLinkBackend

    init(_ account: Account, engine: TelegramEngine, avatars: ClientAvatars, sample: Bool) {
        backend = sample ? ClientSampleInvites(account, avatars: avatars) : ClientEngineInviteLinks(engine, avatars: avatars)
    }

    init(backend: any ClientInviteLinkBackend) {
        self.backend = backend
    }

    private static func peerId(_ text: String) -> PeerId? { Int64(text).map(PeerId.init) }

    private static func optionalPeerId(_ text: String?) -> PeerId? {
        guard let text, !text.isEmpty else { return nil }
        return Int64(text).map(PeerId.init)
    }

    static func configValue(_ value: Any?) -> Value {
        guard let value else { return .null }
        switch value {
        case let flag as Bool: return .bool(flag)
        case let number as Int: return .int(number)
        case let number as Int64: return .int(Int(clamping: number))
        case let number as Int32: return .int(Int(number))
        case let number as Double:
            if number.isFinite, number.rounded() == number, abs(number) < 9.0e15 { return .int(Int(number)) }
            return number.isFinite ? .double(number) : .null
        case let text as String: return .string(text)
        default: return .null
        }
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        switch fields {
        case let .inviteLinks(id, adminId):
            guard let peerId = Self.peerId(id) else { return nil }
            return backend.inviteLinks(peerId, adminId: Self.optionalPeerId(adminId))
        case let .inviteLinkDetails(id, link):
            guard let peerId = Self.peerId(id) else { return nil }
            return backend.inviteLinkDetails(peerId, link: link)
        default: return nil
        }
    }

    func perform(_ fields: LoomActionRequest.Fields) {
        switch fields {
        case let .moreInviteLinks(id, adminId):
            if let peerId = Self.peerId(id) { backend.moreInviteLinks(peerId, adminId: Self.optionalPeerId(adminId)) }
        case let .moreInviteImporters(id, link, requested):
            if let peerId = Self.peerId(id) { backend.moreInviteImporters(peerId, link: link, requested: requested) }
        default: break
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        func complete<E>(_ signal: Signal<Void, E>) {
            call.waiveTimeout()
            call.onCancel((signal |> deliverOnMainQueue).start(error: { _ in call.fail("failed") }, completed: { call.reply(.null) }).dispose)
        }
        switch fields {
        case let .createInviteLink(id, spec):
            guard let peerId = Self.peerId(id) else { call.fail("failed"); return true }
            let parsed = LoomAppDataInviteRecords.createSpec(spec)
            call.waiveTimeout()
            call.onCancel((backend.create(peerId, parsed) |> deliverOnMainQueue).start(next: { url in
                guard let url else { return call.fail("failed") }
                call.reply(.string(url))
            }).dispose)
            return true
        case let .editInviteLink(id, link, spec):
            guard let peerId = Self.peerId(id) else { call.fail("failed"); return true }
            let parsed = LoomAppDataInviteRecords.editSpec(spec)
            call.waiveTimeout()
            call.onCancel((backend.edit(peerId, link: link, parsed) |> deliverOnMainQueue).start(next: { ok in
                if ok { call.reply(.bool(true)) } else { call.fail("failed") }
            }).dispose)
            return true
        case let .revokeInviteLink(id, link) where !link.isEmpty:
            guard let peerId = Self.peerId(id) else { call.fail("failed"); return true }
            complete(backend.revoke(peerId, link: link))
            return true
        case let .deleteInviteLink(id, link):
            guard let peerId = Self.peerId(id) else { call.fail("failed"); return true }
            complete(backend.delete(peerId, link: link))
            return true
        case let .deleteRevokedInviteLinks(id, adminId):
            guard let peerId = Self.peerId(id) else { call.fail("failed"); return true }
            complete(backend.deleteAllRevoked(peerId, adminId: Self.optionalPeerId(adminId)))
            return true
        default: return false
        }
    }
}

extension ClientPages {
    func openInviteLinks(_ state: [String: Value]) {
        if let screen = make("invite.links", state, extend: { [weak self] in self?.connectInvite($0) }) {
            push("invite.links", screen)
        }
    }

    func showInviteModal(_ id: String, _ state: [String: Value], event: String, origin: Screen?) {
        guard id == "invite.details" || id == "invite.edit" else { return unavailable() }
        let button = id == "invite.edit" ? "EditInvitation.OK.Create" : "ExportedInvitation.Done"
        let made = make(id, state, extend: { [weak self] in self?.connectInvite($0) })
        guard let made else { return }
        show(made, button: button, size: CGSize(width: 340, height: 350), isAbove: true) { result in
            if !event.isEmpty { _ = origin?.send(event, [result]) }
        }
    }

    func forwardInviteModal(_ id: String, _ state: [String: Value], tag: String) {
        guard id == "invite.edit" else { return unavailable() }
        let made = make(id, state, extend: { [weak self] in self?.connectInvite($0) })
        guard let made else { return }
        replaceModal(made, button: "EditInvitation.OK.Create", size: CGSize(width: 340, height: 350), tag: tag)
    }

    func connectInvite(_ libraries: LoomLibraries) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func values(_ arguments: [Value], _ index: Int) -> [String: Value] {
            arguments.indices.contains(index) ? arguments[index].fields?.reduce(into: [:]) { $0[$1.key] = $1.value } ?? [:] : [:]
        }
        for name in ["ui.open", "ui.push"] {
            libraries.implementAction(name) { [weak self] arguments, _ in
                let target = text(arguments, 0)
                if target == "invite.links" { self?.openInviteLinks(values(arguments, 1)) }
                else { self?.open(target, values(arguments, 1)) }
            }
        }
        libraries.implementAction("ui.modal") { [weak self] arguments, call in
            let target = text(arguments, 0)
            if target == "invite.details" || target == "invite.edit" {
                self?.showInviteModal(target, values(arguments, 1), event: text(arguments, 2), origin: call.origin as? Screen)
            } else {
                self?.unavailable()
            }
        }
        libraries.implementAction("ui.forward") { [weak self] arguments, _ in
            self?.forwardInviteModal(text(arguments, 0), values(arguments, 1), tag: text(arguments, 2))
        }
        libraries.implementAction("ui.share") { [weak self] _, _ in self?.unavailable() }
        libraries.implementAction("ui.success") { _, _ in }
        libraries.implementAction("ui.pickDate") { [weak self] arguments, call in
            let event = text(arguments, 0)
            let now = Int(Date().timeIntervalSince1970)
            let raw = arguments.indices.contains(1) ? (arguments[1].asDouble.map { Int($0) } ?? arguments[1].asInt) : nil
            let initial = raw ?? (now + 604_800)
            let state: [String: Value] = ["initialDate": .int(initial), "now": .int(now), "onlyFuture": true]
            self?.pickInviteDate(state) { value in
                if !event.isEmpty, value != .null { call.send(event, [value]) }
            }
        }
        libraries.implementAction("ui.pickNumber") { [weak self] arguments, call in
            let event = text(arguments, 0)
            let current = arguments.indices.contains(1) ? arguments[1].asInt : nil
            let title = text(arguments, 2)
            let placeholder = text(arguments, 3)
            let doneTitle = text(arguments, 4)
            let state: [String: Value] = [
                "promptTitle": .string(title), "placeholder": .string(placeholder),
                "text": .string(current.map(String.init) ?? ""), "allowEmpty": true, "limit": .int(10),
            ]
            self?.pickInviteNumber(state, button: doneTitle.isEmpty ? "Modal.Save" : doneTitle) { value in
                guard !event.isEmpty, let raw = value.asString else { return }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    call.send(event, [.null])
                } else if let number = Int(trimmed), number >= 1 {
                    call.send(event, [.int(number)])
                }
            }
        }
    }

    private func pickInviteDate(_ state: [String: Value], _ done: @escaping (Value) -> Void) {
        let screen = make("calendar.picker", state, background: "card") { [weak self] libraries in
            libraries.implementAction("navigate.back") { _, _ in self?.closeModal() }
        }
        if let screen { show(screen, size: CGSize(width: 300, height: 300), isAbove: true, done) }
    }

    private func pickInviteNumber(_ state: [String: Value], button: String, _ done: @escaping (Value) -> Void) {
        let screen = make("input.text", state) { [weak self] libraries in
            libraries.implementAction("navigate.back") { _, _ in self?.closeModal() }
        }
        if let screen { show(screen, button: button, focus: ["text"], size: CGSize(width: 340, height: 200), isAbove: true, done) }
    }
}
