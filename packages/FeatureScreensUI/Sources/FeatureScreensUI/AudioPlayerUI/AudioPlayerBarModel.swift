import Foundation
import LocalAnimations
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramMediaResources
import TelegramUtils

enum AudioPlayerBarMedia { static let barTransport = "playerbar:play" }

struct AudioPlaybackTiming: Equatable { var generationTimestamp, timestamp, baseRate: Double, seekId: Int }

struct AudioPlaybackClock: Equatable {
    static let tolerance: Double = 0.2
    let duration, begin, offset, speed: Double
    let seek: Int
    func position(at time: Double) -> Double { offset + (time - begin) * speed }
    func continues(_ previous: AudioPlaybackClock) -> Bool {
        previous.seek == seek
            && previous.speed == speed
            && previous.duration == duration
            && abs(previous.position(at: begin) - offset) < AudioPlaybackClock.tolerance
    }
    var value: Value { LoomPlaybackClock.record(duration: duration, begin: begin, offset: offset, speed: speed, seek: seek) }
}

struct AudioPlayerBarPlaybackUpdate: Equatable { let animates: Bool?, progress: Double?, clock: AudioPlaybackClock??, fetching: Bool? }

struct AudioPlayerBarPlaybackFilter {
    private struct State: Equatable {
        var animates: Bool, progress: Double, percent: Int, clock: AudioPlaybackClock?
        var fetching: Bool
    }
    private var last: State?

    mutating func reset() { last = nil }

    mutating func next(animated: Bool, snapshot: AudioPlaybackSnapshot) -> AudioPlayerBarPlaybackUpdate? {
        let percent = Int((snapshot.progress * 100.0).rounded())
        var effectiveClock = snapshot.clock, effectiveProgress = snapshot.progress
        if let previous = last, !snapshot.fetching,
           !previous.fetching,
           let currentClock = snapshot.clock,
           let previousClock = previous.clock,
           currentClock.continues(previousClock) {
            effectiveClock = previousClock
            if percent == previous.percent { effectiveProgress = previous.progress }
        }
        let nextState = State(animates: animated, progress: effectiveProgress, percent: percent, clock: effectiveClock, fetching: snapshot.fetching)
        guard nextState != last else { return nil }
        defer { last = nextState }
        return AudioPlayerBarPlaybackUpdate(
            animates: animated != last?.animates ? animated : nil, progress: effectiveProgress != last?.progress ? effectiveProgress : nil,
            clock: last == nil || effectiveClock != last?.clock ? .some(effectiveClock) : nil,
            fetching: snapshot.fetching != last?.fetching ? snapshot.fetching : nil
        )
    }
}

struct AudioPlaylistPlaybackPayload: Equatable {
    let trackId: String
    let stopped, playing, canPause: Bool
    let title, artist: String, cover: String?, profileCover: Bool
    let saveId: String?, volume: Double, ranges: [Value]
    let played, remaining: Int?
    let previous, next: Bool
    let order, repeatMode: String
}

struct AudioPlaylistPlaybackFilter {
    private struct State: Equatable { var payload: AudioPlaylistPlaybackPayload, progress: Double, clock: AudioPlaybackClock? }
    private var last: State?
    private var emittedNull = false

    mutating func emitNull() -> Bool {
        last = nil
        guard !emittedNull else { return false }
        emittedNull = true
        return true
    }

    mutating func next(payload: AudioPlaylistPlaybackPayload, snapshot: AudioPlaybackSnapshot) -> (progress: Double, clock: AudioPlaybackClock?)? {
        emittedNull = false
        var effectiveClock = snapshot.clock
        if let previous = last, previous.payload.trackId == payload.trackId,
           let currentClock = snapshot.clock,
           let previousClock = previous.clock,
           currentClock.continues(previousClock) {
            effectiveClock = previousClock
            if previous.payload == payload { return nil }
        }
        let nextState = State(payload: payload, progress: snapshot.progress, clock: effectiveClock)
        if let previous = last, previous == nextState { return nil }
        last = nextState
        return (snapshot.progress, effectiveClock)
    }
}

