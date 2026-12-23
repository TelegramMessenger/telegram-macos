import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientRuleDraft {
    struct Rule: Equatable {
        let path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>
        let type: UpdateSelectiveAccountPrivacySettingsType
    }

    enum Change: Equatable {
        case rule(Rule, SelectivePrivacySettings), discovery(Bool), global(GlobalPrivacySettings)
    }

    static let rules: [String: Rule] = [
        "presence": Rule(path: \.presence, type: .presence), "groupInvitations": Rule(path: \.groupInvitations, type: .groupInvitations), "voiceCalls": Rule(path: \.voiceCalls, type: .voiceCalls),
        "profilePhoto": Rule(path: \.profilePhoto, type: .profilePhoto), "forwards": Rule(path: \.forwards, type: .forwards), "phoneNumber": Rule(path: \.phoneNumber, type: .phoneNumber),
        "voiceMessages": Rule(path: \.voiceMessages, type: .voiceMessages), "bio": Rule(path: \.bio, type: .bio), "birthday": Rule(path: \.birthday, type: .birthday), "savedMusic": Rule(path: \.savedMusic, type: .savedMusic),
        "gifts": Rule(path: \.giftsAutoSave, type: .giftsAutoSave),
    ]
    static let direct = Rule(path: \.voiceCallsP2P, type: .voiceCallsP2P)
    static let categories = ["groupInvitations": "premiumUsers", "gifts": "miniApps"]
    private static let giftKinds: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("premium", .premium), ("channel", .channel)]

    let kind: String
    private let opened: AccountPrivacySettings
    private(set) var rule: ClientRule
    private(set) var calls: ClientRule?

    init?(_ kind: String, _ settings: AccountPrivacySettings) {
        guard let path = Self.rules[kind]?.path else { return nil }
        (self.kind, opened, rule, calls) = (kind, settings, ClientRule(settings[keyPath: path]), kind == "voiceCalls" ? ClientRule(settings.voiceCallsP2P) : nil)
    }

    func category(_ list: String) -> String? { list == "enable" ? Self.categories[kind] : nil }

    func isChosen(_ list: String) -> Bool { category(list).map { $0 == "miniApps" ? rule.bots : rule.premium } ?? false }

    func peers(_ list: String) -> [PeerId: SelectivePrivacyPeer] {
        let rule = list.hasPrefix("p2p.") ? calls : rule
        return (list.hasSuffix("enable") ? rule?.allowed : rule?.denied) ?? [:]
    }

    mutating func set(_ list: String, _ peers: [PeerId: SelectivePrivacyPeer], chosen: Bool) {
        func changed(_ rule: ClientRule) -> ClientRule {
            var rule = rule
            let others = (list.hasSuffix("enable") ? rule.denied : rule.allowed).filter { peers[$0.key] == nil }
            (rule.allowed, rule.denied) = list.hasSuffix("enable") ? (peers, others) : (others, peers)
            return rule
        }
        guard !list.hasPrefix("p2p.") else { return calls = calls.map(changed) }
        rule = changed(rule)
        switch category(list) {
        case "miniApps": rule.bots = chosen
        case "premiumUsers": rule.premium = chosen
        default: break
        }
    }

    func record(premium: Bool, phone: String?, hasBirthday: Bool) -> Value {
        func users(_ list: String) -> Value { .list(peers(list).values.map { .int($0.userCount) }) }
        let global = opened.globalSettings
        return [
            "kind": .string(kind), "premium": .bool(premium), "phone": kind == "phoneNumber" ? phone.map { .string($0) } ?? .null : .null, "enableForPremium": .bool(rule.premium), "enableForBots": .bool(rule.bots),
            "exceptionUsers": ["disable": users("disable"), "enable": users("enable"), "p2pDisable": users("p2p.disable"), "p2pEnable": users("p2p.enable")],
            "hasBirthday": .bool(hasBirthday), "hasFallbackPhoto": false, "fallbackAvatar": "", "uploading": false,
            "initial": ["setting": .string(rule.mode), "p2p": calls.map { .string($0.mode) } ?? .null, "discovery": kind == "phoneNumber" ? .bool(opened.phoneDiscoveryEnabled) : .null, "hideReadTime": .bool(global.hideReadTime),
                        "gifts": .record(LoomRecord(Dictionary(uniqueKeysWithValues: Self.giftKinds.map { ($0.0, Value.bool(global.disallowedGifts.contains($0.1))) }))), "showGiftButton": .bool(global.displayGiftButton)],
        ]
    }

    func changes(_ selection: LoomRecord, now global: GlobalPrivacySettings) -> [Change] {
        var changes: [Change] = [], next = global
        for (rule, draft, mode) in [(Self.rules[kind], rule, selection["setting"]), (Self.direct, calls, selection["p2p"])] as [(Rule?, ClientRule?, Value?)] {
            guard let rule, let settings = mode?.asString.flatMap({ draft?.settings($0) }), settings != opened[keyPath: rule.path] else { continue }
            changes.append(.rule(rule, settings))
        }
        if kind == "phoneNumber", let discovery = selection["discovery"], discovery != .null, discovery.isTruthy != opened.phoneDiscoveryEnabled { changes.append(.discovery(discovery.isTruthy)) }
        if kind == "presence", let hide = selection["hideReadTime"], hide != .null, hide.isTruthy != opened.globalSettings.hideReadTime { next.hideReadTime = hide.isTruthy }
        if kind == "gifts", let gifts = selection["gifts"]?.fields {
            let refused = TelegramDisallowedGifts(Self.giftKinds.filter { gifts[$0.0]?.isTruthy == true }.map(\.1)), button = selection["showGiftButton"]?.isTruthy == true
            if refused != opened.globalSettings.disallowedGifts { next.disallowedGifts = refused }
            if button != opened.globalSettings.displayGiftButton { next.displayGiftButton = button }
        }
        return next == global ? changes : changes + [.global(next)]
    }
}

