import AVFoundation
import Foundation
import HarnessCore

final class DictationSoundPlayer: @unchecked Sendable {
    static let shared = DictationSoundPlayer()

    private let queue = DispatchQueue(label: "org.telegram.teleharness.dictation-sounds", qos: .userInitiated)
    private var sounds: [DictationTone: Data] = [:]
    private var durations: [DictationTone: Double] = [:]
    private var players: [DictationTone: AVAudioPlayer] = [:]
    private var policy = DictationTonePolicy()
    private var pendingStart: DispatchWorkItem?
    private var release: DispatchWorkItem?
    private var startRun = 0
    private var enabledValue = true
    private var volumeValue: Float = 0.5

    var enabled: Bool {
        get { queue.sync { enabledValue } }
        set {
            queue.async {
                self.enabledValue = newValue
                self.silenceIfMuted()
            }
        }
    }

    var volume: Double {
        get { queue.sync { Double(volumeValue) } }
        set {
            let value = Float(min(max(newValue, 0), 1))
            queue.async {
                self.volumeValue = value
                self.silenceIfMuted()
            }
        }
    }

    func prepare() {
        queue.async {
            guard self.audible else { return }
            self.load()
            self.scheduleRelease(after: 0)
        }
    }

    func playProvisionalStart() {
        queue.async {
            guard self.audible else { return }
            self.policy.requestStart()
            self.load()
            self.pendingStart?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.firePendingStart()
            }
            self.pendingStart = item
            self.queue.asyncAfter(deadline: .now() + DictationTonePolicy.chordGrace, execute: item)
        }
    }

    func retractStart() {
        queue.async {
            switch self.policy.retractStart(at: Self.now()) {
            case .drop:
                self.pendingStart?.cancel()
                self.pendingStart = nil
            case .fade:
                self.fadeStart()
            case .none:
                break
            }
        }
    }

    func play(_ tone: DictationTone) {
        queue.async {
            guard self.audible else { return }
            if tone == .start {
                self.pendingStart?.cancel()
                self.pendingStart = nil
            }
            self.sound(tone)
        }
    }

    private var audible: Bool {
        enabledValue && volumeValue > 0
    }

    private static func now() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    private func firePendingStart() {
        pendingStart = nil
        guard audible, policy.startPending else { return }
        sound(.start)
    }

    private func sound(_ tone: DictationTone) {
        load()
        guard let player = players[tone] else { return }
        let duration = durations[tone] ?? player.duration
        guard policy.admit(tone, at: Self.now(), duration: duration) else { return }
        if tone == .start {
            startRun += 1
        }
        player.currentTime = 0
        player.volume = volumeValue
        if !player.isPlaying {
            player.play()
        }
        scheduleRelease(after: duration)
    }

    private func fadeStart() {
        guard let player = players[.start], player.isPlaying else { return }
        player.setVolume(0, fadeDuration: DictationTonePolicy.retractFade)
        let run = startRun
        queue.asyncAfter(deadline: .now() + DictationTonePolicy.retractFade + 0.01) {
            guard self.startRun == run else { return }
            self.players[.start]?.stop()
        }
    }

    private func load() {
        if sounds.isEmpty {
            let tones = DictationTones()
            for tone in DictationTone.allCases {
                sounds[tone] = tones.wav(tone)
                durations[tone] = tones.duration(tone)
            }
        }
        for tone in DictationTone.allCases where players[tone] == nil {
            guard let data = sounds[tone], let player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else { continue }
            player.prepareToPlay()
            players[tone] = player
        }
    }

    private func scheduleRelease(after duration: Double) {
        release?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.releaseIfIdle()
        }
        release = item
        queue.asyncAfter(deadline: .now() + duration + DictationTonePolicy.idleRelease, execute: item)
    }

    private func releaseIfIdle() {
        guard policy.idle(at: Self.now()) else { return }
        release = nil
        players.removeAll()
    }

    private func silenceIfMuted() {
        guard !audible else { return }
        pendingStart?.cancel()
        pendingStart = nil
        release?.cancel()
        release = nil
        for player in players.values {
            player.stop()
        }
        players.removeAll()
    }
}
