import Foundation
import PlatformServices

enum AudioPlayerRendererState {
    case paused
    case playing(rate: Double, didSetRate: Bool)
}

struct AudioPlayerRendererBufferState {
    var state: AudioPlayerRendererState = .paused
    let clock: PlatformMediaClock
    var buffer: PCMRingBuffer
    var bufferMaxChannelSampleIndex: Int64 = 0
    var reachedAudioEnd = false
    var lowWaterSize: Int
    var notifyLowWater: () -> Void
    var updatedRate: () -> Void
    var notifiedLowWater = false
    var overflowData = Data()
    var overflowDataMaxChannelSampleIndex: Int64 = 0
    var renderTimestampTick: Int64 = 0
    var playedInSilence = false

    mutating func dropPlayedInSilence(keeping kept: Int) {
        guard playedInSilence else { return }
        playedInSilence = false
        let frames = buffer.availableBytes / PCMAudioChunk.bytesPerFrame
        let played = clock.seconds * Double(PCMAudioChunk.sampleRate) - Double(bufferMaxChannelSampleIndex - Int64(frames))
        buffer.drop(Int(max(0, min(played.rounded(), Double(frames - kept)))) * PCMAudioChunk.bytesPerFrame)
    }

    var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    mutating func waitForSamples(rate: Double) {
        state = .playing(rate: rate, didSetRate: false)
        guard !reachedAudioEnd else { return }
        clock.setRate(0, anchoredAt: seconds(at: bufferMaxChannelSampleIndex))
    }

    func seconds(at sampleIndex: Int64) -> Double {
        Double(sampleIndex) / Double(PCMAudioChunk.sampleRate)
    }
}

final class AudioPlayerRendererBufferContext: PlatformPCMSource {
    private let lock = NSLock()
    private var value: AudioPlayerRendererBufferState

    init(_ value: AudioPlayerRendererBufferState) {
        self.value = value
    }

    func with<Result>(_ body: (inout AudioPlayerRendererBufferState) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        var filled = 0
        var notifyLowWater: (() -> Void)?
        var updatedRate: (() -> Void)?

        with { context in
            switch context.state {
            case let .playing(rate, didSetRate):
                context.dropPlayedInSilence(keeping: didSetRate ? 0 : 1)
                if context.buffer.availableBytes != 0 {
                    let sampleIndex = context.bufferMaxChannelSampleIndex - Int64(context.buffer.availableBytes / PCMAudioChunk.bytesPerFrame)

                    if !didSetRate {
                        context.state = .playing(rate: rate, didSetRate: true)
                        context.clock.setRate(rate, anchoredAt: context.seconds(at: sampleIndex))
                        updatedRate = context.updatedRate
                    } else {
                        context.renderTimestampTick += 1
                        if context.renderTimestampTick % 1000 == 0 {
                            let delta = context.seconds(at: sampleIndex) - context.clock.seconds
                            if delta > 0.01 {
                                context.clock.setTime(context.seconds(at: sampleIndex))
                                updatedRate = context.updatedRate
                            }
                        }
                    }

                    filled = context.buffer.dequeue(into: &bytes, count: count)
                    #if DEBUG
                    MediaPlayerAudioDebug.renderedBytes &+= Int64(filled)
                    #endif
                    if filled < count {
                        context.waitForSamples(rate: rate)
                    }
                } else if didSetRate {
                    context.waitForSamples(rate: rate)
                }

                if !context.notifiedLowWater {
                    let availableBytes = context.buffer.availableBytes
                    if availableBytes <= context.lowWaterSize {
                        context.notifiedLowWater = true
                        notifyLowWater = context.notifyLowWater
                    }
                }
            case .paused:
                break
            }
        }

        for index in filled ..< max(filled, min(count, bytes.count)) {
            bytes[index] = 0
        }

        notifyLowWater?()
        updatedRate?()
        return filled
    }

    func renderSilence() {
        var nothing: [UInt8] = []
        _ = render(into: &nothing, count: 0)
        with { context in
            if case .playing(_, true) = context.state { context.playedInSilence = true }
        }
    }

    var unreadSamples: (bytes: Data?, end: Int64, overflow: Data) {
        let (storage, unread, end, overflow) = with { context in
            (context.buffer.storage, context.buffer.unread, context.bufferMaxChannelSampleIndex, context.overflowData)
        }
        let bytes = unread.count > 0 ? PCMRingBuffer.copy(storage, head: unread.head, count: unread.count) : nil
        return (bytes, end, overflow)
    }
}

#if DEBUG
enum MediaPlayerAudioDebug {
    static var renderedBytes: Int64 = 0
}
#endif
