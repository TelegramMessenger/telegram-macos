import LoomCore
import TelegramCore

public enum SelectivePrivacySettingsKind: String, CaseIterable {
    case presence, groupInvitations, voiceCalls, profilePhoto, forwards, phoneNumber, voiceMessages, bio, birthday, gifts, savedMusic

    private var target: (path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>, update: UpdateSelectiveAccountPrivacySettingsType) {
        switch self {
        case .presence: return (\.presence, .presence)
        case .groupInvitations: return (\.groupInvitations, .groupInvitations)
        case .voiceCalls: return (\.voiceCalls, .voiceCalls)
        case .profilePhoto: return (\.profilePhoto, .profilePhoto)
        case .forwards: return (\.forwards, .forwards)
        case .phoneNumber: return (\.phoneNumber, .phoneNumber)
        case .voiceMessages: return (\.voiceMessages, .voiceMessages)
        case .bio: return (\.bio, .bio)
        case .birthday: return (\.birthday, .birthday)
        case .savedMusic: return (\.savedMusic, .savedMusic)
        case .gifts: return (\.giftsAutoSave, .giftsAutoSave)
        }
    }

    public var path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings> { target.path }
    public var update: UpdateSelectiveAccountPrivacySettingsType { target.update }
}

public struct PrivacyRuleInput {
    public let kind: SelectivePrivacySettingsKind
    public let current: SelectivePrivacySettings
    public let calls: SelectivePrivacySettings?
    public let discovery: Bool?
    public let global: GlobalPrivacySettings?

    public init(kind: SelectivePrivacySettingsKind, current: SelectivePrivacySettings, calls: SelectivePrivacySettings? = nil, discovery: Bool? = nil, global: GlobalPrivacySettings? = nil) {
        (self.kind, self.current, self.calls, self.discovery, self.global) = (kind, current, calls, discovery, global)
    }

    public init(shortcut kind: SelectivePrivacySettingsKind, settings: AccountPrivacySettings) {
        self.init(kind: kind, current: settings[keyPath: kind.path], calls: kind == .voiceCalls ? settings.voiceCallsP2P : nil,
                  discovery: kind == .phoneNumber ? settings.phoneDiscoveryEnabled : nil, global: kind == .phoneNumber ? nil : settings.globalSettings)
    }
}

public struct PrivacyRule {
    public enum Mode: String {
        case everybody, contacts, nobody
    }

    public let mode: Mode
    public fileprivate(set) var allowed: [EnginePeer.Id: SelectivePrivacyPeer] = [:]
    public fileprivate(set) var denied: [EnginePeer.Id: SelectivePrivacyPeer] = [:]
    public fileprivate(set) var premium = false
    public fileprivate(set) var bots = false
    private var closeFriends = false

    public init(_ value: SelectivePrivacySettings, p2p: Bool = false) {
        switch value {
        case let .enableEveryone(excluded):
            mode = .everybody
            denied = excluded
        case let .enableContacts(included, excluded, allowPremium, allowBots):
            mode = .contacts
            (allowed, denied) = (included, excluded)
            if !p2p { (premium, bots) = (allowPremium, allowBots) }
        case let .disableEveryone(included, friends, allowPremium, allowBots):
            mode = .nobody
            (allowed, closeFriends) = (included, friends)
            if !p2p { (premium, bots) = (allowPremium, allowBots) }
        }
    }

    fileprivate func laid(over now: PrivacyRule, since opened: PrivacyRule) -> PrivacyRule {
        var result = now
        if now.mode == .everybody { result.allowed = allowed.filter { now.denied[$0.key] == nil } }
        if now.mode == .nobody { result.denied = denied.filter { now.allowed[$0.key] == nil } }
        for (list, other) in [(\PrivacyRule.allowed, \PrivacyRule.denied), (\PrivacyRule.denied, \PrivacyRule.allowed)] {
            let own = self[keyPath: list], old = opened[keyPath: list]
            for id in old.keys where own[id] == nil { result[keyPath: list][id] = nil }
            for (id, peer) in own where old[id] == nil { (result[keyPath: list][id], result[keyPath: other][id]) = (peer, nil) }
        }
        if premium != opened.premium { result.premium = premium }
        if bots != opened.bots { result.bots = bots }
        return result
    }

    public func settings(_ mode: Mode) -> SelectivePrivacySettings {
        switch mode {
        case .everybody:
            return .enableEveryone(disableFor: denied)
        case .contacts:
            return .enableContacts(enableFor: allowed, disableFor: denied, enableForPremium: premium, enableForBots: bots)
        case .nobody:
            return .disableEveryone(enableFor: allowed, enableForCloseFriends: closeFriends, enableForPremium: premium, enableForBots: bots)
        }
    }

