import Strings
import Foundation
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramUtils
import MediaPlayerCore
import PlatformServices
import TelegramMediaResources
import MessageTypes

public enum APEntryId: Hashable {
    case message(EngineRawMessage)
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

public func audioMessageFile(_ message: EngineRawMessage) -> TelegramMediaFile? {
    let media = message.anyMedia
    if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content { return content.file }
    return media as? TelegramMediaFile
}

public func expandSharedMusicMessages(_ messages: [EngineRawMessage]) -> [EngineRawMessage] {
    expandSharedMediaMessages(messages, where: sharedMediaPredicate(for: .music))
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

public class APItem {
    public internal(set) var status = MediaPlayerStatus(generationTimestamp: PlatformClock.now, duration: 0, dimensions: .zero, timestamp: 0, baseRate: 1, volume: 1, seekId: 0, status: .paused)
    private var phase: APState = .waiting { didSet { changes.set(.single((state, nil))) } }
    public internal(set) var state: APState {
        get { if case .playing = phase { status.advanced(to: PlatformClock.now).audioState } else { phase } }
        set { phase = newValue }
    }
    func tick() {
        let current = state
        if case let .playing(time, _, _) = current { changes.set(.single((current, time))) }
    }
    private let changes = Promise<(state: APState, interpolatedTime: TimeInterval?)>()
    public var stateValue: Signal<(state: APState, interpolatedTime: TimeInterval?), NoError> { changes.get() }
    public internal(set) var entry: APEntry
    public let account: Account
    public var stableId: APEntryId { entry.stableId }

    public init(_ entry: APEntry, _ account: Account) {
        self.entry = entry
        self.account = account
    }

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
        return fileName?.pathWithSingleSlashes.pathExtension ?? "mp3"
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
        (entry, resource, ext) = (item.entry, item.resource, item.ext)
        (songName, performerName) = (item.songName, item.performerName)
    }

    public var fileReference: FileMediaReference? {
        switch entry {
        case let .song(message): return mediaFile.map { .message(message: MessageReference(message), media: $0) }
        case let .savedMusic(reference, _): return reference
        case .single: return nil
        }
    }

    public var reference: MediaResourceReference { fileReference?.resourceReference(resource) ?? .standalone(resource: resource) }

    public var mediaFile: TelegramMediaFile? { entry.file }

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
        if case let .song(message) = entry, mediaFile?.fileId.namespace != Namespaces.Media.LocalFile { return .peer(message.id.peerId) }
        return .other
    }

    func pullResource() -> Signal<APPlayback.Event, NoError> {
        let resources = TelegramEngine(account: account).resources, resource = EngineMediaResource(resource)
        let request = resources.fetch(reference: reference, userLocation: userLocation, userContentType: .audio)
        return Signal { subscriber in
            let disposables = DisposableSet()
            disposables.add(request.start())
            disposables.add((resources.status(resource: resource) |> deliverOnMainQueue |> mapToSignal { status -> Signal<APPlayback.Event, NoError> in
                switch status {
                case .Local: return resources.data(resource: resource) |> filter { $0.isComplete } |> map { _ in .fetched }
                case .Remote: return .complete()
                case let .Fetching(_, progress), let .Paused(progress): return .single(.fetching(progress))
                }
            } |> deliverOnMainQueue).start(next: subscriber.putNext, completed: subscriber.putCompletion))
            return disposables
        }
    }
}

public enum APEntry: ValueComparable, ValueEquatable {
    case song(EngineRawMessage)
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

    public var index: EngineMessage.Index {
        switch self {
        case let .song(message): return EngineMessage.Index(message)
        case let .savedMusic(_, index): return EngineMessage.Index(id: EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: 0, id: index), timestamp: 0)
        case .single: return .absoluteLowerBound()
        }
    }

    public func isEqual(to wrapper: APSingleWrapper) -> Bool { stableId == (wrapper.id.base as? APEntryId ?? .id(wrapper.id)) }
    public func isEqual(to message: EngineRawMessage) -> Bool { stableId == .message(message) }
    public func isEqual(to file: TelegramMediaFile) -> Bool {
        if case .single = self { return false }
        return self.file?.fileId.id == file.fileId.id
    }
    public func isEqual(to id: EngineMessage.Id) -> Bool {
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
