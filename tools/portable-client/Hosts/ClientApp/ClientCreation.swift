import ClientUploads
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

protocol ClientGroups: AnyObject {
    func create(_ title: String, _ people: [PeerId], timer: Int32) -> Signal<CreateGroupResult?, CreateGroupError>
    func setPhoto(_ photo: Attachment, of group: PeerId) -> Signal<Never, UploadPeerPhotoError>
}

final class ClientEngineGroups: ClientGroups {
    private let peers: TelegramEngine.Peers

    init(_ engine: TelegramEngine) { peers = engine.peers }

    func create(_ title: String, _ people: [PeerId], timer: Int32) -> Signal<CreateGroupResult?, CreateGroupError> { peers.createGroup(title: title, peerIds: people, ttlPeriod: timer) }

    func setPhoto(_ photo: Attachment, of group: PeerId) -> Signal<Never, UploadPeerPhotoError> {
        peers.updatePeerPhoto(peerId: group, photo: peers.uploadedPeerPhoto(resource: EngineMediaResource(photo.resource)), mapResourceToAvatarSizes: { _, _ in .single([:]) }) |> ignoreValues
    }
}

final class ClientCreation {
    private unowned let account: ClientAccount
    private let avatars: ClientAvatars
    private let watching = MetaDisposable()
    private var timer: Int32 = 0
    private var refused: [PeerId: [Peer]] = [:]
    private(set) var limit = 0

    init(_ account: ClientAccount, avatars: ClientAvatars) {
        (self.account, self.avatars) = (account, avatars)
        watching.set((configuration |> deliverOnMainQueue).start(next: { [weak self] in self?.limit = Int($0.maxGroupMemberCount) }))
    }

    deinit { watching.dispose() }

    private var configuration: Signal<EngineConfiguration.Limits, NoError> { account.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.Limits()) }

    var limits: Signal<[String: Value], NoError> { configuration |> map { ["maxGroupMembers": .int(Int($0.maxGroupMemberCount)), "maxSupergroupMembers": .int(Int($0.maxSupergroupMemberCount))] } }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case let .names(ids):
            let people = [account.account.peerId] + Self.people(ids)
            return account.engine.data.get(EngineDataList(people.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> deliverOnMainQueue |> map { [avatars] in
                .list($0.compactMap { $0 }.map { LoomAppDataInviteRecords.peerName($0, id: $0.id.toInt64(), avatar: avatars.name($0._asPeer())) })
            }
        case .privacyTimer:
            return account.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalAutoremoveTimeout()) |> deliverOnMainQueue |> map { [weak self] in
                self?.timer = $0 ?? 0
                return ["available": true, "timeout": .int(Int($0 ?? 0))]
            }
        case .publicChannels(false): return .single(["ready": true, "requiresUsername": false, "channels": []])
        default: return nil
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        guard case let .createGroup(title, ids, picked, _, _, false) = fields else { return false }
        call.waiveTimeout()
        let timer = picked.asInt.map { Int32(clamping: $0) } ?? timer
        call.onCancel((account.groups.create(title, Self.people(ids), timer: timer) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let result else { return call.fail("failed") }
            self?.refused[result.peerId] = result.result.forbiddenPeers.map { $0.peer._asPeer() }
            call.reply(.string(String(result.peerId.toInt64())))
        }, error: { [weak self] in call.fail(self?.reason($0) ?? "failed") }).dispose)
        return true
    }

    private func reason(_ error: CreateGroupError) -> Value {
        switch error {
        case .privacy: return "privacy"
        case .tooMuchJoined: return ["message": .string(account.labels.text("Create.ChannelsTooMuch"))]
        case let .serverProvided(text): return ["message": .string(text)]
        case .generic, .restricted: return "failed"
        }
    }

    func takeRefused(_ group: PeerId) -> [Peer] { refused.removeValue(forKey: group) ?? [] }

    static func people(_ ids: [Value]) -> [PeerId] { ids.compactMap { $0.asString.flatMap(Int64.init).map { PeerId($0) } } }
}

private final class ClientGroupPhoto {
    private(set) var made: Attachment?
    private let photos: Attachments
    private let avatars: ClientAvatars

    init(_ photos: Attachments, _ avatars: ClientAvatars) { (self.photos, self.avatars) = (photos, avatars) }

    deinit { set(nil) }

    func set(_ photo: Attachment?) {
        if let made {
            avatars.forget(photos.previewFile(made))
            photos.discard(made)
        }
        made = photo
    }

