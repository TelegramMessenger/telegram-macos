protocol Media {}
struct TelegramMediaImage: Media {}
struct TelegramMediaFile: Media {
    var isSticker = false
    var isAnimatedSticker = false
    var isVideoSticker = false
    var isVideo = false
    var isAnimated = false
    var isMusic = false
    var isMusicFile = false
}

typealias StoryReactionAction = Int

struct PeerId {
    func toInt64() -> Int64 { 19 }
}

struct Peer {
    let compactDisplayTitle: String
    let isChannel: Bool
    let id = PeerId()
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "avatar" }
}

enum MenuAnimation {
    case menu_success, menu_clear_history, menu_eye_slash, menu_save_as, menu_add_to_favorites, menu_create_group
    var file: TelegramMediaFile { .init() }
}
