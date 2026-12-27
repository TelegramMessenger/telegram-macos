import Foundation
import PlatformServices
#if !MEDIA_CONTROLS_ONLY
import ImageDecodeXPC
import LoomCore
import LoomUI
import MediaPlayerCore
import Postbox
import SwiftSignalKit
import TelegramCore
#endif

public final class MediaPlaybackControlCenter {
    public static var isLocked = false {
        didSet {
            guard isLocked != oldValue else { return }
            Platform.current.mediaControls.publish(isLocked ? nil : active.flatMap { center in center.published.map { $0.item.advanced(by: center.now() - $0.at) } })
        }
    }

    private static weak var active: MediaPlaybackControlCenter?
    private static weak var persistent: MediaPlaybackControlCenter?
    private static var owner: UUID?
    private let id = UUID()
    private var commands: PlatformObservation?
    private var sleepObservation: PlatformObservation?
    private var available: PlatformMediaCommands?
    private var published: (item: PlatformNowPlaying, at: Double)?
    #if !MEDIA_CONTROLS_ONLY
    private var audioTrack: (account: AccountRecordId, entry: APEntryId, identity: UUID)?
    private var artworkRequest: MetaDisposable?
    private var artworkId: MediaResourceId?
    #endif
    public var restoreNowPlaying: (() -> Bool)?
    private(set) var commandGeneration = UUID()
    private(set) var nowPlayingPublishCount = 0
    private(set) var controlsUpdateCount = 0
    var now = { ProcessInfo.processInfo.systemUptime }
    public var nextTrack = { false }
    public var prevTrack = { false }
    public var play = { false }
    public var pause = { false }
    public var togglePlayPause = { false }
    public var seek: (TimeInterval) -> Bool = { _ in false }

    public init() {}

    public func activate() {
        if restoreNowPlaying != nil { Self.persistent = self }
        if Self.owner != id {
            Self.active?.detach()
            Self.active = self
            Self.owner = id
        }
        receiveCommands()
    }

    #if MEDIA_CONTROLS_ONLY
    public func setupNowPlaying(_ item: PlatformNowPlaying) {
        guard Self.owner == id else { return }
        if published?.item.artwork != item.artwork { published = nil }
        publish(item)
    }
    #else
    func setupNowPlaying(_ song: APSongItem, account: Account) {
        guard Self.owner == id else { return }
        let entry = song.stableId
        let trackChanged = audioTrack?.account != account.id || audioTrack?.entry != entry
        if trackChanged { audioTrack = (account.id, entry, UUID()) }
        let resource = song.coverResource
        let changed = trackChanged || resource?.id != artworkId
        if changed { resetArtwork(resource?.id) }
        switch song.state {
        case let .playing(position, duration, _):
            publish(song, duration, position, song.status.baseRate, .playing)
        case let .paused(position, duration, _):
            publish(song, duration, position, 0, .paused)
        default:
            publish(song, song.status.duration, song.status.timestamp, 0, song.state == .stoped ? .stopped : .paused)
        }
        guard #available(macOS 10.13.2, *), changed, let resource else { return }
        let request = MetaDisposable()
        artworkRequest = request
        request.set((account.postbox.mediaBox.resourceData(resource)
        |> filter { $0.complete }
        |> take(1)
        |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
        |> map { data in data.read().flatMap { isolatedCGImage(data: $0) }.flatMap { Platform.current.image($0) } }
        |> deliverOnMainQueue).start(next: { [weak self, weak request] image in
            guard let self, let request, self.artworkRequest === request, Self.owner == self.id,
                  self.artworkId == resource.id, let image, let last = self.published else { return }
            let time = self.now()
            var item = last.item.advanced(by: time - last.at)
            item.artwork = image
            self.write(item, at: time)
        }))
    }

    public func setupNowPlaying(videoTitle: String, status: MediaPlayerStatus) {
        guard Self.owner == id else { return }
        let playing: Bool
        switch status.status {
        case .playing: playing = true
        case .paused: playing = false
        case let .buffering(_, whilePlaying): playing = whilePlaying
        }
        publish(PlatformNowPlaying(title: videoTitle, kind: .video, state: playing ? .playing : .paused, duration: status.duration,
                                   elapsed: status.timestamp, rate: status.status == .playing ? status.baseRate : 0))
    }