    func take() -> Attachment? {
        guard let made else { return nil }
        photos.keep(made)
        avatars.forget(photos.previewFile(made))
        self.made = nil
        return made
    }
}

extension ClientPages {
    private static let creates: Set<String> = ["newGroup"]

    func placeCompose() throws {
        let made = try app.screen("chatlist.header-control", background: "card", state: ["presentsMenu": true, "presentation": ["kind": "compose"]]) { [weak app] libraries in
            libraries.implementAction("ui.menu") { arguments, call in
                guard arguments.count == 2, let event = arguments[0].asString else { return }
                app?.choose(ClientMenus.kept(arguments[1].asList ?? [], Self.creates)) { call.send(event, [$0]) }
            }
        }
        made.emitted = { [weak self, weak made] name, arguments in
            switch name {
            case "menu": return made?.send("composeMenu", [["kind": "chats"]]) == true
            case "composeMenuSelection":
                if ClientMenus.name(arguments.first) == "newGroup" { self?.newGroup() }
                return true
            default: return false
            }
        }
        app.place(made, "create")
    }

    func newGroup() {
        let picker = memberPicker(excluding: [])
        picker.proceed = { [weak self] in self?.createGroup(with: $0) }
        clear()
        if let screen = push("create.group.members", ClientMemberPicker.state(limit: 0, isNewGroup: true), title: "", focus: ["search"], extend: { picker.install($0) }, { _, _ in }) { picker.start(screen) }
    }

    func createGroup(with people: [PeerId]) {
        let ids = Value.list(people.map { .string(String($0.toInt64())) }), photo = photos.map { ClientGroupPhoto($0, avatars) }
        push("group.create", ["peerIds": ids, "initialPeers": ids, "reportErrors": true], title: "", button: "Compose.Create", focus: ["name"], extend: { [weak self] libraries in
            libraries.implementAction("ui.pickPeers") { arguments, call in self?.addMembers(arguments, call) }
        }) { [weak self] value, screen in
            guard let self, let screen, self.isOpen(screen) else { return }
            switch value {
            case "pickPhoto": self.pickPhoto(photo, on: screen)
            case "removePhoto": photo?.set(nil)
            default: if let id = value.asList?.first?.asString.flatMap(Int64.init) { self.created(PeerId(id), photo: photo?.take()) }
            }
        }
    }

    private func addMembers(_ arguments: [Value], _ call: LoomCall) {
        guard arguments.count == 2, let event = arguments[0].asString, let options = arguments[1].fields, let screen = call.origin as? Screen, screen.value("creating") != true else { return }
        let present = ClientCreation.people(options["exclude"]?.asList ?? []), room = account.creation.limit - present.count
        guard room > 0 else { return ask(ClientDialog(text: labels.text("Compose.CreateGroup.LimitError"), single: true)) }
        pickMembers(options["title"]?.asString ?? "", excluding: Set(present), limit: room) { call.send(event, [.list($0.map { .string(String($0.id.toInt64())) })]) }
    }

    private func pickPhoto(_ photo: ClientGroupPhoto?, on screen: Screen) {
        photos?.choosePhoto { [weak self, weak screen] result in
            guard let self, let photos = self.photos else { return }
            guard let screen, let photo, self.isOpen(screen), screen.value("creating") != true else {
                if case let .success(made) = result { photos.discard(made) }
                return
            }
            guard case let .success(made) = result else { return self.failedPhoto() }
            photo.set(made)
            screen.send("pickedPhoto", [.string(self.avatars.name(photos.previewFile(made)))])
        }
    }

    private func created(_ group: PeerId, photo: Attachment?) {
        let refused = account.creation.takeRefused(group)
        if let photo { let _ = (account.groups.setPhoto(photo, of: group) |> deliverOnMainQueue).start(error: { [weak self] _ in self?.failedPhoto() }) }
        chat(group)
        guard !refused.isEmpty else { return }
        let names = refused.map(labels.person)
        let text = names.count == 1 ? labels.text("InviteFailed.Text.Single", names[0]) : names.joined(separator: ", ") + "\n\n" + labels.text("InviteFailed.Text.Multiple_other", String(names.count))
        ask(ClientDialog(title: labels.text("InviteFailed.Title"), text: text, single: true))
    }

    private func failedPhoto() { ask(ClientDialog(text: labels.text("SoundsActions.PhotoChangeFailed"), single: true)) }
}
