import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientProfile {
    private weak var screen: Screen?
    private weak var pages: ClientPages?
    private let id: PeerId
    private let thread: Int64?
    private let engine: TelegramEngine
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let watching = DisposableSet()
    private var peer: Peer?
    private var topic: MessageHistoryThreadData?
    private var members: ClientMembers?
    private var shared: ClientShared?
    private var picked: String?
    private var savedMedia = false

    init(_ screen: Screen, _ place: PeerAndThreadId, engine: TelegramEngine, account: Account, labels: ClientLabels, avatars: ClientAvatars) {
        (self.screen, id, thread, self.engine, self.account, self.labels, self.avatars) = (screen, place.peerId, place.threadId, engine, account, labels, avatars)
    }

    deinit { watching.dispose() }

    func startSavedMedia(_ visibility: Signal<Bool, NoError>) {
        savedMedia = true
        screen?.draw { [weak self] name, canvas, rect in
            guard let self, let tab = self.screen?.value("tab").asString else { return false }
            return self.shared?.draw(name, canvas, rect, tab: tab) == true
        }
        watching.add((visibility |> deliverOnMainQueue).start(next: { [weak self] allowed in
            guard let self else { return }
            if allowed {
                self.shared = ClientShared(PeerAndThreadId(peerId: self.id, threadId: nil), account: self.account, labels: self.labels, pictures: self.avatars.pictures, savedMedia: true) { [weak self] in self?.present() }
            } else {
                self.shared = nil
                self.picked = nil
            }
            self.present()
        }))
    }

    private func start(on pages: ClientPages) {
        self.pages = pages
        if thread == nil, id.namespace == Namespaces.Peer.CloudGroup || id.namespace == Namespaces.Peer.CloudChannel {
            members = ClientMembers(account.postbox, account: account.peerId, peers: pages.account.peers, labels: labels, avatars: avatars, changed: { [weak self] in self?.present() }, failed: { [weak self] in self?.show($0) })
        }
        if id != account.peerId {
            shared = ClientShared(PeerAndThreadId(peerId: id, threadId: thread), account: account, labels: labels, pictures: avatars.pictures) { [weak self] in self?.present() }
            screen?.draw { [weak self, weak screen, avatars] name, canvas, rect in self?.shared?.draw(name, canvas, rect) == true || self?.pages?.icon(name, canvas, rect, screen) == true || avatars.draw(name, canvas, rect, on: screen) }
        }
        let topic = thread.map { ClientThread.data(account.postbox, id, $0) } ?? .single(nil)
        watching.add((combineLatest(account.viewTracker.peerView(id, updateData: true), topic) |> deliverOnMainQueue).start(next: { [weak self] in self?.update($0, $1) }))
    }

    private func update(_ view: PeerView, _ topic: MessageHistoryThreadData?) {
        guard let peer = peerViewMainPeer(view) else { return }
        self.peer = peer
        if let thread {
            let isGone = topic == nil && self.topic != nil
            self.topic = topic
            guard let topic else {
                if isGone {
                    screen?.show(["bar": .null])
                    pages?.close(screen)
                }
                return
            }
            screen?.show(["person": Self.facts(thread, topic, view, peer, labels: labels), "bar": Self.bar(topic.isEditable(in: peer))])
            return
        }
        let isEditable = id == account.peerId || ClientRights(peer, account: account.peerId).editsInfo
        screen?.show(["person": Self.facts(view, peer, account: account.peerId, labels: labels, avatars: avatars), "bar": Self.bar(isEditable)])
        members?.update(view)
    }

    private static func bar(_ isEditable: Bool) -> Value { isEditable ? ["title": "Navigation.Edit", "enabled": true] : .null }

    private var tabs: [String] { (members?.isShown == true ? ["members"] : []) + (shared?.kinds ?? []) }

    private var tab: String? { picked.flatMap { tabs.contains($0) ? $0 : nil } ?? tabs.first }

    private func present() {
        if let tab { shared?.open(tab) }
        var state: [String: Value] = ["tabs": .list(tabs.map { .string($0) }), "tab": .string(tab ?? ""), "members": .list(members?.rows ?? []), "management": members?.management ?? .null, "shared": tab.flatMap { shared?.value($0) } ?? .null]
        if savedMedia { state["loadingMedia"] = .bool(shared?.isLoading ?? false) }
        screen?.show(state)
    }

    func handleSavedMedia(_ name: String, _ value: String?, on pages: ClientPages) -> Bool {
        switch name {
        case "more":
            if let tab { shared?.more(tab) }
        case "tab":
            guard let value, tabs.contains(value) else { return false }
            picked = value
            present()
        case "message":
            guard let tab, screen?.value("tab").asString == tab, let value, let message = shared?.message(value, tab: tab) else { return false }
            pages.reveal(message)
        default: return false
        }
        return true
    }

    func handle(_ name: String, _ value: String, on pages: ClientPages) -> Bool {
        switch (name, value) {
        case ("more", _): more(on: pages)
        case ("tab", _):
            picked = value
            present()
        case ("message", _): if let message = ClientSharedRow.id(value) { pages.reveal(message) }
        case ("add", _): add()
        case ("action", "edit"):
            if let topic { pages.editTopic(PeerAndThreadId(peerId: id, threadId: thread), topic) } else if thread == nil, let peer { pages.edit(peer) }
        default:
            guard let action = ClientMemberAction(rawValue: name), let member = Int64(value) else { return false }
            members?.change(action, PeerId(member))
        }
        return true
    }

    private func more(on pages: ClientPages) {
        if self.pages == nil { start(on: pages) }
        guard let tab else { return }
        tab == "members" ? members?.more() : shared?.more(tab)
    }

    private func add() {
        guard let peer, let members else { return }
        let title = labels.text(labels.kind(peer) == "channel" ? "ChannelMembers.AddSubscribers" : "ChannelMembers.Select.Title"), isGroup = labels.isGroup(peer)
        pages?.pickMember(title, excluding: Set(members.ids)) { [weak self] person in
            guard let self else { return }
            let name = self.labels.person(person), dialog = ClientDialog(title: isGroup ? "" : title, text: isGroup ? self.labels.text("PeerInfo.Confirm.AddMember", name) : name, ok: self.labels.text("PeerInfo.Confirm.Add"))
            self.pages?.ask(dialog) { [weak self] in if $0 == "ok" { self?.members?.add(person.id) } }
        }
    }

    private func show(_ failure: ClientFailure) {
        guard case let .restricted(person) = failure else { return pages?.ask(failure.dialog(labels)) ?? () }
        let link = members?.invitation ?? ""
        watching.add((account.postbox.transaction { $0.getPeer(person) } |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else { return }
            self.pages?.ask(failure.dialog(self.labels, name: self.labels.person(peer), link: !link.isEmpty)) { if $0 == "ok", !link.isEmpty { _ = Screen.copy(link) } }
        }))
    }

    static func link(_ thread: Int64, in peer: Peer) -> String {
        "https://t.me/" + (peer.addressName.map { $0 + "/" } ?? "c/\(peer.id.id._internalGetInt64Value())/") + String(thread)
    }

    private static func facts(_ thread: Int64, _ topic: MessageHistoryThreadData, _ view: PeerView, _ peer: Peer, labels: ClientLabels) -> Value {
        ["title": .string(topic.info.title), "icon": .string(ClientTopicMark.icon + ClientTopicMark(thread, topic.info).spec), "status": .string(labels.text("PeerInfo.TopicStatus.In", labels.title(peer))), "kind": "topic",
         "link": .string(link(thread, in: peer)), "online": false, "me": false, "bot": false, "blocked": false, "member": true, "muted": .bool(topic.isMuted(in: view.notificationSettings))]
    }

    private static func facts(_ view: PeerView, _ peer: Peer, account: PeerId, labels: ClientLabels, avatars: ClientAvatars) -> Value {
        let user = peer as? TelegramUser, channel = peer as? TelegramChannel, data = view.cachedData
        let about = (data as? CachedUserData)?.about ?? (data as? CachedGroupData)?.about ?? (data as? CachedChannelData)?.about
        let member = channel.map { $0.participationStatus == .member } ?? (peer as? TelegramGroup).map { $0.membership == .Member } ?? true
        return [
            "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "status": .string(labels.status(view)), "online": .bool(labels.isOnline(view)), "me": .bool(peer.id == account),
            "kind": .string(labels.kind(peer)), "bot": .bool(user?.botInfo != nil), "callable": .bool(ClientCalls.canCall(view, from: account)), "phone": user?.phone.map { .string($0) } ?? .null, "username": peer.addressName.map { .string($0) } ?? .null, "about": about.map { .string($0) } ?? .null,
            "birthday": (data as? CachedUserData)?.birthday.map { .string(labels.birthday($0)) } ?? .null, "blocked": .bool((data as? CachedUserData)?.isBlocked == true), "member": .bool(member),
            "muted": .bool((view.notificationSettings as? TelegramPeerNotificationSettings)?.isMuted == true),
        ]
    }
}
