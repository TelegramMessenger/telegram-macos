import AppKit
import AVFoundation
import MediaPlayer
import PlatformServices

final class MacMediaControls: PlatformMediaControls {
    func publish(_ item: PlatformNowPlaying?) {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = item.map(info)
        switch item?.state ?? .stopped {
        case .playing: center.playbackState = .playing
        case .paused: center.playbackState = .paused
        case .stopped: center.playbackState = .stopped
        }
    }

    private func info(_ item: PlatformNowPlaying) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyPlaybackDuration: item.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: item.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: item.rate,
        ]
        info[MPMediaItemPropertyArtist] = item.artist
        if item.kind == .video { info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue }
        if #available(macOS 10.13.2, *), let artwork = item.artwork?.cgImage {
            let image = NSImage(cgImage: artwork, size: CGSize(width: artwork.width, height: artwork.height))
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        return info
    }

    func setAvailable(_ commands: PlatformMediaCommands) {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = commands.contains(.previousTrack)
        center.nextTrackCommand.isEnabled = commands.contains(.nextTrack)
        center.changePlaybackPositionCommand.isEnabled = commands.contains(.seek)
    }

    func observePlayback(_ player: AnyObject, _ handler: @escaping (PlatformPlaybackStatus) -> Void) -> PlatformObservation? {
        guard let player = player as? AVPlayer else { return nil }
        let observation = player.observe(\.timeControlStatus, options: [.new]) { player, _ in
            let status: PlatformPlaybackStatus
            switch player.timeControlStatus {
            case .playing: status = .playing
            case .paused: status = .paused
            case .waitingToPlayAtSpecifiedRate: status = .waitingToPlayAtSpecifiedRate
            @unknown default: return
            }
            DispatchQueue.main.async { handler(status) }
        }
        return PlatformBlockObservation { observation.invalidate() }
    }

    func observeCommands(_ handler: @escaping (PlatformMediaCommand) -> Bool) -> PlatformObservation {
        let center = MPRemoteCommandCenter.shared()
        let bindings: [(MPRemoteCommand, (MPRemoteCommandEvent) -> PlatformMediaCommand?)] = [
            (center.playCommand, { _ in .play }),
            (center.pauseCommand, { _ in .pause }),
            (center.togglePlayPauseCommand, { _ in .togglePlayPause }),
            (center.nextTrackCommand, { _ in .nextTrack }),
            (center.previousTrackCommand, { _ in .previousTrack }),
            (center.changePlaybackPositionCommand, { ($0 as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) } }),
        ]
        let targets = bindings.map { command, translate in
            (command, command.addTarget { translate($0).map(handler) == true ? .success : .commandFailed })
        }
        return PlatformBlockObservation { targets.forEach { $0.0.removeTarget($0.1) } }
    }
}
