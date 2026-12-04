import Foundation
import LoomCore

enum NewPollSource {
    case new
    case addOption(Int, [String])
}

struct Peer {
    let isChannel: Bool
}

struct Configuration {
    var limit: Int32?

    func getGeneralValue(_ name: String, orElse fallback: Int32) -> Int32 {
        name == "poll_answers_max" ? limit ?? fallback : fallback
    }
}

struct Context {
    let appConfiguration: Configuration
    let isPremium: Bool
}

struct TelegramMediaFile {
    var previewRepresentations: [Int] = []
    var immediateThumbnailData: Data?
    var isSticker = false
    var isAnimatedSticker = false
    var isVideoSticker = false
    var isVideo = false
}

struct NewPollMedia {
    let media: Any?
    var thumbnail: Bool?
}

class LoomImageSource {}

enum LoomMediaImages {
    static func name(_ key: String) -> String { "media:" + key }
}

struct LoomStickerFiles {
    static func owner(of view: LoomStickerFiles) -> LoomStickerFiles? { view }
    func register(_ file: TelegramMediaFile) -> String { "sticker:42" }
}

protocol NewPollChatInteraction {
    var pollContext: Context { get }
    var pollMainPeer: Peer? { get }
    var mediaBySlot: [String: NewPollMedia] { get }
    var uploadingSlots: Set<String> { get }
    var stickerOwner: LoomStickerFiles? { get }
}

struct Interaction: NewPollChatInteraction {
    let pollContext: Context
    let pollMainPeer: Peer?
    let mediaBySlot: [String: NewPollMedia]
    let uploadingSlots: Set<String>
    let stickerOwner: LoomStickerFiles?
}

final class NewPollSession {
    let images = LoomImageSource()
    let mediaBySlot: [String: NewPollMedia]
    let revisionBySlot: [String: Int]
    let uploadingSlots: Set<String>
    let uploadProgress: [String: Float]
    let loomView: LoomStickerFiles?
    var attachmentsUpdate: ((Value) -> Void)?

    init(chatInteraction: any NewPollChatInteraction, isQuiz: Bool?, source: NewPollSource) {
        mediaBySlot = chatInteraction.mediaBySlot
        revisionBySlot = ["description": 2, "opt_1": 4, "solution": 8]
        uploadingSlots = chatInteraction.uploadingSlots
        uploadProgress = ["opt_1": 0.375, "solution": 1]
        loomView = chatInteraction.stickerOwner
    }

    func attachOrigin(_ origin: AnyObject?) {}
}
