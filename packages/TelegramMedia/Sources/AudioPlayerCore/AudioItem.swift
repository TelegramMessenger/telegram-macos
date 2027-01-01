import Strings
import Foundation
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramUtils
import MediaPlayerCore
import PlatformServices
import TelegramMediaResources
import TelegramRust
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

extension MediaPlayerPlaybackStatus {
    var wireKind: UInt8 {
        switch self {
        case .playing: return 0
        case .paused: return 1
        case let .buffering(initial, playing): return 2 + (initial ? 1 : 0) + (playing ? 2 : 0)
        }
    }
}

extension MediaPlayerStatus {
    func audioState(at now: Double? = nil) -> APState {
        var bytes: [UInt8] = [2, now == nil ? 0 : 1]
        APController.writeStatus(self, to: &bytes)
        if let now { bytes.append(littleEndian: now.bitPattern) }
        guard let reply = telegram_audio_playback(0, bytes, bytes.count).bytes else { return .paused(current: 0, duration: 0, progress: 0) }
        var reader = TelegramRustReader(reply)
        return APController.readDisplayState(&reader) ?? .paused(current: 0, duration: 0, progress: 0)
    }
    var audioState: APState { audioState(at: nil) }
}

public class APItem {
    public internal(set) var status = MediaPlayerStatus(generationTimestamp: PlatformClock.now, duration: 0, dimensions: .zero, timestamp: 0, baseRate: 1, volume: 1, seekId: 0, status: .paused)
    private var phase: APState = .waiting { didSet { changes.set(.single((state, nil))) } }
    public internal(set) var state: APState {
        get { if case .playing = phase { status.audioState(at: PlatformClock.now) } else { phase } }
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
        var bytes: [UInt8] = [2, 2]
        APController.writeStatus(status, to: &bytes)
        bytes.append(littleEndian: progress.bitPattern)
        guard let reply = telegram_audio_playback(0, bytes, bytes.count).bytes else { return }
        var reader = TelegramRustReader(reply)
        guard reader.u8() == 1, let hasDisplay = reader.u8(), let timestamp = reader.f64() else { return }
        (status.generationTimestamp, status.timestamp) = (0, timestamp)
        if hasDisplay != 0, let next = APController.readDisplayState(&reader) { state = next }
    }
}

public final class APSongItem: APItem {
    public private(set) var songName: String
    public private(set) var performerName: String
    public private(set) var resource: TelegramMediaResource
    public private(set) var ext: String

    public override init(_ entry: APEntry, _ account: Account) {
        var bytes: [UInt8] = [3, 0]
        let mime: String, hasAudio: Bool, fields: [String?]
        switch entry {
        case let .single(wrapper):
            (resource, mime, hasAudio, fields) = (wrapper.resource, wrapper.mimeType, false, [nil, wrapper.name, wrapper.performer, nil, nil])
            bytes.append(0)
        case .song, .savedMusic:
            guard let file = entry.file else { preconditionFailure() }
            resource = file.resource
            mime = file.mimeType
            let audioAttr: (String?, String?)? = file.attributes.compactMap { if case let .Audio(_, _, t, p, _) = $0 { (t, p) } else { nil } }.first
            hasAudio = audioAttr != nil
            if case let .song(message) = entry, file.isVoice || file.isInstantVideo {
                bytes.append(file.isVoice ? 1 : 2)
                fields = [file.fileName, audioAttr?.0, audioAttr?.1, message.forwardInfo?.authorTitle, message.author.map { $0.id == account.peerId ? localizedString("You") : $0.displayTitle }]
            } else {
                bytes.append(3)
                fields = [file.fileName, audioAttr?.0, audioAttr?.1, nil, nil]
            }
        }
        bytes.append((hasAudio ? UInt8(2) : 0) | zip([1, 4, 8, 16, 32] as [UInt8], fields).reduce(0) { $0 | ($1.1 != nil ? $1.0 : 0) })
        bytes.append(counted: mime.utf8)
        for text in fields.compactMap({ $0 }) { bytes.append(counted: text.utf8) }
        let labels = [L.audio.untitledSong, L.audio.unknownArtist, L.audioController.voiceMessage, L.audioController.videoMessage]
        func readText(_ reader: inout TelegramRustReader) -> String {
            guard let tag = reader.u8() else { return "" }
            return tag == 0 ? (reader.string() ?? "") : (tag <= 4 ? labels[Int(tag - 1)] : "")
        }
        var reader = TelegramRustReader(telegram_audio_playback(0, bytes, bytes.count).bytes ?? [])
        (ext, songName, performerName) = (reader.string() ?? "mp3", readText(&reader), readText(&reader))
        super.init(entry, account)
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

    func pullResource() -> Signal<Float?, NoError> {
        let resources = TelegramEngine(account: account).resources, resource = EngineMediaResource(resource)
        let request = resources.fetch(reference: reference, userLocation: userLocation, userContentType: .audio)
        return Signal { subscriber in
            let disposables = DisposableSet()
            disposables.add(request.start())
            disposables.add((resources.status(resource: resource) |> deliverOnMainQueue |> mapToSignal { status -> Signal<Float?, NoError> in
                switch status {
                case .Local: return resources.data(resource: resource) |> filter { $0.isComplete } |> map { _ in nil }
                case .Remote: return .complete()
                case let .Fetching(_, progress), let .Paused(progress): return .single(progress)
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
        case let .savedMusic(reference, _): return Int32(truncatingIfNeeded: reference.media.fileId.id ^ (reference.media.fileId.id >> 32)) == id.id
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
