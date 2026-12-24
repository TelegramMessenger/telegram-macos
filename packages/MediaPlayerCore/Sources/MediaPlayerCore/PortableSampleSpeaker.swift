#if !canImport(AppKit)
import Foundation
import PlatformServices

final class PortableSampleSpeaker {
    private static let retryDelay = 1.0

    let queue = DispatchQueue(label: "media.player.speaker", qos: .userInteractive)
    private let audio: PlatformAudio
    private let clock: PortableSampleClock
    private let now: () -> Double
    private let interval: Double?
    private var sound: PortableSampleAudio?
    private var output: PlatformPCMOutput?
    private var isRunning = false
    private var rate = 1.0
    private var gain: Float = 1
    private var retryAt = 0.0
    private var timer: DispatchSourceTimer?

    init(audio: PlatformAudio, clock: PortableSampleClock, interval: Double?, now: @escaping () -> Double) {
        (self.audio, self.clock, self.interval, self.now) = (audio, clock, interval, now)
    }

    deinit {
        timer?.cancel()
        output?.close()
    }

    func play(_ sound: PortableSampleAudio?) {
        queue.async { [self] in
            if sound !== self.sound { discard() }
            self.sound = sound
            retryAt = 0
            apply()
        }
    }

    func update() {
        queue.async { [self] in
            retryAt = 0
            apply()
        }
    }

    func reset() {
        queue.async { [self] in output?.reset {} }
    }

    func reopen() {
        queue.async { [self] in
            discard()
            retryAt = 0
            sound?.forget()
            if clock.requestedRate > 0 { sound?.hold() }
            apply()
        }
    }

    func close() {
        queue.async { [self] in
            discard()
            sound = nil
            run(false)
        }
    }

    func tick() {
        if isRunning, output?.isRunning != true {
            discard()
            retryAt = now() + Self.retryDelay
            sound?.playSilently()
        } else if output == nil, clock.requestedRate > 0, now() >= retryAt {
            apply()
        }
        sound?.tick()
    }

    private func apply() {
        guard let sound else {
            run(false)
            return
        }
        let wanted = clock.requestedRate
        guard wanted > 0 else {
            if isRunning { output?.stop() }
            isRunning = false
            run(false)
            return
        }
        run(true)
        if output == nil, now() >= retryAt {
            (rate, gain) = (wanted, sound.gain)
            output = audio.makeOutput(PlatformPCMFormat(sampleRate: Int(PortableSample.sampleRate), channels: 2), speed: rate, gain: gain, source: sound)
            if output == nil { retryAt = now() + Self.retryDelay }
        }
        if let output {
            if rate != wanted {
                rate = wanted
                output.setSpeed(wanted)
            }
            if gain != sound.gain {
                gain = sound.gain
                output.setVolume(gain)
            }
            if !isRunning {
                isRunning = output.start()
                if !isRunning {
                    discard()
                    retryAt = now() + Self.retryDelay
                }
            }
        }
        if !isRunning { sound.playSilently() }
    }

    private func discard() {
        output?.close()
        output = nil
        isRunning = false
    }

    private func run(_ active: Bool) {
        guard active else {
            timer?.cancel()
            timer = nil
            return
        }
        guard timer == nil, let interval else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }
}
#endif
