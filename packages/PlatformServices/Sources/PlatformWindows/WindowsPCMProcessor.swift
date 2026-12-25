import Foundation
import PlatformServices

final class WindowsPCMProcessor {
    static let minimumSpeed = 0.25
    static let maximumSpeed = 4.0
    static let maximumGain: Float = 4.0

    let format: PlatformPCMFormat
    private let channels: Int
    private let windowFrames: Int
    private let hopFrames: Int
    private let searchFrames: Int
    private let hann: [Float]

    private var inputSamples: [Int16] = []
    private var inputHeadFrames = 0
    private var analysisFrame = 0.0
    private var overlapTail: [Float]
    private var referenceMono: [Float]
    private var hasOverlap = false
    private var outputSamples: [Int16] = []
    private var outputHeadFrames = 0
    private var pullBytes: [UInt8] = []

    init(format: PlatformPCMFormat) {
        self.format = format
        channels = max(1, format.channels)
        let window = max(64, (format.sampleRate / 50) & ~1)
        windowFrames = window
        hopFrames = window / 2
        searchFrames = max(16, format.sampleRate / 200)
        hann = (0 ..< window).map { index in
            Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(index) / Double(window))))
        }
        overlapTail = [Float](repeating: 0, count: (window / 2) * max(1, format.channels))
        referenceMono = [Float](repeating: 0, count: window / 2)
    }

    static func sanitizeSpeed(_ speed: Double) -> Double {
        guard speed.isFinite, speed > 0 else { return 1.0 }
        return min(max(speed, minimumSpeed), maximumSpeed)
    }

    static func sanitizeGain(_ gain: Float) -> Float {
        guard gain.isFinite, gain > 0 else { return 0 }
        return min(gain, maximumGain)
    }

    func reset() {
        inputSamples.removeAll(keepingCapacity: true)
        inputHeadFrames = 0
        analysisFrame = 0
        for i in overlapTail.indices { overlapTail[i] = 0 }
        for i in referenceMono.indices { referenceMono[i] = 0 }
        hasOverlap = false
        outputSamples.removeAll(keepingCapacity: true)
        outputHeadFrames = 0
    }

    func render(into bytes: inout [UInt8], count: Int, speed: Double, gain: Float, source: PlatformPCMSource) {
        let bytesPerFrame = format.bytesPerFrame
        let clampedCount = min(count, bytes.count)
        let wantedFrames = clampedCount / bytesPerFrame
        let usableBytes = wantedFrames * bytesPerFrame
        guard wantedFrames > 0 else {
            for i in 0 ..< clampedCount { bytes[i] = 0 }
            return
        }

        let rate = Self.sanitizeSpeed(speed)
        if abs(rate - 1.0) < 0.0001 {
            renderUnity(into: &bytes, frames: wantedFrames, source: source)
        } else {
            renderStretched(into: &bytes, frames: wantedFrames, rate: rate, source: source)
        }
        for i in usableBytes ..< clampedCount { bytes[i] = 0 }
        Self.applyGain(gain, to: &bytes, count: usableBytes)
    }

    static func applyGain(_ gain: Float, to bytes: inout [UInt8], count: Int) {
        let clamped = sanitizeGain(gain)
        let limit = min(count, bytes.count) & ~1
        if clamped == 1.0 { return }
        if clamped == 0 {
            for i in 0 ..< limit { bytes[i] = 0 }
            return
        }
        var offset = 0
        while offset < limit {
            let raw = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
            let sample = Int16(bitPattern: raw)
            let scaled = (Float(sample) * clamped).rounded()
            let clampedSample = Int16(clamping: Int32(scaled))
            let encoded = UInt16(bitPattern: clampedSample)
            bytes[offset] = UInt8(truncatingIfNeeded: encoded)
            bytes[offset + 1] = UInt8(truncatingIfNeeded: encoded >> 8)
            offset += 2
        }
    }

    private func renderUnity(into bytes: inout [UInt8], frames: Int, source: PlatformPCMSource) {
        if hasOverlap {
            let keepStart = max(0, Int(analysisFrame.rounded()))
            discardInputFrames(keepStart)
            analysisFrame = 0
            hasOverlap = false
            for i in overlapTail.indices { overlapTail[i] = 0 }
        }
        let availableOutput = availableOutputFrames
        let availableInput = availableInputFrames
        if availableOutput == 0 && availableInput == 0 {
            _ = source.render(into: &bytes, count: frames * format.bytesPerFrame)
            return
        }
        var writtenFrames = 0
        if availableOutput > 0 {
            let take = min(frames, availableOutput)
            writeSamples(outputSamples, startFrame: outputHeadFrames, frameCount: take, into: &bytes, destFrame: 0)
            outputHeadFrames += take
            compactOutputIfNeeded()
            writtenFrames += take
        }
        if writtenFrames < frames && availableInputFrames > 0 {
            let take = min(frames - writtenFrames, availableInputFrames)
            writeSamples(inputSamples, startFrame: inputHeadFrames, frameCount: take, into: &bytes, destFrame: writtenFrames)
            inputHeadFrames += take
            compactInputIfNeeded()
            writtenFrames += take
        }
        if writtenFrames < frames {
            let remainingBytes = (frames - writtenFrames) * format.bytesPerFrame
            ensurePullCapacity(remainingBytes)
            _ = source.render(into: &pullBytes, count: remainingBytes)
            let byteOffset = writtenFrames * format.bytesPerFrame
            for i in 0 ..< remainingBytes {
                bytes[byteOffset + i] = pullBytes[i]
            }
        }
    }

    private func renderStretched(into bytes: inout [UInt8], frames: Int, rate: Double, source: PlatformPCMSource) {
        while availableOutputFrames < frames {
            synthesizeGrain(rate: rate, source: source)
        }
        writeSamples(outputSamples, startFrame: outputHeadFrames, frameCount: frames, into: &bytes, destFrame: 0)
        outputHeadFrames += frames
        compactOutputIfNeeded()
    }

    private func synthesizeGrain(rate: Double, source: PlatformPCMSource) {
        if !hasOverlap {
            ensureInputFrames(windowFrames, source: source)
            let base = inputHeadFrames * channels
            for frame in 0 ..< hopFrames {
                for ch in 0 ..< channels {
                    outputSamples.append(inputSamples[base + frame * channels + ch])
                }
            }
            storeTail(startFrame: inputHeadFrames + hopFrames)
            hasOverlap = true
            analysisFrame = Double(hopFrames) * rate
            return
        }

        let nominal = Int(analysisFrame.rounded())
        let minDelta = -min(searchFrames, nominal)
        let maxDelta = searchFrames
        ensureInputFrames(nominal + maxDelta + windowFrames, source: source)

        let bestDelta = findBestOffset(nominal: nominal, minDelta: minDelta, maxDelta: maxDelta)
        let chosenFrame = inputHeadFrames + nominal + bestDelta
        let chosenBase = chosenFrame * channels

        for frame in 0 ..< hopFrames {
            let w = hann[frame]
            for ch in 0 ..< channels {
                let idx = frame * channels + ch
                let mixed = overlapTail[idx] + Float(inputSamples[chosenBase + idx]) * w
                outputSamples.append(Int16(clamping: Int32(mixed.rounded())))
            }
        }

        storeTail(startFrame: chosenFrame + hopFrames)
        analysisFrame += Double(hopFrames) * rate

        let dropFrames = max(0, Int(analysisFrame.rounded()) - searchFrames)
        if dropFrames > 0 {
            let actualDrop = min(dropFrames, availableInputFrames)
            discardInputFrames(actualDrop)
            analysisFrame -= Double(actualDrop)
        }
    }

    private func storeTail(startFrame: Int) {
        let base = startFrame * channels
        let invChannels: Float = channels == 2 ? 0.5 : 1.0
        for frame in 0 ..< hopFrames {
            let w = hann[hopFrames + frame]
            var mono: Float = 0
            for ch in 0 ..< channels {
                let sample = Float(inputSamples[base + frame * channels + ch])
                overlapTail[frame * channels + ch] = sample * w
                mono += sample
            }
            referenceMono[frame] = mono * invChannels
        }
    }

    private func findBestOffset(nominal: Int, minDelta: Int, maxDelta: Int) -> Int {
        let strideStep = max(1, hopFrames / 96)
        var refEnergy: Float = 0
        var idx = 0
        while idx < hopFrames {
            let r = referenceMono[idx]
            refEnergy += r * r
            idx += strideStep
        }
        guard refEnergy > 1.0 else { return 0 }

        func score(delta: Int) -> Float {
            let startFrame = inputHeadFrames + nominal + delta
            var dot: Float = 0
            var energy: Float = 0
            var frame = 0
            let invChannels: Float = channels == 2 ? 0.5 : 1.0
            while frame < hopFrames {
                let base = (startFrame + frame) * channels
                var mono: Float = Float(inputSamples[base])
                if channels == 2 {
                    mono = (mono + Float(inputSamples[base + 1])) * invChannels
                }
                dot += referenceMono[frame] * mono
                energy += mono * mono
                frame += strideStep
            }
            guard energy > 1.0 else { return -Float.greatestFiniteMagnitude }
            return dot / sqrt(energy)
        }

        var bestDelta = 0
        var bestScore = score(delta: 0)
        var delta = minDelta
        while delta <= maxDelta {
            let s = score(delta: delta)
            if s > bestScore {
                bestScore = s
                bestDelta = delta
            }
            delta += 4
        }
        let fineStart = max(minDelta, bestDelta - 3)
        let fineEnd = min(maxDelta, bestDelta + 3)
        for candidate in fineStart ... fineEnd {
            let s = score(delta: candidate)
            if s > bestScore {
                bestScore = s
                bestDelta = candidate
            }
        }
        return bestDelta
    }

    private var availableInputFrames: Int {
        inputSamples.count / channels - inputHeadFrames
    }

    private var availableOutputFrames: Int {
        outputSamples.count / channels - outputHeadFrames
    }

    private func ensurePullCapacity(_ byteCount: Int) {
        if pullBytes.count < byteCount {
            pullBytes = [UInt8](repeating: 0, count: byteCount)
        }
    }

    private func ensureInputFrames(_ required: Int, source: PlatformPCMSource) {
        let missing = required - availableInputFrames
        guard missing > 0 else { return }
        let pullFrames = max(missing, hopFrames)
        let byteCount = pullFrames * format.bytesPerFrame
        ensurePullCapacity(byteCount)
        _ = source.render(into: &pullBytes, count: byteCount)
        inputSamples.reserveCapacity(inputSamples.count + pullFrames * channels)
        var offset = 0
        while offset < byteCount {
            let raw = UInt16(pullBytes[offset]) | (UInt16(pullBytes[offset + 1]) << 8)
            inputSamples.append(Int16(bitPattern: raw))
            offset += 2
        }
    }

    private func discardInputFrames(_ count: Int) {
        inputHeadFrames += count
        compactInputIfNeeded()
    }

    private func compactInputIfNeeded() {
        let totalFrames = inputSamples.count / channels
        if inputHeadFrames >= totalFrames {
            inputSamples.removeAll(keepingCapacity: true)
            inputHeadFrames = 0
        } else if inputHeadFrames >= windowFrames * 4 {
            inputSamples.removeFirst(inputHeadFrames * channels)
            inputHeadFrames = 0
        }
    }

    private func compactOutputIfNeeded() {
        let totalFrames = outputSamples.count / channels
        if outputHeadFrames >= totalFrames {
            outputSamples.removeAll(keepingCapacity: true)
            outputHeadFrames = 0
        } else if outputHeadFrames >= windowFrames * 4 {
            outputSamples.removeFirst(outputHeadFrames * channels)
            outputHeadFrames = 0
        }
    }

    private func writeSamples(_ source: [Int16], startFrame: Int, frameCount: Int, into bytes: inout [UInt8], destFrame: Int) {
        let startSample = startFrame * channels
        let sampleCount = frameCount * channels
        var byteOffset = destFrame * format.bytesPerFrame
        for i in 0 ..< sampleCount {
            let encoded = UInt16(bitPattern: source[startSample + i])
            bytes[byteOffset] = UInt8(truncatingIfNeeded: encoded)
            bytes[byteOffset + 1] = UInt8(truncatingIfNeeded: encoded >> 8)
            byteOffset += 2
        }
    }
}
