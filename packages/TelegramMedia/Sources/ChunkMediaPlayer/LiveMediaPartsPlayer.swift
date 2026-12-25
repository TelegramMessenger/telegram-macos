import Foundation
import MediaPlayerCore
import SwiftSignalKit
#if canImport(AVFoundation)
import TelegramMediaPlayer
#endif

public final class LiveMediaPartsPlayer: MediaPartsPlayer {
    private final class Source: ChunkMediaPlayerSourceImpl {
        private static let liveDuration: Double = 1.0e12
        private let state = Promise<ChunkMediaPlayerPartsState>()

        var partsState: Signal<ChunkMediaPlayerPartsState, NoError> { self.state.get() }

        init() { self.show([]) }

        func show(_ parts: [MediaPart]) {
            let parts = parts.map {
                ChunkMediaPlayerPart(startTime: $0.startTime, endTime: $0.endTime, content: ChunkMediaPlayerPart.TempFile(file: $0.file), codecName: $0.codecName, offsetTime: $0.offsetTime)
            }
            self.state.set(.single(ChunkMediaPlayerPartsState(duration: Self.liveDuration, content: .parts(parts))))
        }

        func seek(id _: Int, position _: Double) {}
        func updatePlaybackState(seekTimestamp _: Double, position _: Double, isPlaying _: Bool) {}
    }

    public static func info(path: String) -> PartInfo? {
        #if canImport(AVFoundation)
        guard let info = extractFFMpegMediaInfo(path: path), info.audio != nil || info.video != nil else { return nil }
        return (info.audio?.duration.seconds, info.video?.codecName)
        #else
        return nil
        #endif
    }

    private let source = Source()
    private let player: ChunkMediaPlayerV2

    public var status: Signal<MediaPlayerStatus, NoError> { self.player.status }
    public var onVideoFrameDimensions: ((CGSize) -> Void)? {
        get { self.player.onVideoFrameDimensions }
        set { self.player.onVideoFrameDimensions = newValue }
    }

    public init(view: MediaPlayerView) {
        self.player = ChunkMediaPlayerV2(params: .init(useV2Reader: true, appliesContentFilter: false), source: .custom(self.source), video: true, enableSound: true, minimumPlayableDuration: 0.2, playerNode: view)
    }

    public func setParts(_ parts: [MediaPart]) { self.source.show(parts) }
    public func seek(timestamp: Double, play: Bool) { self.player.seek(timestamp: timestamp, play: play) }
    public func pause() { self.player.pause() }
}
