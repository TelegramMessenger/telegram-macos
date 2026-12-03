import Foundation

func mediaLabMemoryCase(_ name: String) {
    guard let path = ProcessInfo.processInfo.environment["MEDIA_LAB_MEMORY_CASE_FILE"] else { return }
    try? Data(name.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
}
import CoreMedia
import CoreVideo
import MediaDecodeXPC

struct MediaLabDigest {
    private var value: UInt64 = 14_695_981_039_346_656_037

    mutating func append(_ pointer: UnsafeRawPointer, count: Int) {
        let bytes = pointer.assumingMemoryBound(to: UInt8.self)
        for index in 0 ..< count {
            value = (value ^ UInt64(bytes[index])) &* 1_099_511_628_211
        }
    }

    mutating func append(_ number: Int64) {
        var number = number.littleEndian
        withUnsafeBytes(of: &number) { append($0.baseAddress!, count: $0.count) }
    }

    mutating func append(_ text: String) {
        for byte in text.utf8 {
            value = (value ^ UInt64(byte)) &* 1_099_511_628_211
        }
    }

    var text: String { String(value, radix: 16) }
}

func mediaLabNow() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
}

func mediaLabPercentile(_ values: [Double], fraction: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let values = values.sorted()
    return values[min(values.count - 1, Int(Double(values.count - 1) * fraction))]
}

final class MediaLabMeasurement {
    var thumbnailImage: CGImage?
    var webm = false
    var hardwareAccelerated = false
    var outputs = 0
    var frames = 0
    var samples = 0
    var width = 0
    var height = 0
    var firstFrame = 0.0
    var total = 0.0
    var steps: [Double] = []
    var frameSteps: [Double]?
    var eof = false
    var error: String?
    var content = MediaLabDigest()
    var timing = MediaLabDigest()

    func appendTiming(pts: CMTime, duration: CMTime) {
        timing.append(pts.value)
        timing.append(Int64(pts.timescale))
        timing.append(duration.value)
        timing.append(Int64(duration.timescale))
        outputs += 1
    }

    func appendVideo(_ buffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        frames += 1
        appendTiming(pts: pts, duration: duration)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        if webm {
            content.append(Int64(kCVPixelFormatType_32BGRA))
            content.append(Int64(width))
            content.append(Int64(height))
            if format == kCVPixelFormatType_32ARGB {
                guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { error = "Cannot lock beta WebM pixels"; return }
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer) >= width * 4 else { error = "Missing beta WebM pixels"; return }
                for row in 0 ..< height {
                    content.append(base.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer)), count: width * 4)
                }
            } else {
                let conversionStart = mediaLabNow()
                guard let pixels = MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: width * 4, unpremultiply: true) else { error = "WebM pixel canonicalization failed"; return }
                let conversionTime = mediaLabNow() - conversionStart
                total += conversionTime
                if !steps.isEmpty { steps[steps.count - 1] += conversionTime }
                if frames == 1 { firstFrame += conversionTime }
                if let count = frameSteps?.count, count > 0 { frameSteps?[count - 1] += conversionTime }
                pixels.withUnsafeBytes { content.append($0.baseAddress!, count: $0.count) }
            }
            return
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        content.append(Int64(format))
        content.append(Int64(width))
        content.append(Int64(height))
        let planes = CVPixelBufferGetPlaneCount(buffer)
        if planes == 0 {
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { error = "Missing image bytes"; return }
            for row in 0 ..< height {
                content.append(base.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer)), count: width * 4)
            }
        } else {
            let bytesPerElement = format == 0x78343230 || format == 0x78663230 ? 2 : 1
            for plane in 0 ..< planes {
                guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { error = "Missing image plane"; return }
                let planeWidth = CVPixelBufferGetWidthOfPlane(buffer, plane)
                let bytes = planeWidth * bytesPerElement * (plane == 1 ? 2 : 1)
                for row in 0 ..< CVPixelBufferGetHeightOfPlane(buffer, plane) {
                    content.append(base.advanced(by: row * CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)), count: bytes)
                }
            }
        }
    }

    func appendAudio(_ data: UnsafeRawPointer, count: Int, sampleCount: Int, sampleRate: Int, channels: Int, pts: CMTime, duration: CMTime) {
        samples += sampleCount
        appendTiming(pts: pts, duration: duration)
        content.append(Int64(sampleCount))
        content.append(Int64(sampleRate))
        content.append(Int64(channels))
        content.append(data, count: count)
    }

    var json: [String: Any] {
        var value: [String: Any] = [
            "hardware_accelerated": hardwareAccelerated,
            "outputs": outputs, "frames": frames, "audio_samples": samples, "width": width, "height": height,
            "first_frame_ms": firstFrame, "total_ms": total, "p50_step_ms": mediaLabPercentile(frameSteps ?? steps, fraction: 0.50), "p95_step_ms": mediaLabPercentile(frameSteps ?? steps, fraction: 0.95),
            "digest": content.text, "timing_digest": timing.text, "eof": eof
        ]
        if let error = error { value["error"] = error }
        return value
    }
}
