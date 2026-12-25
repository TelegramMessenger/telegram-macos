#if !canImport(AppKit)
import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
@testable import MediaPlayerVideo
import PlatformServices
import XCTest

final class SampleTime {
    private let lock = NSLock()
    private var value = 0.0

    var now: Double {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

enum SampleFilm {
    static let rate = 44100
    static let chunk = 1024
    static let framesPerSecond = 30

    static func picture(_ number: Int, width: Int = 2) -> MediaDecodeSampleBuffer {
        var bytes = [UInt8](repeating: 0, count: width * 4)
        (bytes[0], bytes[1], bytes[3]) = (UInt8(number & 0xff), UInt8(number >> 8), 255)
        let buffer = MediaPlaneBuffer(format: .bgra, width: width, height: 1, bytes: bytes)!
        return MediaDecodeSampleBuffer(.video(buffer), position: MediaTime(value: Int64(number), timescale: Int32(framesPerSecond)),
                                       duration: MediaTime(value: 1, timescale: Int32(framesPerSecond)))
    }

    static func sound(from start: Int, count: Int = chunk) -> MediaDecodeSampleBuffer {
        var data = Data(capacity: count * 4)
        for index in start ..< start + count {
            let value = UInt32(index + 1)
            for shift in [0, 8, 16, 24] as [UInt32] { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        return MediaDecodeSampleBuffer(.audio(data, sampleCount: count), position: MediaTime(value: Int64(start), timescale: Int32(rate)),
                                       duration: MediaTime(value: Int64(count), timescale: Int32(rate)))
    }

    static func sounds(seconds: Double, from start: Double = 0) -> [MediaDecodeSampleBuffer] {
        stride(from: Int((start * Double(rate)).rounded()), to: Int((seconds * Double(rate)).rounded()), by: chunk).map {
            sound(from: $0, count: min(chunk, Int((seconds * Double(rate)).rounded()) - $0))
        }
    }

    static func pictures(seconds: Double, from start: Double = 0, width: Int = 2) -> [MediaDecodeSampleBuffer] {
        (Int((start * Double(framesPerSecond)).rounded()) ..< Int((seconds * Double(framesPerSecond)).rounded())).map { picture($0, width: width) }
    }
}

final class SampleFeed {
    private struct Held { weak var sample: MediaDecodeSampleBuffer? }
    private var given: [Held] = []
    var alive: Int {
        given.removeAll { $0.sample == nil }
        return given.count
    }
    var samples: [MediaDecodeSampleBuffer] = []
    var next = 0
    var held = false
    var calls = 0

    func attach(to queue: PlatformSampleQueue, on data: DispatchQueue) {
        queue.stopRequestingMediaData()
        queue.requestMediaDataWhenReady(on: data) { [weak self, weak queue] in
            guard let self, let queue else { return }
            calls += 1
            while queue.isReadyForMoreMediaData {
                guard !held, next < samples.count else { return queue.stopRequestingMediaData() }
                let original = samples[next]
                let sample = MediaDecodeSampleBuffer(original.content, position: original.position, duration: original.duration)
                given.append(Held(sample: sample))
                queue.enqueue(sample)
                next += 1
            }
        }
    }
}

final class SampleDevice {
    var buffered: [Int] = []
    var drift = 0.0
    var prefill = 4410
    var chunk = 441
    var played: [Int] = []
    var heard: Int?
    private var owed = 0.0

    func run(_ output: HeadlessPCMOutput, for seconds: Double) {
        guard output.isRunning else { return }
        owed += seconds * Double(SampleFilm.rate) * output.speed * (1 + drift)
        let count = min(Int(owed), buffered.count)
        owed -= Double(count)
        if count == buffered.count { owed = 0 }
        for value in buffered.prefix(count) where value > 0 { played.append(value - 1) }
        buffered.removeFirst(count)
        heard = buffered.first.flatMap { $0 > 0 ? $0 - 1 : nil }
        while buffered.count < prefill {
            let bytes = output.render(frames: chunk)
            let filled = output.filled / 4
            guard !bytes.isEmpty, filled > 0 else { return }
            for frame in 0 ..< filled {
                let base = frame * 4
                buffered.append((0 ..< 4).reduce(0) { $0 | Int(bytes[base + $1]) << ($1 * 8) })
            }
        }
    }

    func drop() {
        (buffered, owed, heard) = ([], 0, nil)
    }
}

final class SampleAudio: PlatformAudio {
    private let base: HeadlessAudio
    private var observers: [Int: () -> Void] = [:]
    private var nextObserver = 0

    init(now: @escaping () -> Double) {
        base = HeadlessAudio(now: now)
    }

    var outputs: [HeadlessPCMOutput] { base.outputs }
    var opens: Bool { get { base.opens } set { base.opens = newValue } }
    var starts: Bool { get { base.starts } set { base.starts = newValue } }

    func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        base.makeOutput(format, speed: speed, gain: gain, source: source)
    }

    func makeOutputClock() -> PlatformMediaClock { base.makeOutputClock() }
    func makeHostClock() -> PlatformMediaClock { base.makeHostClock() }

    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        nextObserver += 1
        let id = nextObserver
        observers[id] = changed
        return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
    }

    func changeDefaultOutput() {
        for observer in observers.values { observer() }
    }
}

final class SampleRig {
    let time = SampleTime()
    let audio: SampleAudio
    let display = LoomEffects.videoLayer()
    let data = DispatchQueue(label: "sample.rig.data")
    let pictures = SampleFeed()
    let sounds = SampleFeed()
    let device = SampleDevice()
    let speaker = DispatchQueue(label: "sample.rig.sound")
    var player: PortableSampleSynchronizer!
    var sound: PortableSoundClock!
    var queue: (any PlatformAudioSampleQueue)?
    private var timers: [(due: Double, block: () -> Void)] = []
    private var nextTick = 0.0
    private(set) var shown: [(number: Int, late: Double)] = []
    private(set) var largestLead = 0.0
    private(set) var largestLag = 0.0
    private(set) var mostPicturesHeld = 0
    private(set) var mostSoundAhead = 0.0
    private(set) var latest = 0.0
    var watchesBackwards = true

    init(audio: ((SampleTime) -> PlatformAudio)? = nil) {
        let time = time
        let headless = SampleAudio(now: { time.now })
        self.audio = headless
        sound = PortableSoundClock(audio: audio?(time) ?? headless, queue: speaker, interval: nil, now: { time.now })
        player = PortableSampleSynchronizer(videoDisplay: display, sound: sound) { [weak self] wait, block in
            guard let self else { return }
            timers.append((self.time.now + wait, block))
        }
    }

    var output: HeadlessPCMOutput? { audio.outputs.last { !$0.isClosed } }
    var seconds: Double { player.currentTimeSeconds }

    var level: Int? {
        (display.contents as? LoomPixelImage).map { Int($0.pixels[0]) | Int($0.pixels[1]) << 8 }
    }

    func start(rate: Float = 1, sound: Bool = true) {
        player.setRate(0, atSeconds: 0)
        if sound {
            queue = player.attachAudio(muted: false, volume: 1)
        }
        player.setRate(rate, atSeconds: nil)
        request()
        drain()
    }

    func request() {
        pictures.attach(to: player.videoQueue, on: data)
        if let queue { sounds.attach(to: queue, on: data) }
    }

    func seek(to target: Double, rate: Float, meanwhile: () -> Void = {}) {
        player.setRate(0, atSeconds: nil)
        player.videoQueue.stopRequestingMediaData()
        player.videoQueue.flush()
        queue?.stopRequestingMediaData()
        queue?.flush()
        player.setRate(0, atSeconds: target)
        pictures.next = pictures.samples.firstIndex { $0.position.seconds >= target } ?? pictures.samples.count
        sounds.next = sounds.samples.firstIndex { ($0.position + $0.duration).seconds > target } ?? sounds.samples.count
        device.drop()
        shown = []
        latest = target
        meanwhile()
        request()
        drain()
        player.setRate(rate, atSeconds: nil)
        drain()
    }

    func drain() {
        for _ in 0 ..< 3 {
            data.sync {}
            speaker.sync {}
            var done = false
            DispatchQueue.main.async { done = true }
            while !done { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001)) }
            PortableSampleVideoLayer.decoding.sync {}
        }
    }

