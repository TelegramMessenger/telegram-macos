import LoomCore

typealias PeerId = Int

struct SelectivePrivacyPeer {
    let title: String
    let userCount: Int
}

enum SelectivePrivacySettings {
    case enableEveryone(disableFor: [PeerId: SelectivePrivacyPeer])
    case enableContacts(enableFor: [PeerId: SelectivePrivacyPeer], disableFor: [PeerId: SelectivePrivacyPeer], enableForPremium: Bool, enableForBots: Bool)
    case disableEveryone(enableFor: [PeerId: SelectivePrivacyPeer], enableForCloseFriends: Bool, enableForPremium: Bool, enableForBots: Bool)
}

enum Gift {
    case unlimited, limited, unique, premium, channel
}

typealias TelegramDisallowedGifts = Set<Gift>

struct GlobalPrivacySettings {
    let hideReadTime: Bool
    let disallowedGifts: TelegramDisallowedGifts
    let displayGiftButton: Bool
}

struct TelegramMediaImage {
    let representations: [Int] = []
}

struct TelegramUser {
    let id: Int
    func withUpdatedPhoto(_ representations: [Int]) -> Self { self }
}

struct LoomPeerAvatars {
    func update(_ peers: [TelegramUser]) {}
    static func name(_ id: Int) -> String { "peer:\(id)" }
}

protocol AccountContextProtocol {
    var isPremium: Bool { get }
    var myPeer: Any? { get }
    var hasBirthday: Bool { get }
    var photo: TelegramMediaImage? { get }
    var uploading: Bool { get }
}

private struct FixtureAccount: AccountContextProtocol {
    let isPremium: Bool
    let myPeer: Any?
    let hasBirthday: Bool
    let photo: TelegramMediaImage?
    let uploading: Bool
}

public enum PrivacyMode {
    case everybody, contacts, nobody

    fileprivate func settings(allow: [PeerId: SelectivePrivacyPeer], deny: [PeerId: SelectivePrivacyPeer], premiumUsers: Bool, bots: Bool) -> SelectivePrivacySettings {
        switch self {
        case .everybody: return .enableEveryone(disableFor: deny)
        case .contacts: return .enableContacts(enableFor: allow, disableFor: deny, enableForPremium: premiumUsers, enableForBots: bots)
        case .nobody: return .disableEveryone(enableFor: allow, enableForCloseFriends: false, enableForPremium: premiumUsers, enableForBots: bots)
        }
    }
}

public func selectivePrivacyFixture(
    _ kind: SelectivePrivacySettingsKind, premium: Bool, mode: PrivacyMode, p2p: PrivacyMode?,
    allow: [Int], deny: [Int], callAllow: [Int], callDeny: [Int], names: [String],
    premiumUsers: Bool, bots: Bool, discovery: Bool?, readTime: Bool?, disallowGifts: Bool,
    hasBirthday: Bool, photo: Bool, avatar: Bool, uploading: Bool
) -> LoomLibraries {
    func peers(_ counts: [Int]) -> [PeerId: SelectivePrivacyPeer] {
        Dictionary(uniqueKeysWithValues: counts.enumerated().map { index, count in
            (index, SelectivePrivacyPeer(title: names[index % names.count], userCount: count))
        })
    }
    let account = FixtureAccount(isPremium: premium, myPeer: avatar ? TelegramUser(id: 42) : nil,
                                 hasBirthday: hasBirthday, photo: photo ? TelegramMediaImage() : nil, uploading: uploading)
    let current = mode.settings(allow: peers(allow), deny: peers(deny), premiumUsers: premiumUsers, bots: bots)
    let calls = p2p?.settings(allow: peers(callAllow), deny: peers(callDeny), premiumUsers: false, bots: false)
    let global = readTime.map {
        GlobalPrivacySettings(hideReadTime: $0, disallowedGifts: disallowGifts ? [.unlimited, .limited, .unique, .premium] : [], displayGiftButton: true)
    }
    return SelectivePrivacyLoomLibrary.make(context: account, kind: kind, current: current, callSettings: calls,
                                           phoneDiscoveryEnabled: discovery, globalSettings: global, updated: { _, _, _, _ in }).libraries
}
