import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramMediaResources
import TelegramUtils

func isMusicPlaybackControllerType(_ type: APController.Type) -> Bool { type is APChatMusicController.Type || type is APProfileSavedController.Type }

func effectivePlayingRate(for controller: APController) -> Double {
    isMusicPlaybackControllerType(type(of: controller)) ? FastSettings.playingMusicRate : FastSettings.playingRate
}

func setPlayingRate(_ rate: Double, for controller: APController) {
    if isMusicPlaybackControllerType(type(of: controller)) { FastSettings.setPlayingMusicRate(rate) } else { FastSettings.setPlayingRate(rate) }
    controller.baseRate = effectivePlayingRate(for: controller)
}

struct AudioPlaybackFacts: LoomEncodableRecord { let track: AudioTrackFacts, timeline: AudioTimelineFacts, animated: Bool }

struct AudioTrackFacts: Encodable {
    let trackId, title, artist: String, cover, saveId: String?
    let profileCover, voice, roundVideo, music, hasList, canOpen: Bool, sentAt: Int
    let stopped, canPause, paused, previous, next, canRepeat: Bool
    let order, `repeat`: String, rate, volume: Double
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
        (stopped, canPause, paused) = (song.state == .stoped, controller.state.status == .playing, controller.state.status == .paused)
        (previous, next, canRepeat) = (controller.prevEnabled, controller.nextEnabled, controller.canMakeRepeat)
        (order, `repeat`) = (controller.state.orderState.rawValue, controller.state.repeatState.rawValue)
        self.volume = Double(volume)
    }
}

struct AudioTimelineFacts: Encodable {
    private(set) var phase = "waiting", position, length, fraction: Double?
    let songLength, begin, offset, speed: Double?, seek: Int, running: Bool, loaded: [[Int]], size: Int
    init(_ state: APState, duration: Double?, status: MediaPlayerStatus, running: Bool, loaded: RangeSet<Int64>, size: Int64) {
        (songLength, begin, offset, speed, seek) = (Self.known(duration), Self.known(status.generationTimestamp), Self.known(status.timestamp), Self.known(status.baseRate), status.seekId)
        (self.running, self.size) = (running, Int(size))
        self.loaded = loaded.ranges.map { [Int($0.lowerBound), Int($0.upperBound)] }
        switch state {
        case .waiting: break
        case .stoped: phase = "stopped"
        case let .playing(current, duration, progress): (phase, position, length, fraction) = ("playing", Self.known(current), Self.known(duration), Self.known(progress))
        case let .paused(current, duration, progress): (phase, position, length, fraction) = ("paused", Self.known(current), Self.known(duration), Self.known(progress))
        case let .fetching(progress): (phase, fraction) = ("fetching", Self.known(Double(progress)))
        }
    }
    static func known(_ value: Double?) -> Double? { value.flatMap { abs($0) < 1e15 ? $0 : nil } }
}

final class AudioPlaylistScope {
    let context: any AccountContextProtocol, player: APController
    let chat: (peerId: PeerId, index: MessageIndex, messages: [Message], filter: ((Message) -> Bool)?)?
    let profile: (peer: EnginePeer, selected: TelegramMediaFile, music: ProfileSavedMusicContext)?
    var messageLookup: (String) -> Message? = { _ in nil }
    var profileReferenceLookup: (String) -> FileMediaReference? = { _ in nil }
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let player: APController = arguments.native("player") else { return nil }
        let opened: (EnginePeer, TelegramMediaFile)? = arguments.native("profile")
        (self.context, self.player) = (context, player)
        if let player = player as? APChatMusicController, case let .song(message)? = player.currentSong?.entry {
            (chat, profile) = ((message.id.peerId, MessageIndex(message), player.messages, player.messageFilter), nil)
        } else if let player = player as? APProfileSavedController, let (peer, file) = opened ?? player.currentSong?.mediaFile.map({ (player.peer, $0) }) {
            (chat, profile) = (nil, (peer, file, player.profileMusicContext))
        } else { return nil }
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

final class AudioPlaybackObserver: NSObject, APDelegate {
    let player: APController
    private let peerId: PeerId, update: (AudioPlaybackFacts?) -> Void, completed: (Bool) -> Void
    private let buffering = MetaDisposable()
    private var loaded: (RangeSet<Int64>, Int64)?, animated = true
    init(_ player: APController, peerId: PeerId, update: @escaping (AudioPlaybackFacts?) -> Void, completed: @escaping (Bool) -> Void) {
        (self.player, self.peerId, self.update, self.completed) = (player, peerId, update, completed)
        super.init()
        player.add(listener: self)
        publish(animated: true)
        buffering.set((player.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else { return }
            self.loaded = status
            self.publish(animated: self.animated)
        }))
    }
    deinit { detach() }
    func detach() {
        player.remove(listener: self)
        buffering.dispose()
    }
    func publish(animated: Bool) {
        self.animated = animated
        update(player.currentSong.map { song in
            AudioPlaybackFacts(track: AudioTrackFacts(song, controller: player, peerId: peerId, volume: FastSettings.volumeRate),
                               timeline: AudioTimelineFacts(song.state, duration: song.duration, status: song.status, running: player.state.status == .playing, loaded: loaded?.0 ?? RangeSet(), size: loaded?.1 ?? 0), animated: animated)
        })
    }
    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { publish(animated: animated) }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { publish(animated: animated) }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { publish(animated: animated) }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { publish(animated: animated) }
    func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        buffering.set(nil)
        completed(animated)
    }
}
