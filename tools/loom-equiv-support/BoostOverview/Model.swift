struct PeerId: Equatable {
    struct Id: Equatable {
        let value: Int64
        func _internalGetInt64Value() -> Int64 { value }
    }

    let namespace: Int64
    let id: Id
    var description: String { "\(namespace):\(id.value)" }

    init(_ value: Int64, namespace: Int64 = 2) {
        self.namespace = namespace
        self.id = Id(value: value)
    }

    func toInt64() -> Int64 { (namespace << 32) | id.value }
}

struct ChannelBoostStatus {
    var level = 0
    var boosts = 0
    var currentLevelBoosts = 0
    var nextLevelBoosts: Int? = 5
    var boostedByMe = false
}

struct MyBoostStatus {
    struct Boost {
        let slot: Int32
        let peer: Peer?
    }

    let boosts: [Boost]
}

struct Peer {
    struct Access {
        var isCreator = false
    }

    let id: PeerId
    let title: String
    var displayTitle: String { title.isEmpty ? " " : title }
    var compactDisplayTitle: String { displayTitle }
    var addressName: String?
    var isGroup = false
    var isSupergroup = false
    var groupAccess = Access()
}

enum ChatLocation: Equatable {
    case peer(PeerId)
    case thread(PeerId)
}

struct PeerNameColors {
    var displayOrder: [Int] = [9, 8, 7, 6, 5]
    var nameColorsChannelMinRequiredBoostLevel: [Int: Int32] = [9: 1, 7: 2, 6: 2, 5: 4]
}

struct Context {
    var globalLocationId: ChatLocation?
    var meUrlPrefix = "https://t.me/"
    var peerNameColors = PeerNameColors()
    var configuration: BoostPlaceholderPremiumConfiguration?
}

enum AppActions {
    enum Action { case boostPremiumConfiguration }

    static func perform(_ action: Action, _ context: Context) -> BoostPlaceholderPremiumConfiguration? { context.configuration }
}

struct BoostPlaceholderPremiumConfiguration {
    var minChannelAutotranslationLevel: Int32 = 1
    var minGroupAudioTranscriptionLevel: Int32 = 1
    var minGroupEmojiPackLevel: Int32 = 1
    var minChannelProfileColorLevel: Int32 = 1
    var minChannelProfileIconLevel: Int32 = 1
    var minChannelNameIconLevel: Int32 = 1
    var minChannelEmojiStatusLevel: Int32 = 1
    var minChannelWallpaperLevel: Int32 = 1
    var minChannelCustomWallpaperLevel: Int32 = 1
    var minChannelRestrictAdsLevel: Int32 = 50
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "avatar:\(id.toInt64())" }
}
