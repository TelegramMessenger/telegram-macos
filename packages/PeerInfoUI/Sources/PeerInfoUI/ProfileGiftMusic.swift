import Foundation
import LoomApp
import PlatformServices
import ProfileMusicAnalysis
import SwiftSignalKit
import TelegramMedia

final class ProfileGiftMusic {
    static let rate = 30.0
    let analysis = ProfileMusicLiveAnalysis(framesPerSecond: MediaPlayer.audioFeatureFrameRate)
    var changed: (() -> Void)?
    private let playback = MetaDisposable()
    private var status: MediaPlayerStatus?
    private var known = 0.0

    func setPlayer(_ player: MediaPlayer?) {
        playback.set(nil)
        analysis.reset()
        (status, known) = (nil, 0)
        defer { changed?() }
        guard let player else { return }
        let subscriptions = DisposableSet()
        playback.set(subscriptions)
        subscriptions.add((player.status |> deliverOnMainQueue).start(next: { [weak self] in self?.updateStatus($0) }))
        subscriptions.add((player.audioFeatures |> deliverOnMainQueue).start(next: { [weak self] frames in
            guard let self else { return }
            analysis.append(frames)
            if known < PlatformClock.now + 0.3 { changed?() }
        }))
    }

    func updateStatus(_ status: MediaPlayerStatus) {
        if let previous = self.status, previous.seekId != status.seekId { analysis.reset() }
        self.status = status
        changed?()
    }

    func song(at now: Double) -> Value {
        guard let status, status.status == .playing, status.generationTimestamp > 0 else { return .record(["playing": .bool(false)]) }
        let start = status.timestamp + (max(0, now - status.generationTimestamp) - Platform.current.sounds.outputLatency) * status.baseRate
        var rows: [Value] = [], hits: [Value] = []
        while rows.count < 66, let pulse = analysis.sample(at: start + Double(rows.count) / Self.rate * status.baseRate) {
            let time = now + Double(rows.count) / Self.rate
            hits += pulse.recent.filter { rows.isEmpty || $0.since < status.baseRate / Self.rate }.map { .list([.double(time - $0.since / status.baseRate), .double($0.accent)]) }
            rows.append(.list([pulse.beat, pulse.bass, pulse.energy].map { .double($0) }))
        }
        known = now + Double(rows.count) / Self.rate
        return .record(["playing": .bool(!rows.isEmpty), "since": .double(now), "rate": .double(Self.rate), "rows": .list(rows), "hits": .list(hits)])
    }

    deinit { playback.dispose() }
}
