import Foundation

struct TelegramMediaImage {}

struct TelegramMediaFile {
    var isAnimated = false
    var isVideo = false
    var isInstantVideo = false
    var isMusic = false
    var isVoice = false
    var musicText = ("", "")
    var fileName: String?
}

struct Message {
    let id: Int
    let anyMedia: Any?
    var timestamp: Int32 = 1_735_689_600
}

enum StorageUsageCollection: String {
    case media, files, music, voice
}

struct StorageUsageUIState {
    let messages: [Message]
    let msgSizes: [Int: Int64]
    let selectedMessages: Set<Int>

    func messageList(for tag: StorageUsageCollection) -> [Message] { messages }
}

protocol AccountContextProtocol {
    var account: Int { get }
}

struct FixtureContext: AccountContextProtocol {
    let account = 0
}

struct MediaCell {}
struct ImageCorners {}
struct MediaCellLayoutItem {
    init(message: Message, frame: CGRect, viewType: MediaCell.Type, corners: ImageCorners, context: any AccountContextProtocol) {}
    let isSpoiler = false
}

enum LoomMediaImages {
    static func key(_ id: Int) -> String { "message.\(id)" }
    static func name(_ key: String) -> String { "media:" + key }

    struct Item {
        var fileName: String?
        static func messageThumbnail(account: Int, message: Message, fileName: String?, autoFetchFullSize: Bool) -> Self {
            Self(fileName: fileName)
        }
    }
}

func makeNewDateFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter
}