struct AudioPlaybackSnapshot {
    let progress: Double
    let fetching, playing: Bool
    let played, remaining: Int?, clock: AudioPlaybackClock?
    init(_ song: APSongItem, controller: APController) {
        let status = song.status
        self.init(state: song.state, songDuration: song.duration, controllerPlaying: controller.state.status == .playing,
                  timing: AudioPlaybackTiming(generationTimestamp: status.generationTimestamp, timestamp: status.timestamp,
                                              baseRate: status.baseRate, seekId: status.seekId))
    }

    init(state: APState, songDuration: Double?, controllerPlaying: Bool, timing: AudioPlaybackTiming) {
        var progress: Double = 0, fetching = false, playing = false, current: Double = 0
        var duration = songDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        switch state {
        case .waiting, .stoped: break
        case let .playing(timestamp, playerDuration, fraction), let .paused(timestamp, playerDuration, fraction):
            if case .playing = state { playing = true }
            current = timestamp
            if playerDuration.isFinite, playerDuration > 0 { duration = playerDuration }
            progress = fraction
        case let .fetching(fraction):
            progress = Double(fraction)
            fetching = true
        }
        var played, remaining: Int?
        if current.isFinite {
            current = max(0, current)
            if let duration {
                current = min(current, duration)
                remaining = Int(exactly: (duration - current).rounded(.towardZero))
            }
            played = Int(exactly: current.rounded(.towardZero))
        }
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0
        (self.fetching, self.playing) = (fetching, playing)
        (self.played, self.remaining) = (played, remaining)
        if playing, controllerPlaying, let duration, timing.generationTimestamp.isFinite, timing.generationTimestamp > 0,
           timing.timestamp.isFinite, timing.baseRate.isFinite, timing.baseRate > 0 {
            self.clock = AudioPlaybackClock(duration: duration, begin: timing.generationTimestamp, offset: timing.timestamp, speed: timing.baseRate, seek: timing.seekId)
        } else {
            self.clock = nil
        }
    }
}

enum AudioTransportPlayback {
    static func sticker(for status: APController.State.Status) -> LocalAnimatedSticker? {
        switch status {
        case .playing: return .playlist_play_pause
        case .paused: return .playlist_pause_play
        case .waiting, .stopped: return nil
        }
    }
    static func startFrame(animated: Bool, isNewSticker: Bool, currentFrame: Int32, totalFrames: Int32) -> Int32 {
        guard animated else { return .max }
        return totalFrames - (isNewSticker ? currentFrame : 0)
    }
}

final class AudioPlaylistScope {
    let player: APController?, source: AudioPlayerListSource, messageFilter: ((Message) -> Bool)?
    var messageLookup: (String) -> Message? = { _ in nil }
    var profileReferenceLookup: (String) -> FileMediaReference? = { _ in nil }
    init(player: APController?, source: AudioPlayerListSource, messageFilter: ((Message) -> Bool)?) {
        (self.player, self.source, self.messageFilter) = (player, source, messageFilter)
    }
    static func profileKey(_ file: TelegramMediaFile) -> String { "\(file.fileId.namespace)_\(file.fileId.id)" }
    static func savedReference(_ song: APSongItem) -> FileMediaReference? {
        switch song.entry {
        case let .song(message): return audioMessageFile(message).map { .message(message: MessageReference(message), media: $0) }
        case let .savedMusic(reference, _): return reference
        case .single: return nil
        }
    }
    static func artworkReference(_ reference: FileMediaReference) -> FileMediaReference {
        let file = reference.media
        let preview: TelegramMediaImageRepresentation
        if let largest = largestImageRepresentation(file.previewRepresentations) { preview = largest } else {
            let (title, performer) = file.musicText
            let resource = ExternalMusicAlbumArtResource(title: title, performer: performer, isThumbnail: false)
            preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 512, height: 512), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        }
        return reference.withMedia(file.withUpdatedPreviewRepresentations([preview]))
    }
    static func profilePalette(_ peer: Peer, context: any AccountContextProtocol) -> Value {
        struct ProfilePalette: Encodable {
            struct Gift: Encodable { let inner, outer: UInt32, pattern: String }
            let main, secondary, nameMain, nameSecondary: UInt32?
            let background, status: String?
            var gift: Gift?
        }
        let colors = peer.profileColor.map { context.peerNameColors.getProfile($0) }
        let name = peer.emojiStatus.flatMap { _ in peer.nameColor?.profileColors(context) }
        var palette = ProfilePalette(main: colors?.main.rgb, secondary: colors?.secondary?.rgb, nameMain: name?.main.rgb, nameSecondary: name?.secondary?.rgb,
                                     background: peer.profileBackgroundEmojiId.map { String($0) }, status: peer.emojiStatus.map { String($0.fileId) })
        if let status = peer.emojiStatus, case let .starGift(_, _, _, _, pattern, inner, outer, _, _) = status.content {
            palette.gift = ProfilePalette.Gift(inner: UInt32(bitPattern: inner), outer: UInt32(bitPattern: outer), pattern: String(pattern))
        }
        return (try? LoomValueEncoder.encode(palette)) ?? .null
    }
}

