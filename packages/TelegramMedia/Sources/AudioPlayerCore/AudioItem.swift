import Strings
import Foundation
import PlatformServices
import LoomUI
import TelegramCore
import Postbox
import SwiftSignalKit
import FoundationUtils
import TelegramUtils
import TelegramMediaImages
import MediaPlayerCore
import TelegramMediaResources

public enum APEntryId: Hashable {
    case message(Message)
    case id(AnyHashable)

    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .message(message): hasher.combine(0); hasher.combine(message.stableId)
        case let .id(id): hasher.combine(1); hasher.combine(id)
        }
    }

    public static func == (lhs: APEntryId, rhs: APEntryId) -> Bool {
        switch (lhs, rhs) {
        case let (.message(l), .message(r)): return l.stableId == r.stableId
        case let (.id(l), .id(r)): return l == r
        default: return false
        }
    }
}

private let audioSharedMediaNamespaceBase: Int32 = 0x0010_0000

public func audioMessageFile(_ message: Message) -> TelegramMediaFile? {
    if let file = message.anyMedia as? TelegramMediaFile {
        return file
    } else if let webpage = message.anyMedia as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        return content.file
    }
    return nil
}

public func expandSharedMusicMessages(_ messages: [Message]) -> [Message] {
    var result: [Message] = []
    for message in messages {
        guard message.media.isEmpty, message.richText != nil else {
            result.append(message)
            continue
        }
        let medias = message.effectiveMedia.filter { ($0 as? TelegramMediaFile)?.isMusic ?? false }
        for (index, media) in medias.enumerated() {
            let id = index == 0 ? message.id : MessageId(peerId: message.id.peerId, namespace: audioSharedMediaNamespaceBase &+ Int32(index), id: message.id.id)
            let stableId = index == 0 ? message.stableId : 0x8000_0000 | (UInt32(truncatingIfNeeded: index) << 24) | (message.stableId & 0x00FF_FFFF)
            let synthetic = Message(stableId: stableId, stableVersion: message.stableVersion, id: id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: [media], peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
            result.append(synthetic)
        }
    }
    return result
}

public final class APSingleWrapper {
    public let resource: TelegramMediaResource
    public let name: String?
    public let mimeType: String
    public let performer: String?
    public let id: AnyHashable
    public let duration: Double?
    public let file: TelegramMediaFile?
    public init(resource: TelegramMediaResource, mimeType: String = "mp3", name: String?, performer: String?, duration: Double?, id: AnyHashable, file: TelegramMediaFile? = nil) {
        self.resource = resource
        self.name = name
        self.mimeType = mimeType
        self.performer = performer
        self.id = id
        self.duration = duration
        self.file = file
    }
}

public enum APState: Equatable {
    case waiting
    case playing(current: TimeInterval, duration: TimeInterval, progress: TimeInterval)
    case paused(current: TimeInterval, duration: TimeInterval, progress: TimeInterval)
    case stoped
    case fetching(Float)
}

struct APResource {
    let complete: Bool
    let progress: Float
}

func apItemProgress(timestamp: Double, duration: Double) -> TimeInterval {
    guard duration.isFinite, duration > 0, timestamp.isFinite, (timestamp / duration).isFinite else { return 0 }
    return min(1, max(0, timestamp / duration))
}

func apItemStatusAfterSeek(_ status: MediaPlayerStatus, progress: TimeInterval) -> MediaPlayerStatus {
    MediaPlayerStatus(generationTimestamp: 0, duration: status.duration, dimensions: status.dimensions, timestamp: status.duration * progress, baseRate: status.baseRate, volume: status.volume, seekId: status.seekId, status: status.status)
}

extension MediaPlayerStatus {
    var audioState: APState {
        let fraction = apItemProgress(timestamp: timestamp, duration: duration)
        return status == .playing ? .playing(current: timestamp, duration: duration, progress: fraction) : .paused(current: timestamp, duration: duration, progress: fraction)
    }
}

public class APItem: ValueEquatable {
    public internal(set) var status = MediaPlayerStatus(generationTimestamp: CACurrentMediaTime(), duration: 0, dimensions: .zero, timestamp: 0, baseRate: 1, volume: 1, seekId: 0, status: .paused)
    public internal(set) var state: APState = .waiting {
        didSet { changes.set(.single(state)) }
    }
    private let changes = Promise<APState>()
    public var stateValue: Signal<APState, NoError> { changes.get() }
    public internal(set) var entry: APEntry
    public let account: Account
    public var stableId: APEntryId { entry.stableId }

    public init(_ entry: APEntry, _ account: Account) {
        self.entry = entry
        self.account = account
    }

    public func isValueEqual(to rhs: APItem) -> Bool { stableId == rhs.stableId }

    public func setProgress(_ progress: TimeInterval) {
        guard progress.isFinite, status.duration.isFinite, status.duration > 0 else { return }
        status = apItemStatusAfterSeek(status, progress: min(1, max(0, progress)))
        if case .buffering = status.status { return }
        state = status.audioState
    }
}

public final class APSongItem: APItem {
    public private(set) var songName: String
    public private(set) var performerName: String
    public private(set) var resource: TelegramMediaResource
    public private(set) var ext: String

    public override init(_ entry: APEntry, _ account: Account) {
        switch entry {
        case let .single(wrapper):
            resource = wrapper.resource
            songName = wrapper.name ?? ""
            performerName = wrapper.performer ?? ""
            ext = Self.fileExtension(mimeType: wrapper.mimeType, fileName: nil)
        case .song, .savedMusic:
            guard let file = entry.file else { preconditionFailure() }
            resource = file.resource
            ext = Self.fileExtension(mimeType: file.mimeType, fileName: file.fileName)
            if case let .song(message) = entry, file.isVoice || file.isInstantVideo {
                songName = message.forwardInfo?.authorTitle ?? message.author.map { $0.id == account.peerId ? localizedString("You") : $0.displayTitle } ?? ""
                performerName = file.isVoice ? L.audioController.voiceMessage : L.audioController.videoMessage
            } else {
                (songName, performerName) = Self.musicTitles(file)
            }
        }
        super.init(entry, account)
    }

    static func fileExtension(mimeType: String, fileName: String?) -> String {
        if mimeType.contains("m4a") { return "m4a" }
        if mimeType.contains("mp4") { return "mp4" }
        return fileName.map(PlatformDownloadName.pathExtension) ?? "mp3"
    }

    static func musicTitles(_ file: TelegramMediaFile) -> (song: String, performer: String) {
        for attribute in file.attributes {
            if case let .Audio(_, _, title, performer, _) = attribute {
                return (title ?? (performer == nil ? "" : L.audio.untitledSong), performer ?? file.fileName ?? L.audio.unknownArtist)
            }
        }
        return ("", file.fileName ?? L.audio.unknownArtist)
    }

    func updateMetadata(from item: APSongItem) {
        self.entry = item.entry
        self.songName = item.songName
        self.performerName = item.performerName
        self.resource = item.resource
        self.ext = item.ext
    }

    public var reference: MediaResourceReference {
        switch entry {
        case let .song(message):
            guard let mediaFile else { return .standalone(resource: resource) }
            return FileMediaReference.message(message: MessageReference(message), media: mediaFile).resourceReference(resource)
        case let .savedMusic(reference, _):
            return reference.resourceReference(reference.media.resource)
        default:
            return MediaResourceReference.standalone(resource: resource)
        }
    }

    public var mediaFile: TelegramMediaFile? { entry.file }

    public var coverFileMediaReference: FileMediaReference? {
        guard let coverResource else { return nil }
        let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: coverResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let cover = TelegramMediaFile(fileId: MediaId(namespace: 0, id: arc4random64()), partialReference: nil, resource: resource, previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil, mimeType: ext, size: nil, attributes: [], alternativeRepresentations: [])
        if case let .song(message) = entry { return .message(message: MessageReference(message), media: cover) }
        return .standalone(media: cover)
    }

    public var coverResource: TelegramMediaResource? {
        if case .song = entry, let file = mediaFile {
            if let resource = file.previewRepresentations.first?.resource { return resource }
            return ext == "mp3" ? ExternalMusicAlbumArtResource(title: file.musicText.0, performer: file.musicText.1, isThumbnail: true) : nil
        }
        return ext == "mp3" ? ExternalMusicAlbumArtResource(title: songName, performer: performerName, isThumbnail: true) : nil
    }

    public var duration: Double? {
        if case let .single(wrapper) = entry { return wrapper.duration }
        return mediaFile?.duration
    }

    public var userLocation: MediaResourceUserLocation {
        if case let .song(message) = entry { return .peer(message.id.peerId) }
        return .other
    }

    func pullResource() -> Signal<APResource, NoError> {
        let mediaBox = self.account.postbox.mediaBox
        let resource = self.resource
        let reference = self.reference
        let userLocation = self.userLocation
        return Signal { subscriber in
            let disposables = DisposableSet()
            disposables.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: userLocation, userContentType: .audio, reference: reference).start())
            let status = mediaBox.resourceStatus(resource)
            |> deliverOnMainQueue
            |> mapToSignal { status -> Signal<APResource, NoError> in
                switch status {
                case .Local:
                    return mediaBox.resourceData(resource)
                    |> filter { $0.complete }
                    |> map { data -> APResource in
                        return APResource(complete: data.complete, progress: 1)
                    }
                case .Remote:
                    return .complete()
                case let .Fetching(_, progress), let .Paused(progress):
                    return .single(APResource(complete: false, progress: progress))
                }
            }
            disposables.add((status |> deliverOnMainQueue).start(next: subscriber.putNext, completed: subscriber.putCompletion))
            return disposables
        }
    }

}