    func run(for duration: Double, step: Double = 0.005, each: ((SampleRig) -> Void)? = nil) {
        let end = time.now + duration
        while time.now < end - step / 2 {
            time.now += step
            if let output { device.run(output, for: step) }
            if time.now >= nextTick {
                nextTick = time.now + 0.02
                sound.tick()
            }
            let due = timers.filter { $0.due <= time.now }
            timers.removeAll { $0.due <= time.now }
            due.forEach { $0.block() }
            drain()
            observe()
            each?(self)
        }
    }

    private func observe() {
        let now = seconds
        if watchesBackwards { XCTAssertGreaterThanOrEqual(now, latest - 1e-9) }
        latest = now
        if let level, shown.last?.number != level {
            shown.append((level, now - Double(level) / Double(SampleFilm.framesPerSecond)))
        }
        if let heard = device.heard {
            let apart = now - Double(heard) / Double(SampleFilm.rate)
            largestLead = max(largestLead, apart)
            largestLag = max(largestLag, -apart)
        }
        mostPicturesHeld = max(mostPicturesHeld, pictures.alive)
        if queue != nil, let heard = device.heard, sounds.next > 0 {
            let fed = sounds.samples[sounds.next - 1]
            mostSoundAhead = max(mostSoundAhead, (fed.position + fed.duration).seconds - Double(heard) / Double(SampleFilm.rate))
        }
    }
}
#endif
