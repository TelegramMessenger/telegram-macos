import AppKit
import CoreAudio
import ProfileMusicAnalysis
import SwiftSignalKit
import TelegramMedia

final class ProfileGiftMusic {
    let analysis = ProfileMusicLiveAnalysis(framesPerSecond: MediaPlayer.audioFeatureFrameRate)
    private let playback = MetaDisposable()
    private var status: MediaPlayerStatus?
    private var outputLatency: Double = 0
    private var level: Double = 0
    private var lastAnalysisTime: Double?
    private(set) var club: Double = 0
    private(set) var lightingPulse = ProfileOrbitPulse(on: 1)
    private var clubVelocity: Double = 0

    func setPlayer(_ player: MediaPlayer?) {
        playback.set(nil)
        analysis.reset()
        status = nil
        lastAnalysisTime = nil
        guard let player else { return }
        updateOutputLatency()
        let subscriptions = DisposableSet()
        playback.set(subscriptions)
        subscriptions.add((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.updateStatus(status)
        }))
        subscriptions.add((player.audioFeatures |> deliverOnMainQueue).start(next: { [weak self] frames in
            self?.analysis.append(frames)
        }))
        let center = NotificationCenter.default
        let observer = center.addObserver(forName: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil, queue: .main) { [weak self] _ in
            self?.updateOutputLatency()
        }
        subscriptions.add(ActionDisposable { center.removeObserver(observer) })
    }

    func updateStatus(_ status: MediaPlayerStatus) {
        if let previous = self.status, previous.seekId != status.seekId {
            analysis.reset()
            lastAnalysisTime = nil
        }
        self.status = status
    }

    func reset() {
        setPlayer(nil)
        level = 0
        club = 0
        lightingPulse = ProfileOrbitPulse(on: 1)
        clubVelocity = 0
    }

    func step(dt: Double, now: Double) -> ProfileOrbitPulse {
        let playing = status.map { $0.status == .playing && $0.generationTimestamp > 0 } ?? false
        let music = status.flatMap { status in
            let elapsed = playing ? max(0, now - status.generationTimestamp) - outputLatency : 0
            let position = status.timestamp + elapsed * status.baseRate
            return analysis.sample(at: position)
        }
        let target: Double = playing && music != nil ? 1 : 0
        let dt = min(max(dt, 0), 0.05)
        level += (target - level) * (1 - exp(-dt / 0.35))
        if !playing {
            lastAnalysisTime = nil
        } else if music != nil {
            lastAnalysisTime = now
        }
        let clubTarget: Double = lastAnalysisTime.map { now - $0 <= 0.25 } == true ? 1 : 0
        let omega = 2 * Double.pi / (clubTarget > 0 ? 0.9 : 0.6)
        clubVelocity += (omega * omega * (clubTarget - club) - 2 * omega * clubVelocity) * dt
        club += clubVelocity * dt
        if abs(club - clubTarget) < 0.001 && abs(clubVelocity) < 0.001 {
            club = clubTarget
            clubVelocity = 0
        }
        let lightingLevel = playing ? level : 0
        let lightingBlend = 1 - exp(-dt / 0.12)
        lightingPulse.beat += ((music?.beat ?? 0) * lightingLevel - lightingPulse.beat) * lightingBlend
        lightingPulse.bass += ((music?.bass ?? 0) * lightingLevel - lightingPulse.bass) * lightingBlend
        guard level > 0.001, let music else { return .silence }
        return ProfileOrbitPulse(on: level, beat: music.beat, bass: music.bass, energy: music.energy,
                                 recent: music.recent.map { .init(since: $0.since, accent: $0.accent) })
    }

    private func updateOutputLatency() {
        var device = AudioDeviceID(0)
        var output = AudioAddress.outputDevice
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &output, 0, nil, &size, &device) == noErr else {
            outputLatency = 0
            return
        }

        func property<T>(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope, fallback: T) -> T {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var value = fallback
            var size = UInt32(MemoryLayout<T>.size)
            withUnsafeMutablePointer(to: &value) { pointer in
                _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
            }
            return value
        }

        let rate = property(kAudioDevicePropertyNominalSampleRate, scope: kAudioObjectPropertyScopeGlobal, fallback: 0.0)
        let latency = property(kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeOutput, fallback: UInt32(0))
        let safety = property(kAudioDevicePropertySafetyOffset, scope: kAudioObjectPropertyScopeOutput, fallback: UInt32(0))
        outputLatency = rate > 0 ? (Double(latency) + Double(safety)) / rate : 0
    }

    deinit {
        playback.dispose()
    }
}

struct ProfileGiftDrag {
    let start: CGPoint
    var dragged = false
    private var samples: [(point: CGPoint, time: TimeInterval)]

    init(at point: CGPoint, time: TimeInterval) {
        start = point
        samples = [(point, time)]
    }

    mutating func record(_ point: CGPoint, at time: TimeInterval) -> CGSize {
        samples.append((point, time))
        samples.removeAll { time - $0.time > 0.1 }
        guard let first = samples.first, time - first.time > 0.001 else { return .zero }
        let duration = time - first.time
        return CGSize(width: (point.x - first.point.x) / duration, height: (point.y - first.point.y) / duration)
    }
}
