import TelegramRust

final class VideoExportTrack {
    struct Sample {
        let decodeTime: Int64
        let displayDelay: Int32
        let size: Int32
        let position: Int64
        let isKeyframe: Bool
    }

    private static let largestPart = 512

    let format: VideoExportTrackFormat
    private let id: UInt64
    private var waiting: [SIMD8<Int64>] = []

    init(format: VideoExportTrackFormat) {
        self.format = format
        id = telegram_movie_track(0, format.description, format.description.count * 8).object ?? 0
    }

    deinit { _ = loom_bridge_free(id) }

    func add(_ sample: Sample, duration: Int64) {
        waiting.append(SIMD8(sample.decodeTime, Int64(sample.displayDelay), Int64(sample.size), sample.position, sample.isKeyframe ? 1 : 0, duration, 0, 0))
        if waiting.count >= Self.largestPart { _ = send() }
    }

    fileprivate func send() -> UInt64 {
        var none: [UInt8] = []
        _ = telegram_movie_add(id, waiting, waiting.count * 64, &none, 0)
        waiting.removeAll(keepingCapacity: true)
        return id
    }
}

enum VideoExportBoxes {
    static func fileType() -> [UInt8] { telegram_movie_start(0, [], 0).bytes ?? [] }

    static func mediaPrefix(byteCount: Int64) -> [UInt8] { telegram_movie_media(UInt64(byteCount), [], 0).bytes ?? [] }

    static func freeSpace(size: Int) -> [UInt8] { telegram_movie_space(UInt64(size), [], 0).bytes ?? [] }

    static func movie(tracks: [VideoExportTrack]) -> [UInt8] {
        let ids = tracks.map { $0.send() }
        return telegram_movie_header(0, ids, ids.count * 8).bytes ?? []
    }
}