extension AccountPrivacySettings {
    mutating func apply(_ change: ClientRuleDraft.Change) {
        switch change {
        case let .rule(rule, settings): self[keyPath: rule.path] = settings
        case let .discovery(on): phoneDiscoveryEnabled = on
        case let .global(settings): globalSettings = settings
        }
    }
}

final class ClientPrivacyRules {
    private let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let drafts = Promise<ClientRuleDraft?>(nil)
    private let picking = MetaDisposable()
    private(set) var draft: ClientRuleDraft? { didSet { drafts.set(.single(draft)) } }
    private var feeDraft: (initial: [PeerId: SelectivePrivacyPeer], peers: [PeerId: SelectivePrivacyPeer])?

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
        draft = ClientRuleDraft(kind, settings)
        return draft != nil
    }

    func openFeeExceptions(_ settings: AccountPrivacySettings) {
        picking.set(nil)
        draft = nil
        let initial: [PeerId: SelectivePrivacyPeer]
        if case let .enableContacts(peers, _, _, _) = settings.noPaidMessages {
            initial = peers
        } else {
            initial = [:]
        }
        feeDraft = (initial, initial)
    }

    func commitFeeExceptions() -> SelectivePrivacySettings? {
        guard let feeDraft else { return nil }
        self.feeDraft = nil
        guard feeDraft.peers != feeDraft.initial else { return nil }
        return .enableContacts(enableFor: feeDraft.peers, disableFor: [:], enableForPremium: false, enableForBots: false)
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

    private func entries(_ list: String) -> [SelectivePrivacyPeer] { draft.map { sortedPeers($0.peers(list)) } ?? [] }

    private func peerItems(_ peers: [PeerId: SelectivePrivacyPeer], chosen: [Value] = []) -> Value {
        let rows = sortedPeers(peers).map { entry -> Value in
            ["id": .string(String(entry.peer.id.toInt64())), "avatar": .string(avatars.name(entry.peer)), "title": .string(labels.person(entry.peer)), "participantCount": entry.participantCount.map { .int(Int($0)) } ?? .null]
        }
        return ["ready": true, "items": .list(chosen + rows)]
    }

    private func items(_ list: String) -> Value {
        guard let draft else { return ["ready": true, "items": []] }
        let category = draft.category(list) ?? "", chosen: [Value] = draft.isChosen(list) ? [["id": .string(category), "category": .string(category), "avatar": .string("client." + category)]] : []
        return peerItems(draft.peers(list), chosen: chosen)
    }

    private func keepFeePeers(_ keys: [String]) {
        guard var feeDraft else { return }
        feeDraft.peers = feeDraft.peers.filter { keys.contains(String($0.key.toInt64())) }
        self.feeDraft = feeDraft
    }

    private func notifyFees(_ sender: Screen?) {
        guard let feeDraft else { return }
        _ = sender?.send("exceptionsUpdated", [.list(feeDraft.peers.values.map { .int($0.userCount) }), .bool(feeDraft.peers != feeDraft.initial)])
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
        guard let draft else { return }
        self.draft?.set(list, draft.peers(list).filter { keys.contains(String($0.key.toInt64())) }, chosen: draft.category(list).map(keys.contains) ?? false)
    }

    private func pick(_ list: String, _ title: String, _ pages: ClientPages, _ done: @escaping () -> Void) {
        guard let draft else { return }
        let old = draft.peers(list), category = draft.category(list)
        let choices = category.map { [ClientPicker.Choice(id: $0, title: labels.text($0 == "miniApps" ? "ChatList.Filter.MiniApps" : "ChatList.Filter.PremiumUsers"), avatar: "client." + $0)] } ?? []
        let request = ClientPicker.Request(title: title, kinds: ["contacts", "bots", "groups"], isMultiple: true, choices: choices, chosen: draft.isChosen(list) ? Set(choices.map(\.id)) : [], selected: entries(list).map(\.peer))
        pages.pick(request) { [weak self] keys, _ in
            self?.mergePeers(old, keys) { peers in
                self?.draft?.set(list, peers, chosen: category.map(keys.contains) ?? false)
                done()
            }
        }
    }
}