    fileprivate var record: Value {
        let allowed = selectivePrivacyPeerUsers(allowed), denied = selectivePrivacyPeerUsers(denied)
        switch mode {
        case .nobody: return ["mode": .string(mode.rawValue), "allowed": allowed, "premium": .bool(premium), "bots": .bool(bots)]
        case .everybody: return ["mode": .string(mode.rawValue), "denied": denied]
        case .contacts: return ["mode": .string(mode.rawValue), "allowed": allowed, "denied": denied, "premium": .bool(premium), "bots": .bool(bots)]
        }
    }
}

public struct PrivacyRuleChanges: Equatable {
    public var settings: SelectivePrivacySettings?
    public var calls: SelectivePrivacySettings?
    public var discovery: Bool?
    public var global: GlobalPrivacySettings?

    public var isEmpty: Bool { self == PrivacyRuleChanges() }
}

public struct PrivacyRuleEdit {
    private static let gifts: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("premium", .premium), ("channel", .channel)]

    public private(set) var input: PrivacyRuleInput
    private var rule: PrivacyRule
    private var calls: PrivacyRule?
    private var exceptionRevision = 0

    public init(_ input: PrivacyRuleInput) {
        self.input = input
        rule = PrivacyRule(input.current)
        calls = input.calls.map { PrivacyRule($0, p2p: true) }
    }

    public mutating func keep(_ sent: PrivacyRuleChanges) {
        input = PrivacyRuleInput(kind: input.kind, current: sent.settings ?? input.current, calls: sent.calls ?? input.calls, discovery: sent.discovery ?? input.discovery, global: sent.global ?? input.global)
    }

    public func peers(_ list: String) -> [EnginePeer.Id: SelectivePrivacyPeer]? {
        switch list {
        case "enable": return rule.allowed
        case "disable": return rule.denied
        case "p2p.enable": return calls?.allowed
        case "p2p.disable": return calls?.denied
        default: return nil
        }
    }

    public func premium(_ list: String) -> Bool? { list == "enable" && input.kind == .groupInvitations ? rule.premium : nil }
    public func bots(_ list: String) -> Bool? { list == "enable" && input.kind == .gifts ? rule.bots : nil }

    public mutating func set(_ list: String, _ peers: [EnginePeer.Id: SelectivePrivacyPeer], chosen: Bool = false) {
        let isMain = !list.hasPrefix("p2p."), enable = list.hasSuffix("enable")
        guard var target = isMain ? rule : calls else { return }
        if self.peers(list)?.keys != peers.keys { exceptionRevision += 1 }
        let others = (enable ? target.denied : target.allowed).filter { peers[$0.key] == nil }
        (target.allowed, target.denied) = enable ? (peers, others) : (others, peers)
        if premium(list) != nil { target.premium = chosen }
        if bots(list) != nil { target.bots = chosen }
        if isMain { rule = target } else { calls = target }
    }

    public func record(premium: Bool, phone: String?, hasBirthday: Bool, hasFallbackPhoto: Bool = false, fallbackAvatar: String? = nil, uploading: Bool = false) -> Value {
        func users(_ list: String) -> Value { selectivePrivacyPeerUsers(peers(list) ?? [:]) }
        let global = input.global
        let originalPeers = rule.settings(rule.mode) == input.current && calls.map({ $0.settings($0.mode) }) == input.calls
        return [
            "kind": .string(input.kind.rawValue), "premium": .bool(premium),
            "phone": input.kind == .phoneNumber ? phone.map { .string($0) } ?? .null : .null,
            "exceptionRevision": .int(exceptionRevision),
            "exceptionsChanged": .bool(!originalPeers),
            "exceptionUsers": ["disable": users("disable"), "enable": users("enable"), "p2pDisable": users("p2p.disable"), "p2pEnable": users("p2p.enable")],
            "enableForPremium": .bool(rule.premium), "enableForBots": .bool(rule.bots), "hasBirthday": .bool(hasBirthday),
            "hasFallbackPhoto": .bool(hasFallbackPhoto), "fallbackAvatar": fallbackAvatar.map { .string($0) } ?? .null, "uploading": .bool(uploading),
            "initial": [
                "setting": .string(rule.mode.rawValue), "p2p": calls.map { .string($0.mode.rawValue) } ?? .null,
                "discovery": input.discovery.map { .bool($0) } ?? .null, "hideReadTime": global.map { .bool($0.hideReadTime) } ?? .null,
                "gifts": global.map { global in .record(LoomRecord(Dictionary(uniqueKeysWithValues: Self.gifts.map { ($0, Value.bool(global.disallowedGifts.contains($1))) }))) } ?? .null,
                "showGiftButton": global.map { .bool($0.displayGiftButton) } ?? .null,
            ],
        ]
    }

    public func changes(_ selection: LoomRecord, now: AccountPrivacySettings? = nil, global stored: GlobalPrivacySettings? = nil) -> PrivacyRuleChanges {
        func changed(_ key: String, _ rule: PrivacyRule?, _ saved: SelectivePrivacySettings?, _ now: SelectivePrivacySettings?) -> SelectivePrivacySettings? {
            guard let rule, let saved, let mode = selection[key].flatMap({ PrivacyRule.Mode(rawValue: $0.text) }) else { return nil }
            let opened = PrivacyRule(saved, p2p: key == "p2p"), current = PrivacyRule(now ?? saved, p2p: key == "p2p")
            let settings = rule.laid(over: current, since: opened).settings(mode == opened.mode ? current.mode : mode)
            return settings == current.settings(current.mode) ? nil : settings
        }
        func flag(_ key: String) -> Bool? { selection[key].flatMap { $0 == .null ? nil : $0.isTruthy } }
        var changes = PrivacyRuleChanges()
        changes.settings = changed("setting", rule, input.current, now?[keyPath: input.kind.path])
        changes.calls = changed("p2p", calls, input.calls, now?.voiceCallsP2P)
        if let saved = input.discovery, let discovery = flag("discovery"), discovery != saved { changes.discovery = discovery }
        guard let saved = input.global else { return changes }
        let current = stored ?? now?.globalSettings ?? saved
        var global = current
        if input.kind == .presence, let hide = flag("hideReadTime"), hide != saved.hideReadTime { global.hideReadTime = hide }
        if input.kind == .gifts, case let .record(fields)? = selection["gifts"] {
            let refused = TelegramDisallowedGifts(Self.gifts.filter { fields[$0.0]?.isTruthy == true }.map(\.1)), button = flag("showGiftButton") == true
            global.disallowedGifts = current.disallowedGifts.union(refused.subtracting(saved.disallowedGifts)).subtracting(saved.disallowedGifts.subtracting(refused))
            if button != saved.displayGiftButton { global.displayGiftButton = button }
        }
        if global != current { changes.global = global }
        return changes
    }
}

