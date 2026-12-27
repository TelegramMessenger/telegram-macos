import Foundation
import MediaDecodeValidation
import MediaDecodeXPC
import TelegramRust

extension MediaPlaneBuffer {
    func thumbnail(_ info: MediaDecodeInfo, maximum: CGSize) -> MediaDecodeAnswer? {
        guard let matrix = info.displayMatrix else { return nil }
        let shown = [info.sampleAspectRatio, matrix.a, matrix.b, matrix.c, matrix.d, Double(maximum.width), Double(maximum.height)]
        let request = [Int64(format.rawValue), Int64(width), Int64(height), color.matrix, color.primaries, color.transfer, Int64(info.width), Int64(info.height)]
            + shown.map { Int64(bitPattern: $0.bitPattern) }
        guard let job = telegram_video_thumbnail_open(0, request, request.count * 8).object else { return nil }
        defer { _ = loom_bridge_free(job) }
        guard let made = telegram_video_thumbnail_make(job, bytes, bytes.count).bytes, made.count >= 32 else { return nil }
        let sides = (0 ..< 4).map { word in made[word * 8 ..< word * 8 + 8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
        let source = CGSize(width: Double(bitPattern: sides[2]), height: Double(bitPattern: sides[3]))
        return .picture(MediaPlaneBuffer(format: .bgra, width: Int(sides[0]), height: Int(sides[1]), bytes: Array(made.dropFirst(32))), sourceSize: source)
    }
}