    private func publish(_ song: APSongItem, _ duration: Double, _ position: Double, _ rate: Double, _ state: PlatformNowPlaying.State) {
        publish(PlatformNowPlaying(title: song.songName, artist: song.performerName, kind: .audio, state: state,
                                   duration: duration, elapsed: position, rate: rate, trackIdentity: audioTrack?.identity))
    }
    #endif

    private func publish(_ item: PlatformNowPlaying) {
        let time = now()
        var item = item
        if let last = published {
            if item.differsOnlyInPosition(from: last.item),
               abs(item.elapsed - last.item.advanced(by: time - last.at).elapsed) < (item.rate == 0 ? 0.01 : 0.75) { return }
            item.artwork = last.item.artwork
        }
        write(item, at: time)
    }

    private func write(_ item: PlatformNowPlaying, at time: Double) {
        published = (item, time)
        nowPlayingPublishCount += 1
        if !Self.isLocked { Platform.current.mediaControls.publish(item) }
    }

    #if !MEDIA_CONTROLS_ONLY
    private func resetArtwork(_ resource: MediaResourceId?) {
        artworkRequest?.dispose()
        artworkRequest = nil
        artworkId = resource
        published = nil
    }
    #endif

    public func updateControlsAvaiability(nextEnabled: Bool, prevEnabled: Bool, seekEnabled: Bool = true) {
        guard Self.owner == id else { return }
        var commands: PlatformMediaCommands = []
        if nextEnabled { commands.insert(.nextTrack) }
        if prevEnabled { commands.insert(.previousTrack) }
        if seekEnabled { commands.insert(.seek) }
        guard available != commands else { return }
        available = commands
        controlsUpdateCount += 1
        Platform.current.mediaControls.setAvailable(commands)
    }

    func performCommand(generation: UUID, action: (MediaPlaybackControlCenter) -> Bool) -> Bool {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { performCommand(generation: generation, action: action) } }
        return Self.owner == id && commandGeneration == generation && action(self)
    }

    private func receiveCommands() {
        guard commands == nil else { return }
        let registration = commandGeneration
        commands = Platform.current.mediaControls.observeCommands { [weak self] command in
            guard let self else { return false }
            if Thread.isMainThread, Self.isLocked || Self.owner != self.id || self.commandGeneration != registration { return false }
            if case let .seek(position) = command, !position.isFinite { return false }
            DispatchQueue.main.async { [weak self] in
                _ = self?.performCommand(generation: registration) { $0.perform(command) }
            }
            return true
        }
        let pause = { [weak self] in _ = self?.performCommand(generation: registration) { $0.pause() } }
        sleepObservation = Platform.current.workspace.observe(.willSleep) { Thread.isMainThread ? pause() : DispatchQueue.main.async(execute: pause) }
    }

    private func perform(_ command: PlatformMediaCommand) -> Bool {
        guard !Self.isLocked else { return false }
        switch command {
        case .play: return play()
        case .pause: return pause()
        case .togglePlayPause: return togglePlayPause()
        case .nextTrack: return nextTrack()
        case .previousTrack: return prevTrack()
        case let .seek(position): return seek(position)
        }
    }

    private func detach() {
        commandGeneration = UUID()
        #if MEDIA_CONTROLS_ONLY
        published = nil
        #else
        audioTrack = nil
        resetArtwork(nil)
        #endif
        available = nil
        commands?.cancel()
        commands = nil
        sleepObservation?.cancel()
        sleepObservation = nil
    }

    private static func releaseOwner(_ id: UUID) {
        if persistent?.id == id { persistent = nil }
        guard owner == id else { return }
        active = nil
        owner = nil
        Platform.current.mediaControls.publish(nil)
        if let persistent {
            persistent.activate()
            if persistent.restoreNowPlaying?() != true { persistent.clearNowPlaying() }
        }
    }

    public func clearNowPlaying() {
        detach()
        Self.releaseOwner(id)
    }

    deinit {
        #if !MEDIA_CONTROLS_ONLY
        artworkRequest?.dispose()
        #endif
        let release = { [commands, sleepObservation, id] in
            commands?.cancel()
            sleepObservation?.cancel()
            Self.releaseOwner(id)
        }
        if Thread.isMainThread { release() } else { DispatchQueue.main.async(execute: release) }
    }
}