public struct PrivacyFeeExceptions {
    private var opened: PrivacyRule
    private var rule: PrivacyRule
    public var peers: [EnginePeer.Id: SelectivePrivacyPeer] { get { rule.allowed } set { rule.allowed = newValue } }
    public var changed: Bool { peers != opened.allowed }

    public init(_ original: SelectivePrivacySettings) { (opened, rule) = (PrivacyRule(original), PrivacyRule(original)) }

    public mutating func keep() { opened = rule }

    public func settings(over now: SelectivePrivacySettings) -> SelectivePrivacySettings? {
        let current = PrivacyRule(now), laid = rule.laid(over: current, since: opened)
        return laid.allowed == current.allowed ? nil : laid.settings(.contacts)
    }
}

public func selectivePrivacyPeerUsers(_ peers: [EnginePeer.Id: SelectivePrivacyPeer]) -> Value {
    .list(peers.values.map { .int($0.userCount) })
}

extension GlobalPrivacySettings.NonContactChatsPrivacy {
    public var loomSelection: Value {
        switch self {
        case .everybody: return ["mode": "everyone", "price": 0, "nanos": 0]
        case .requirePremium: return ["mode": "contacts", "price": 0, "nanos": 0]
        case let .paidMessages(amount): return ["mode": "paid", "price": .int(Int(amount.value)), "nanos": .int(Int(amount.nanos))]
        }
    }
}

extension AccountPrivacySettings {
    public var loomRecord: Value {
        var fields: [String: Value] = [
            "messageAutoremoveTimeout": messageAutoremoveTimeout.map { .int(Int($0)) } ?? .null,
            "accountRemovalTimeout": .int(Int(accountRemovalTimeout)), "messages": globalSettings.nonContactChatsPrivacy.loomSelection,
        ]
        for kind in SelectivePrivacySettingsKind.allCases { fields[kind.rawValue] = PrivacyRule(self[keyPath: kind.path]).record }
        return .record(LoomRecord(fields))
    }

    public mutating func apply(_ changes: PrivacyRuleChanges, to kind: SelectivePrivacySettingsKind) {
        if let settings = changes.settings { self[keyPath: kind.path] = settings }
        if let calls = changes.calls { voiceCallsP2P = calls }
        if let discovery = changes.discovery { phoneDiscoveryEnabled = discovery }
        if let global = changes.global { globalSettings = global }
    }
}
