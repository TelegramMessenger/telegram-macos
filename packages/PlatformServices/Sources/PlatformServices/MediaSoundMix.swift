import Foundation
import TelegramRust

final class MediaSoundMix {
    static let block = 8192
    private static let want = 5
    let rate: Int
    let channels: Int
    let count: Int
    var composition: PortableMediaComposition
    private let decoder: PlatformMediaDecoding
    private let mixer: UInt64
    private var readers: [Int: (segment: Int, value: PlatformMediaSoundReader)] = [:]
    private var input: [Float] = []
    private(set) var position: Int

    init?(_ composition: PortableMediaComposition, _ decoder: PlatformMediaDecoding, channels: Int? = nil, rate: Int? = nil, range: Range<MediaTicks>? = nil) {
        let plan = composition.plan, rate = rate ?? plan.soundRate, channels = channels ?? plan.soundChannels
        guard let frequency = UInt32(exactly: rate), (1 ... 2).contains(channels),
              let mixer = telegram_film_sound_open(UInt64(frequency) | UInt64(channels) << 32, plan.draft.film, plan.draft.film.count).object else { return nil }
        (self.composition, self.decoder, self.channels, self.rate, self.mixer) = (composition, decoder, channels, rate, mixer)
        count = Int((min(range?.upperBound ?? plan.soundEnd, plan.soundEnd).seconds * Double(rate) - 0.000_01).rounded(.up))
        position = range.map { Self.sample($0.lowerBound, rate) } ?? 0
    }

    deinit { _ = loom_bridge_free(mixer) }

    static func sample(_ time: MediaTicks, _ rate: Int) -> Int { Int((time.seconds * Double(rate) + 0.000_01).rounded()) }

    func move(to time: MediaTicks) { position = Self.sample(time, rate) }

    func read(_ maximum: Int = MediaSoundMix.block) throws -> [Float]? {
        let frames = min(count - position, maximum), sounds = composition.plan.sounds
        guard frames > 0 else { return nil }
        var mixed = [Float](repeating: 0, count: frames * channels + Self.want), room = 0
        input.removeAll(keepingCapacity: true)
        append(Int64(position))
        append(Int64(frames))
        for sound in sounds { input.append(composition.volume(of: sound.id)) }
        let asked = input.count
        while true {
            guard telegram_film_sound_read(mixer, input, input.count * 4, &mixed, (room + Self.want) * 4) == TELEGRAM_RUST_DONE else { throw MediaDecodingFailure() }
            func want(_ index: Int) -> UInt32 { mixed[room + index].bitPattern }
            let voice = Int(want(0))
            guard voice > 0 || room == 0 else { break }
            input.removeLast(input.count - asked)
            if voice > 0 { try load(voice: voice - 1, Int(want(1)), from: Int64(want(2)) | Int64(Int32(bitPattern: want(3))) << 32, count: Int(want(4))) }
            if voice == 0 || voice == sounds.count { room = frames * channels }
        }
        position += frames
        mixed.removeLast(Self.want)
        return mixed
    }

    private func append(_ value: Int64) {
        input.append(Float(bitPattern: UInt32(truncatingIfNeeded: value)))
        input.append(Float(bitPattern: UInt32(truncatingIfNeeded: value >> 32)))
    }

    private func load(voice: Int, _ segment: Int, from start: Int64, count: Int) throws {
        let part = composition.plan.sounds[voice].parts[segment]
        if start >= 0, readers[voice]?.segment != segment { readers[voice] = decoder.openSound(of: part.url, index: part.stream).map { (segment, $0) } }
        guard let reader = readers[voice]?.value, start < 0 || MediaTicks(value: start).time.map(reader.seek(to:)) == true else { throw MediaDecodingFailure() }
        var missing = count
        while missing > 0 {
            switch reader.read() {
            case .ended:
                input += [0, 0, 0, 0]
                return
            case .failed where missing < count:
                readers[voice] = nil
                return
            case .failed: throw MediaDecodingFailure()
            case let .next(sound):
                guard !sound.samples.isEmpty, sound.samples.count.isMultiple(of: part.channels) else { throw MediaDecodingFailure() }
                append(sound.time.ticks)
                append(Int64(sound.time.timescale) | Int64(sound.samples.count) << 32)
                input += sound.samples
                missing -= sound.samples.count / part.channels
            }
        }
    }
}
