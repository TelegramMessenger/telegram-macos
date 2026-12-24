#if !canImport(AppKit)
import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices

final class PortableSample {
    static let sampleRate: Int32 = 44100
    static let channels = 2
    static let bytesPerFrame = 4

    let buffer: MediaDecodeSampleBuffer
    let display: PlatformSampleDisplay

    init(_ buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay) {
        (self.buffer, self.display) = (buffer, display)
    }

    static func read(_ sample: AnyObject) -> (buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)? {
        if let marked = sample as? PortableSample { return (marked.buffer, marked.display) }
        return (sample as? MediaDecodeSampleBuffer).map { ($0, .normal) }
    }

    static func audio(_ buffer: MediaDecodeSampleBuffer) -> (data: Data, frames: Int)? {
        guard case let .audio(data, count) = buffer.content, count > 0, data.count >= count * bytesPerFrame, buffer.position.isNumeric else { return nil }
        return (data, count)
    }

    static func picture(_ buffer: MediaDecodeSampleBuffer) -> MediaPlaneBuffer? {
        guard case let .video(picture) = buffer.content else { return nil }
        return picture
    }

    static func wrap(_ buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay) -> AnyObject {
        display == .normal ? buffer : PortableSample(buffer, display: display)
    }
}

final class PortableAudioSampleNormalizer: PlatformAudioSampleNormalizer {
    private var continuity = PlatformAudioContinuity<MediaTime>()

    func reset() {
        continuity.reset()
    }

    func normalize(_ sample: AnyObject) -> AnyObject {
        guard let (buffer, display) = PortableSample.read(sample), let audio = PortableSample.audio(buffer) else {
            continuity.reset()
            return sample
        }
        var normalized = sample
        continuity.add(Int64(audio.frames), sampleRate: PortableSample.sampleRate, at: buffer.position,
                       expected: { $0 + MediaTime(value: $1, timescale: $2) },
                       seconds: { ($1 - $0).seconds }) { due in
            guard due != buffer.position else { return true }
            normalized = PortableSample.wrap(MediaDecodeSampleBuffer(buffer.content, position: due, duration: buffer.duration), display: display)
            return true
        }
        return normalized
    }
}

final class PortableSampleBuffers: PlatformSampleBuffers {
    func sampleForImmediateDisplay(_ sample: AnyObject) -> AnyObject? {
        PortableSample.read(sample).map { PortableSample($0.buffer, display: .immediate) }
    }

    func sampleMarkedDoNotDisplay(_ sample: AnyObject) -> AnyObject? {
        PortableSample.read(sample).map { PortableSample($0.buffer, display: .hidden) }
    }

    func sampleShifted(_ sample: AnyObject, bySeconds seconds: Double) -> AnyObject? {
        guard let (buffer, display) = PortableSample.read(sample), buffer.position.isNumeric,
              let ticks = Int64(exactly: (seconds * Double(buffer.position.timescale)).rounded()) else { return nil }
        let position = buffer.position + MediaTime(value: ticks, timescale: buffer.position.timescale)
        return PortableSample.wrap(MediaDecodeSampleBuffer(buffer.content, position: position, duration: buffer.duration), display: display)
    }

    func isVideoPreroll(_ sample: AnyObject, before: Double?, seekingVideo: Bool) -> Bool {
        guard let before, let (buffer, _) = PortableSample.read(sample) else { return false }
        return PlatformSampleRules.isPreroll(start: buffer.position.seconds, before: before, seekingVideo: seekingVideo,
                                             isPicture: { PortableSample.picture(buffer) != nil },
                                             end: { (buffer.position + buffer.duration).seconds })
    }

    func audioSampleAfterSeek(_ sample: AnyObject, from: Double?) -> AnyObject? {
        guard let from else { return sample }
        guard let (buffer, display) = PortableSample.read(sample) else { return nil }
        let start = buffer.position.seconds, audio = PortableSample.audio(buffer)
        let length = audio.map { MediaTime(value: Int64($0.frames), timescale: PortableSample.sampleRate) } ?? buffer.duration
        return PlatformSampleRules.audioAfterSeek(sample, from: from, start: start,
                                                  end: { (buffer.position + length).seconds },
                                                  count: { audio?.frames ?? 1 },
                                                  time: { start + Double($0) / Double(PortableSample.sampleRate) },
                                                  tail: { first, count in
            guard let audio else { return nil }
            let skipped = MediaTime(value: Int64(first), timescale: PortableSample.sampleRate)
            let data = Data(audio.data.dropFirst(first * PortableSample.bytesPerFrame).prefix(count * PortableSample.bytesPerFrame))
            return PortableSample.wrap(MediaDecodeSampleBuffer(.audio(data, sampleCount: count), position: buffer.position + skipped,
                                                               duration: MediaTime(value: Int64(count), timescale: PortableSample.sampleRate)), display: display)
        })
    }

    func videoPresentationDimensions(_ sample: AnyObject) -> CGSize {
        guard let (buffer, _) = PortableSample.read(sample), let picture = PortableSample.picture(buffer) else { return .zero }
        return CGSize(width: picture.width, height: picture.height)
    }

    func hasVideoImageBuffer(_ sample: AnyObject) -> Bool {
        PortableSample.read(sample).map { PortableSample.picture($0.buffer) != nil } ?? false
    }

    func makeAudioNormalizer() -> any PlatformAudioSampleNormalizer {
        PortableAudioSampleNormalizer()
    }

    func sampleTimescale(_ sample: AnyObject) -> Int32? {
        guard let (buffer, _) = PortableSample.read(sample), buffer.position.isNumeric else { return nil }
        return buffer.position.timescale
    }

    func enqueueSample(_ sample: AnyObject, on display: AnyObject) {
        if let queue = display as? PlatformSampleQueue {
            queue.enqueue(sample)
            return
        }
        guard let layer = display as? LoomVideoLayer, let (buffer, mark) = PortableSample.read(sample), mark != .hidden,
              let picture = PortableSample.picture(buffer) else { return }
        let pixels = picture.bgra()
        let show = {
            let turned = PortableSampleVideoLayer.turned(pixels, width: picture.width, height: picture.height, by: layer.quarterTurns)
            layer.contents = LoomPixelImage(width: turned.width, height: turned.height, bytesPerRow: turned.width * 4, pixels: turned.pixels)
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
    }
}
#endif
