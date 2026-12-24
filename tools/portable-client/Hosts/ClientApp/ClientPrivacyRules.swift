import Foundation
import LoomCore
import Postbox
import SettingsRules
import SwiftSignalKit
import TelegramCore

final class ClientPrivacyRules {
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let drafts = Promise<PrivacyRuleEdit?>(nil)
    private let picking = MetaDisposable()
    private(set) var draft: PrivacyRuleEdit? { didSet { drafts.set(.single(draft)) } }
    private var feeDraft: PrivacyFeeExceptions?

    var feePeers: [PeerId: SelectivePrivacyPeer] { feeDraft?.peers ?? [:] }

    init(_ account: Account, labels: ClientLabels, avatars: ClientAvatars) { (self.account, self.labels, self.avatars) = (account, labels, avatars) }

    deinit { picking.dispose() }

    var value: Signal<Value, NoError> {
        let postbox = account.postbox, id = account.peerId
        return drafts.get() |> mapToSignal { draft in
            postbox.transaction { transaction -> Value in
                let user = transaction.getPeer(id) as? TelegramUser, birthday = (transaction.getPeerCachedData(peerId: id) as? CachedUserData)?.birthday
                return draft?.record(premium: user?.isPremium == true, phone: user?.phone, hasBirthday: birthday != nil) ?? .null
            }
        }
    }

    func open(_ kind: String, _ settings: AccountPrivacySettings) -> Bool {
        picking.set(nil)
        feeDraft = nil
        draft = SelectivePrivacySettingsKind(rawValue: kind).map { PrivacyRuleEdit(PrivacyRuleInput(shortcut: $0, settings: settings)) }
        return draft != nil
    }

    func openFeeExceptions(_ settings: AccountPrivacySettings) {
        picking.set(nil)
        draft = nil
        feeDraft = PrivacyFeeExceptions(settings.noPaidMessages)
    }

    func commitFeeExceptions() -> SelectivePrivacySettings? {
        defer { feeDraft = nil }
        return feeDraft?.settings
    }

    func exceptions(_ list: String, _ title: String, on pages: ClientPages, sender: Screen? = nil) {
        if draft == nil, feeDraft != nil, list == "enable" {
            pages.push("settings.privacy.exceptions", ["data": peerItems(feePeers), "feeExceptions": true], title: title) { [weak self, weak pages, weak sender] value, screen in
                guard let self, let pages else { return }
                if let keys = value.asList?.compactMap(\.asString) {
                    self.keepFeePeers(keys)
                    self.notifyFees(sender)
                } else if value == "add" {
                    self.pickFeePeers(title, pages) { [weak self, weak screen, weak sender] in
                        guard let self else { return }
                        _ = screen?.send("picked", [self.peerItems(self.feePeers)])
                        self.notifyFees(sender)
                    }
                }
            }
            return
        }
        guard draft != nil else { return }
        pages.push("settings.privacy.exceptions", ["data": items(list)], title: title) { [weak self, weak pages] value, screen in
            guard let self, let pages else { return }
            if let keys = value.asList?.compactMap(\.asString) { self.keep(list, keys) } else if value == "add" { self.pick(list, title, pages) { [weak screen] in _ = screen?.send("picked", [self.items(list)]) } }
        }
    }

    private func sortedPeers(_ peers: [PeerId: SelectivePrivacyPeer]) -> [SelectivePrivacyPeer] {
        peers.values.sorted { (labels.person($0.peer), $0.peer.id) < (labels.person($1.peer), $1.peer.id) }
    }

    private func entries(_ list: String) -> [SelectivePrivacyPeer] { sortedPeers(draft?.peers(list) ?? [:]) }

    private func category(_ list: String) -> (id: String, isChosen: Bool)? { draft?.premium(list).map { ("premiumUsers", $0) } ?? draft?.bots(list).map { ("miniApps", $0) } }

    private func peerItems(_ peers: [PeerId: SelectivePrivacyPeer], chosen: [Value] = []) -> Value {
        let rows = sortedPeers(peers).map { entry -> Value in
            ["id": .string(String(entry.peer.id.toInt64())), "avatar": .string(avatars.name(entry.peer)), "title": .string(labels.person(entry.peer)), "participantCount": entry.participantCount.map { .int(Int($0)) } ?? .null]
        }
        return ["ready": true, "items": .list(chosen + rows)]
    }

    private func items(_ list: String) -> Value {
        let chosen: [Value] = category(list).flatMap { $0.isChosen ? [["id": .string($0.id), "category": .string($0.id), "avatar": .string("client." + $0.id)]] : nil } ?? []
        return peerItems(draft?.peers(list) ?? [:], chosen: chosen)
    }

    private func keepFeePeers(_ keys: [String]) {
        let kept = feePeers.filter { keys.contains(String($0.key.toInt64())) }
        feeDraft?.peers = kept
    }

    private func notifyFees(_ sender: Screen?) {
        guard let feeDraft else { return }
        _ = sender?.send("exceptionsUpdated", [selectivePrivacyPeerUsers(feeDraft.peers), .bool(feeDraft.changed)])
    }

    private func mergePeers(_ old: [PeerId: SelectivePrivacyPeer], _ keys: [String], _ done: @escaping ([PeerId: SelectivePrivacyPeer]) -> Void) {
        let postbox = account.postbox
        let merged = postbox.transaction { transaction in
            keys.compactMap(Int64.init).map { PeerId($0) }.reduce(into: [PeerId: SelectivePrivacyPeer]()) { result, id in
                let count = (transaction.getPeerCachedData(peerId: id) as? CachedChannelData)?.participantsSummary.memberCount
                result[id] = old[id] ?? transaction.getPeer(id).map { SelectivePrivacyPeer(peer: $0, participantCount: count) }
            }
        }
        picking.set((merged |> deliverOnMainQueue).start(next: done))
    }

    private func pickFeePeers(_ title: String, _ pages: ClientPages, _ done: @escaping () -> Void) {
        guard let feeDraft else { return }
        let old = feeDraft.peers
        let request = ClientPicker.Request(title: title, kinds: ["contacts", "bots", "groups"], isMultiple: true, selected: sortedPeers(old).map(\.peer))
        pages.pick(request) { [weak self] keys, _ in
            self?.mergePeers(old, keys) { peers in
                self?.feeDraft?.peers = peers
                done()
            }
        }
    }

    private func keep(_ list: String, _ keys: [String]) {
        guard let peers = draft?.peers(list) else { return }
        let chosen = category(list).map { keys.contains($0.id) } ?? false
        draft?.set(list, peers.filter { keys.contains(String($0.key.toInt64())) }, chosen: chosen)
    }

    private func pick(_ list: String, _ title: String, _ pages: ClientPages, _ done: @escaping () -> Void) {
        guard let old = draft?.peers(list) else { return }
        let category = category(list)
        let choices = category.map { [ClientPicker.Choice(id: $0.id, title: labels.text($0.id == "miniApps" ? "ChatList.Filter.MiniApps" : "ChatList.Filter.PremiumUsers"), avatar: "client." + $0.id)] } ?? []
        let request = ClientPicker.Request(title: title, kinds: ["contacts", "bots", "groups"], isMultiple: true, choices: choices, chosen: category?.isChosen == true ? Set(choices.map(\.id)) : [], selected: entries(list).map(\.peer))
        pages.pick(request) { [weak self] keys, _ in
            self?.mergePeers(old, keys) { peers in
                self?.draft?.set(list, peers, chosen: category.map { keys.contains($0.id) } ?? false)
                done()
            }
        }
    }
}
