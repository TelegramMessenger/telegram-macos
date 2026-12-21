import Foundation

enum VideoCaptionPCM {
    static func mix(_ data: Data, channels: Int, sampleCount: Int, sampleRate: Int, pts: Double, start: Double, into samples: inout [Float]) -> Bool {
        guard pts.isFinite, start.isFinite, abs(pts - start) < 1e9, (1...8).contains(channels),
              (8000...192000).contains(sampleRate), (1...262144).contains(sampleCount),
              data.count == sampleCount * channels * 2 else { return false }
        let rate = Double(sampleRate) / 16000
        let offset = (pts - start) * 16000
        let first = max(0, Int(offset.rounded()))
        let end = min(samples.count, Int((offset + Double(sampleCount) / rate).rounded()))
        guard first < end else { return false }
        for index in first ..< end {
            let lower = min(sampleCount - 1, max(0, Int(((Double(index) - offset) * rate).rounded())))
            let upper = min(sampleCount, max(lower + 1, Int(((Double(index + 1) - offset) * rate).rounded())))
            var sum = 0
            for sample in lower * channels ..< upper * channels {
                let byte = data.startIndex + sample * 2
                sum += Int(Int16(bitPattern: UInt16(data[byte]) | UInt16(data[byte + 1]) << 8))
            }
            samples[index] = Float(sum) / Float((upper - lower) * channels * 32768)
        }
        return true
    }
}