public enum APEntry: ValueComparable, ValueEquatable {
    case song(Message)
    case single(APSingleWrapper)
    case savedMusic(FileMediaReference, Int32)

    var file: TelegramMediaFile? {
        switch self {
        case let .song(message): return audioMessageFile(message)
        case let .single(wrapper): return wrapper.file
        case let .savedMusic(reference, _): return reference.media
        }
    }

    public var stableId: APEntryId {
        switch self {
        case let .song(message): return .message(message)
        case let .single(wrapper): return wrapper.id.base as? APEntryId ?? .id(wrapper.id)
        case let .savedMusic(reference, _): return .id(reference.media.fileId)
        }
    }

    public var index: MessageIndex {
        switch self {
        case let .song(message): return MessageIndex(message)
        case let .savedMusic(_, index): return MessageIndex(id: MessageId(peerId: PeerId(0), namespace: 0, id: index), timestamp: 0)
        case .single: return .absoluteLowerBound()
        }
    }

    public func isEqual(to wrapper: APSingleWrapper) -> Bool { stableId == (wrapper.id.base as? APEntryId ?? .id(wrapper.id)) }
    public func isEqual(to message: Message) -> Bool { stableId == .message(message) }
    public func isEqual(to file: TelegramMediaFile) -> Bool {
        if case .single = self { return false }
        return self.file?.fileId.id == file.fileId.id
    }
    public func isEqual(to id: MessageId) -> Bool {
        switch self {
        case let .song(message): return message.id == id
        case let .savedMusic(reference, _): return mapInt64ToInt32(reference.media.fileId.id) == id.id
        case .single:
            if case let .message(message) = stableId { return message.id == id }
            return false
        }
    }

    public func isValueLess(than rhs: APEntry) -> Bool { index < rhs.index }
    public func isValueEqual(to rhs: APEntry) -> Bool {
        switch (self, rhs) {
        case let (.song(lhs), .song(rhs)): return isEqualMessages(lhs, rhs)
        case let (.savedMusic(lhs, i), .savedMusic(rhs, j)): return i == j && lhs.media == rhs.media
        default: return false
        }
    }
}

private func mapInt64ToInt32(_ value: Int64) -> Int32 {
    Int32(truncatingIfNeeded: value ^ (value >> 32))
}
