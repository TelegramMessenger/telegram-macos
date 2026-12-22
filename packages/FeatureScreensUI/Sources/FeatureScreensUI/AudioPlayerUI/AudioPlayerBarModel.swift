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

struct AudioPlaybackClock: Equatable, Encodable {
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
}

struct AudioPlaybackFilter {
    private(set) var last: AudioPlaybackFacts?

    mutating func reset() { last = nil }

    mutating func next(_ facts: AudioPlaybackFacts) -> AudioPlaybackFacts? {
        var facts = facts
        if let last, last.track.trackId == facts.track.trackId, let clock = facts.timeline.clock, let previous = last.timeline.clock, clock.continues(previous) {
            facts.timeline.clock = previous
            var unchanged = facts
            unchanged.timeline.progress = last.timeline.progress
            if unchanged == last { return nil }
        }
        guard facts != last else { return nil }
        last = facts
        return facts
    }
}

struct AudioPlaybackFacts: Equatable, LoomEncodableRecord {
    let track: AudioTrackFacts
    var timeline: AudioTimelineFacts
    let animated: Bool
}

struct AudioTrackFacts: Equatable, Encodable {
    let trackId, title, artist: String, cover, saveId: String?
    let profileCover, voice, roundVideo, music, hasList, canOpen: Bool, sentAt: Int
    let stopped, canPause, previous, next, canRepeat: Bool
    let order, `repeat`: String, rate, volume: Double
}

extension AudioTrackFacts {
    init(_ song: APSongItem, controller: APController, peerId: PeerId?, volume: Float) {
        switch song.entry {
        case let .song(message): (trackId, profileCover, hasList, canOpen, sentAt) = (LoomMediaImages.key(message.id), false, true, peerId == controller.context.peerId, Int(message.timestamp))
        case let .savedMusic(reference, _): (trackId, profileCover, hasList, canOpen, sentAt) = (AudioPlaylistScope.profileKey(reference.media), true, true, false, 0)
        case .single: (trackId, profileCover, hasList, canOpen, sentAt) = ("", false, false, false, 0)
        }
        (title, artist) = (song.songName, song.performerName)
        cover = profileCover ? trackId : song.coverResource?.id.stringRepresentation
        saveId = AudioPlaylistScope.savedReference(song).map { String($0.media.fileId.id) }
        (voice, roundVideo) = (song.mediaFile?.isVoice == true, song.mediaFile?.isInstantVideo == true)
        (music, rate) = (isMusicPlaybackControllerType(type(of: controller)), effectivePlayingRate(for: controller))
        (stopped, canPause) = (song.state == .stoped, controller.state.status == .playing)
        (previous, next, canRepeat) = (controller.prevEnabled, controller.nextEnabled, controller.canMakeRepeat)
        (order, `repeat`) = (controller.state.orderState.rawValue, controller.state.repeatState.rawValue)
        self.volume = Double(volume)
    }
}

struct AudioTimelineFacts: Equatable, Encodable {
    var progress: Double
    let fetching, playing: Bool, duration: Double
    let played, remaining: Int?, ranges: [[Double]]
    var clock: AudioPlaybackClock?
    init(_ song: APSongItem, controller: APController, ranges: [[Double]]) {
        let status = song.status
        self.init(state: song.state, songDuration: song.duration, controllerPlaying: controller.state.status == .playing,
                  timing: AudioPlaybackTiming(generationTimestamp: status.generationTimestamp, timestamp: status.timestamp,
                                              baseRate: status.baseRate, seekId: status.seekId), ranges: ranges)
    }

    init(state: APState, songDuration: Double?, controllerPlaying: Bool, timing: AudioPlaybackTiming, ranges: [[Double]] = []) {
        var progress: Double = 0, fetching = false, playing = false, current: Double = 0, length: Double = 0
        var duration = songDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        switch state {
        case .waiting, .stoped: break
        case let .playing(timestamp, playerDuration, fraction), let .paused(timestamp, playerDuration, fraction):
            if case .playing = state { playing = true }
            (current, length) = (timestamp, playerDuration.isFinite ? playerDuration : 0)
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
        (self.fetching, self.playing, self.duration, self.ranges) = (fetching, playing, length, ranges)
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
    private var ranges: [[Double]] = [], completed = false, filter = AudioPlaybackFilter()
    init(player: APController?, update: @escaping (Value) -> Void) {
        (self.player, self.update) = (player, update)
        super.init()
        player?.add(listener: self)
        publish()
        if let player {
            buffering.set((player.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self] status in
                guard let self, !self.completed else { return }
                let nextRanges = status.map { audioPlayerBufferingRanges($0.0, size: $0.1) } ?? []
                guard nextRanges != self.ranges else { return }
                self.ranges = nextRanges
                self.publish()
            }))
        }
    }
    func detach() { player?.remove(listener: self); player = nil; buffering.dispose() }
    private func publish() {
        guard !completed, let player, let song = player.currentSong else {
            filter.reset()
            return update(.null)
        }
        let facts = AudioPlaybackFacts(track: AudioTrackFacts(song, controller: player, peerId: player.context.peerId, volume: player.volume),
                                       timeline: AudioTimelineFacts(song, controller: player, ranges: ranges), animated: true)
        if let next = filter.next(facts) { update(next.loomValue) }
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
