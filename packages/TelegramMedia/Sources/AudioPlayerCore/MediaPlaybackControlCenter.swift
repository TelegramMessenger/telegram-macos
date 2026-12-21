import Cocoa
import ImageDecodeXPC
import MediaPlayer
import MediaPlayerCore
import Postbox
import SwiftSignalKit
import TelegramCore

public final class MediaPlaybackControlCenter {
    private struct Metadata: Equatable {
        let title: String
        let artist: String?
        let duration: Double
        let rate: Double
        let state: MPNowPlayingPlaybackState
    }

    private static weak var active: MediaPlaybackControlCenter?
    private static weak var persistent: MediaPlaybackControlCenter?
    private static var owner: UUID?
    private let id = UUID()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var availability: (Bool, Bool, Bool)?
    private var published: (metadata: Metadata, elapsed: Double, at: Double)?
    private var artworkRequest: MetaDisposable?
    private var artworkId: MediaResourceId?
    private var artwork: MPMediaItemArtwork?
    private(set) var commandGeneration = UUID()
    private(set) var nowPlayingPublishCount = 0
    private(set) var controlsUpdateCount = 0
    var now = { CACurrentMediaTime() }
    var restoreNowPlaying: (() -> Bool)?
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
        setupRemoteTransportControls()
    }

    func setupNowPlaying(_ song: APSongItem, account: Account) {
        guard Self.owner == id else { return }
        let resource = song.coverResource
        let changed = resource?.id != artworkId
        if changed { resetArtwork(resource?.id) }
        switch song.state {
        case let .playing(position, duration, _):
            publish(song.songName, song.performerName, duration, position, song.status.baseRate, .playing)
        case let .paused(position, duration, _):
            publish(song.songName, song.performerName, duration, position, 0, .paused)
        default:
            publish(song.songName, song.performerName, song.status.duration, song.status.timestamp, 0, song.state == .stoped ? .stopped : .paused)
        }
        guard #available(macOS 10.13.2, *), changed, let resource else { return }
        let request = MetaDisposable()
        artworkRequest = request
        request.set((account.postbox.mediaBox.resourceData(resource)
        |> filter { $0.complete }
        |> take(1)
        |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
        |> map { data in data.read().flatMap { NSImage(isolatedData: $0) } }
        |> deliverOnMainQueue).start(next: { [weak self, weak request] image in
            guard let self, let request, self.artworkRequest === request, Self.owner == self.id,
                  self.artworkId == resource.id, let image, let snapshot = self.published else { return }
            self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            let time = self.now()
            let elapsed = min(snapshot.metadata.duration, snapshot.elapsed + max(0, time - snapshot.at) * snapshot.metadata.rate)
            self.published = (snapshot.metadata, elapsed, time)
            self.write(snapshot.metadata, elapsed: elapsed)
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
        publish(videoTitle, nil, status.duration, status.timestamp, status.status == .playing ? status.baseRate : 0, playing ? .playing : .paused)
    }

    private func publish(_ title: String, _ artist: String?, _ duration: Double, _ position: Double, _ rate: Double, _ state: MPNowPlayingPlaybackState) {
        let length = duration.isFinite ? max(0, duration) : 0
        let elapsed = position.isFinite ? min(length, max(0, position)) : 0
        let speed = rate.isFinite ? max(0, rate) : 0
        let metadata = Metadata(title: title, artist: artist, duration: length, rate: speed, state: state)
        let time = now()
        if let last = published, last.metadata == metadata {
            let expected = min(length, last.elapsed + max(0, time - last.at) * speed)
            if abs(elapsed - expected) < (speed == 0 ? 0.01 : 0.75) { return }
        }
        published = (metadata, elapsed, time)
        write(metadata, elapsed: elapsed)
    }

    private func write(_ metadata: Metadata, elapsed: Double) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyPlaybackDuration: metadata.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: metadata.rate
        ]
        if let artist = metadata.artist {
            info[MPMediaItemPropertyArtist] = artist
            if #available(macOS 10.13.2, *) { info[MPMediaItemPropertyArtwork] = artwork }
        } else {
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        }
        nowPlayingPublishCount += 1
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = metadata.state
    }

    private func resetArtwork(_ resource: MediaResourceId?) {
        artworkRequest?.dispose()
        artworkRequest = nil
        artworkId = resource
        artwork = nil
        published = nil
    }

    public func updateControlsAvaiability(nextEnabled: Bool, prevEnabled: Bool, seekEnabled: Bool = true) {
        guard Self.owner == id else { return }
        if let availability, availability == (nextEnabled, prevEnabled, seekEnabled) { return }
        availability = (nextEnabled, prevEnabled, seekEnabled)
        controlsUpdateCount += 1
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = prevEnabled
        center.nextTrackCommand.isEnabled = nextEnabled
        center.changePlaybackPositionCommand.isEnabled = seekEnabled
    }

    func performCommand(generation: UUID, action: (MediaPlaybackControlCenter) -> Bool) -> MPRemoteCommandHandlerStatus {
        if !Thread.isMainThread {
            return DispatchQueue.main.sync { performCommand(generation: generation, action: action) }
        }
        guard Self.owner == id, commandGeneration == generation else { return .commandFailed }
        return action(self) ? .success : .commandFailed
    }

    public func setupRemoteTransportControls() {
        guard Self.owner == id, targets.isEmpty else { return }
        let registration = commandGeneration
        let center = MPRemoteCommandCenter.shared()
        func bind(_ command: MPRemoteCommand, _ action: @escaping (MediaPlaybackControlCenter, Double) -> Bool) {
            let seeking = command === center.changePlaybackPositionCommand
            let target = command.addTarget { [weak self] event in
                guard let self else { return .commandFailed }
                if Thread.isMainThread, Self.owner != self.id || self.commandGeneration != registration { return .commandFailed }
                let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
                if seeking, position?.isFinite != true { return .commandFailed }
                DispatchQueue.main.async { [weak self] in
                    _ = self?.performCommand(generation: registration) { action($0, position ?? 0) }
                }
                return .success
            }
            targets.append((command, target))
        }
        bind(center.playCommand) { owner, _ in owner.play() }
        bind(center.pauseCommand) { owner, _ in owner.pause() }
        bind(center.togglePlayPauseCommand) { owner, _ in owner.togglePlayPause() }
        bind(center.nextTrackCommand) { owner, _ in owner.nextTrack() }
        bind(center.previousTrackCommand) { owner, _ in owner.prevTrack() }
        bind(center.changePlaybackPositionCommand) { $0.seek($1) }
    }

    private func detach() {
        commandGeneration = UUID()
        resetArtwork(nil)
        availability = nil
        for (command, target) in targets { command.removeTarget(target) }
        targets.removeAll()
    }

    private static func releaseOwner(_ id: UUID) {
        if persistent?.id == id { persistent = nil }
        guard owner == id else { return }
        active = nil
        owner = nil
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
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
        artworkRequest?.dispose()
        let release = { [targets, id] in
            for (command, target) in targets { command.removeTarget(target) }
            Self.releaseOwner(id)
        }
        if Thread.isMainThread { release() } else { DispatchQueue.main.async(execute: release) }
    }
}
