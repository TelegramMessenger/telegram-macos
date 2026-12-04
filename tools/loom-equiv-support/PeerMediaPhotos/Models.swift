import Foundation
import LoomCore

struct MessageId: Hashable {
    let key: String
    var peerId: Int { 1 }
}

extension LoomMediaImages {
    struct Item {}
    static func key(_ id: MessageId) -> String { id.key }
}

struct ImageCorners {}
struct MediaCell {}
struct Dimensions {
    let width: Int32
    let height: Int32
}
struct Representation {
    let dimensions: Dimensions
}
func largestImageRepresentation(_ representations: [Representation]) -> Representation? { representations.first }

struct Reference<T> {
    let media: T
}
struct TelegramMediaImage {
    let representations: [Representation]
    var video: Bool?
}
struct TelegramMediaFile {
    var isAnimated = false
    var isVideo = true
    var videoDuration: Double = 0
    var isStreamable = true
    var size: Int64?
    var variants: [Int: Int64?]?
}

struct MessageReference {
    init(_ message: Message) {}
}
enum FileReference {
    case message(message: MessageReference, media: TelegramMediaFile)
}
func isHLSVideo(file: TelegramMediaFile) -> Bool { file.variants != nil }
struct HLSQualitySet {
    let qualityFiles: [Int: Reference<TelegramMediaFile>]
    init?(baseFile: FileReference) {
        guard case let .message(_, media) = baseFile, let variants = media.variants else { return nil }
        qualityFiles = variants.mapValues { Reference(media: TelegramMediaFile(size: $0)) }
    }
}
struct ChatNavigationHooks {
    static let shared = ChatNavigationHooks()
    let roundToStandardQuality = { (size: Int) in PeerMediaPhotosFixture.roundToStandardQuality(size: size) }
}

struct Peer {
    var protected = false
    func isCopyProtected(cachedData: Bool?) -> Bool { protected }
}
final class Message: Equatable {
    let id: MessageId
    let timestamp: Int32
    let media: [Any]
    var isMediaSpoilered = false
    var containsSecretMedia = false
    var sensitive = false
    var protected = false
    var pendingProcessingAttribute: Bool?
    var peers: [Int: Peer] = [:]
    var forward = true
    var delete = true

    init(_ key: String, media: [Any], timestamp: Int32 = 1_735_689_540) {
        id = MessageId(key: key)
        self.media = media
        self.timestamp = timestamp
    }
    static func == (lhs: Message, rhs: Message) -> Bool { lhs === rhs }
    func isCopyProtected() -> Bool { protected }
    func isSensitiveContent(platform: String, contentSettings: Bool) -> Bool { sensitive }
}
struct MediaCellLayoutItem {
    let message: Message
    init(message: Message, frame: CGRect, viewType: MediaCell.Type, corners: ImageCorners, context: any AccountContextProtocol) {
        self.message = message
    }
    var imageMedia: Reference<TelegramMediaImage>? { (message.media.first as? TelegramMediaImage).map(Reference.init) }
    var fileMedia: Reference<TelegramMediaFile>? { (message.media.first as? TelegramMediaFile).map(Reference.init) }
    var isSecret: Bool { message.isMediaSpoilered || message.containsSecretMedia }
    var isSpoiler: Bool { message.isMediaSpoilered || message.sensitive }
}
protocol AccountContextProtocol {
    var account: Bool { get }
    var contentSettings: Bool { get }
    var isPremium: Bool { get }
}
struct Account: AccountContextProtocol {
    let account = true
    let contentSettings = true
    var isPremium = false
}
struct Selection {
    var isSelecting = false
    var selectedIds: Set<MessageId> = []
    var selectionState: Selection? { isSelecting ? self : nil }
    func isSelectedMessageId(_ id: MessageId) -> Bool { selectedIds.contains(id) }
}
struct Interaction {
    var presentation = Selection()
    let chatLocation = true
}
enum Mode { case history }
func canForwardMessage(_ message: Message, chatInteraction: Interaction) -> Bool { message.forward }
func canDeleteMessage(_ message: Message, account: Bool, chatLocation: Bool, mode: Mode) -> Bool { message.delete }

struct MonthIndex {
    let id: MessageId
    var timestamp: Int32 = 0
}
enum MonthEntry {
    case date(MonthIndex)
    case line(Int, MonthIndex, [Message], Int, Int)
    case section
}
enum DateSelectorUtil {
    static let mediaDate = DateFormatter()
}
struct Colors {
    let grayTextColor: String
}
extension PeerMediaPhotosLoomLibrary {
    static func hex(_ color: String) -> String { color }
}

final class PeerMediaPhotosHistory {
    struct Line {
        let key: String
        let items: [Message]
        let gap: Int
    }
    var context = Account()
    var chatInteraction = Interaction()
    var searchState = (request: "", focused: false)
    var isEmbeddedInProfile = false
    var isLoading = false
    var received = true
    var theme: Colors?
    var cachedData: Bool?
    let tile = 82
    let cache: [MessageId: Cached] = [:]
    let thumbnails: Set<String> = []
    func thumbnail(_ message: Message) -> LoomMediaImages.Item? { nil }

    func calendar(locale: Locale, timeZone: TimeZone) {
        DateSelectorUtil.mediaDate.locale = locale
        DateSelectorUtil.mediaDate.timeZone = timeZone
        DateSelectorUtil.mediaDate.dateFormat = "MMMM yyyy"
        Self.dateFormatter.locale = locale
        Self.dateFormatter.timeZone = timeZone
    }
}