final class AudioPlaylistPlaybackObserver: NSObject, APDelegate {
    private weak var player: APController?
    private let update: (Value) -> Void, buffering = MetaDisposable()
    private var ranges: [Value] = [], completed = false, filter = AudioPlaylistPlaybackFilter()
    init(player: APController?, update: @escaping (Value) -> Void) {
        (self.player, self.update) = (player, update)
        super.init()
        player?.add(listener: self)
        publish()
        if let player {
            buffering.set((player.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self] status in
                guard let self, !self.completed else { return }
                let nextRanges = status.map { audioPlayerBufferingValues($0.0, size: $0.1) } ?? []
                guard nextRanges != self.ranges else { return }
                self.ranges = nextRanges
                self.publish()
            }))
        }
    }
    func detach() { player?.remove(listener: self); player = nil; buffering.dispose() }
    private func publish() {
        guard !completed, let player, let song = player.currentSong else {
            if filter.emitNull() { update(.null) }
            return
        }
        let (trackId, profileCover): (String, Bool) = switch song.entry {
        case let .song(message): (LoomMediaImages.key(message.id), false)
        case let .savedMusic(reference, _): (AudioPlaylistScope.profileKey(reference.media), true)
        case .single: ("", false)
        }
        let cover = profileCover ? trackId : song.coverResource?.id.stringRepresentation
        let snapshot = AudioPlaybackSnapshot(song, controller: player)
        let order: String = switch player.state.orderState { case .normal: "normal" case .reversed: "reversed" case .random: "random" }
        let payload = AudioPlaylistPlaybackPayload(
            trackId: trackId, stopped: song.state == .stoped, playing: snapshot.playing, canPause: player.state.status == .playing,
            title: song.songName, artist: song.performerName, cover: cover, profileCover: profileCover,
            saveId: AudioPlaylistScope.savedReference(song).map { String($0.media.fileId.id) },
            volume: Double(player.volume), ranges: ranges, played: snapshot.played, remaining: snapshot.remaining,
            previous: player.prevEnabled, next: player.nextEnabled, order: order, repeatMode: player.state.repeatState.loomName
        )
        guard let emitted = filter.next(payload: payload, snapshot: snapshot) else { return }
        update(.record([
            "trackId": .string(payload.trackId), "stopped": .bool(payload.stopped), "playing": .bool(payload.playing),
            "canPause": .bool(payload.canPause), "title": .string(payload.title), "artist": .string(payload.artist),
            "cover": payload.cover.map(Value.string) ?? .null, "profileCover": .bool(payload.profileCover),
            "saveId": payload.saveId.map(Value.string) ?? .null, "progress": .double(emitted.progress), "clock": emitted.clock?.value ?? .null,
            "volume": .double(payload.volume), "ranges": .list(payload.ranges), "played": payload.played.map(Value.int) ?? .null,
            "remaining": payload.remaining.map(Value.int) ?? .null, "previous": .bool(payload.previous), "next": .bool(payload.next),
            "order": .string(payload.order), "repeat": .string(payload.repeatMode),
        ]))
    }
    private func changed(_ song: APSongItem, for controller: APController) {
        guard player === controller, controller.currentSong === song else { return }
        publish()
    }
    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller) }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller) }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller) }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller) }
    func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        guard player === controller else { return }
        completed = true; ranges = []; publish()
    }
}

extension APController.State.RepeatState {
    var loomName: String {
        switch self {
        case .none: "none"
        case .one: "one"
        case .circle: "circle"
        }
    }
}
