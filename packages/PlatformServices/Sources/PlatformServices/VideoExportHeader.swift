struct VideoExportTrack {
    struct Sample {
        let decodeTime: Int64
        let displayDelay: Int32
        let size: Int32
        let position: Int64
        let isKeyframe: Bool
    }

    let format: VideoExportTrackFormat
    private(set) var samples: [Sample] = []
    private(set) var byteCount: Int64 = 0
    private(set) var endTime: Int64 = 0
    private var startDelay: Int32 = 0
    private var lastDuration: Int64 = 0

    init(format: VideoExportTrackFormat) {
        self.format = format
    }

    mutating func add(_ sample: Sample, duration: Int64) {
        let end = sample.decodeTime + Int64(sample.displayDelay) + duration
        startDelay = samples.isEmpty || sample.decodeTime <= 0 && sample.displayDelay < startDelay ? sample.displayDelay : startDelay
        endTime = samples.isEmpty ? end : max(endTime, end)
        lastDuration = duration
        byteCount += Int64(sample.size)
        samples.append(sample)
    }

    private var startTime: Int64 {
        (samples.first?.decodeTime ?? 0) + Int64(startDelay)
    }

    var duration: Int64 {
        endTime - startTime
    }

    /// Reordered pictures are decoded ahead of their time. FFmpeg ends a track with the sum of these durations, so they last at least as long as the track is shown.
    func duration(at index: Int) -> Int64 {
        guard index + 1 == samples.count else { return samples[index + 1].decodeTime - samples[index].decodeTime }
        return max(lastDuration, endTime - max(startTime, 0) - samples[index].decodeTime + samples[0].decodeTime)
    }

    var bitRate: Int64 {
        guard let first = samples.first, let last = samples.last else { return 0 }
        let decodeDuration = last.decodeTime - first.decodeTime + lastDuration
        return decodeDuration > 0 ? Int64(UInt32(truncatingIfNeeded: UInt64(byteCount) * 8 * UInt64(format.timescale) / UInt64(decodeDuration))) : 0
    }

    var edits: [(duration: Int64, mediaTime: Int64)] {
        guard let first = samples.first else { return [] }
        let startMilliseconds = milliseconds(startTime, roundedUp: false)
        let length = milliseconds(duration, roundedUp: true)
        guard startMilliseconds > 0 else { return [(length + startMilliseconds, max(-first.decodeTime, 0))] }
        return [(startMilliseconds, -1), (length, Int64(startDelay))]
    }

    var endMilliseconds: Int64 {
        milliseconds(endTime, roundedUp: true)
    }

    var chunks: [(position: Int64, sampleCount: Int)] {
        var chunks: [(position: Int64, sampleCount: Int)] = []
        var size = 0
        var end: Int64?
        for sample in samples {
            if sample.position == end, size + Int(sample.size) < 1 << 20 {
                chunks[chunks.count - 1].sampleCount += 1
                size += Int(sample.size)
            } else {
                chunks.append((sample.position, 1))
                size = Int(sample.size)
            }
            end = sample.position + Int64(sample.size)
        }
        return chunks
    }

    private func milliseconds(_ time: Int64, roundedUp: Bool) -> Int64 {
        let (whole, rest) = (time * 1000).quotientAndRemainder(dividingBy: Int64(format.timescale))
        if roundedUp { return rest > 0 ? whole + 1 : whole }
        return rest < 0 ? whole - 1 : whole
    }
}

struct VideoExportBoxes {
    private(set) var bytes: [UInt8] = []

    static func fileType() -> [UInt8] {
        var boxes = VideoExportBoxes()
        boxes.box("ftyp") {
            $0.text("isom")
            $0.number(0x200)
            $0.text("isomiso2avc1mp41")
        }
        return boxes.bytes
    }

    static func mediaPrefix(byteCount: Int64) -> [UInt8] {
        var boxes = VideoExportBoxes()
        if byteCount + 8 <= Int64(UInt32.max) {
            boxes.box("free") { _ in }
            boxes.number(byteCount + 8)
            boxes.text("mdat")
        } else {
            boxes.number(1)
            boxes.text("mdat")
            boxes.number(byteCount + 16, bytes: 8)
        }
        return boxes.bytes
    }

    static func freeSpace(size: Int) -> [UInt8] {
        var boxes = VideoExportBoxes()
        boxes.number(Int64(size))
        boxes.text("free")
        return boxes.bytes
    }

    static func movie(tracks: [VideoExportTrack]) -> [UInt8] {
        var boxes = VideoExportBoxes()
        boxes.box("moov") {
            $0.fullBox("mvhd") {
                $0.zeros(8)
                $0.number(1000)
                $0.number(tracks.map(\.endMilliseconds).max() ?? 0)
                $0.number(0x10000)
                $0.number(0x100, bytes: 2)
                $0.zeros(10)
                $0.matrix()
                $0.zeros(24)
                $0.number(Int64((tracks.lastIndex { !$0.samples.isEmpty } ?? 0) + 2))
            }
            for (index, track) in tracks.enumerated() where !track.samples.isEmpty {
                $0.track(track, id: Int64(index + 1))
            }
        }
        return boxes.bytes
    }

    private mutating func track(_ track: VideoExportTrack, id: Int64) {
        box("trak") {
            $0.fullBox("tkhd", flags: 3) {
                $0.zeros(8)
                $0.number(id)
                $0.zeros(4)
                $0.number(track.endMilliseconds)
                $0.zeros(10)
                switch track.format.media {
                case let .video(width, height):
                    $0.zeros(6)
                    $0.matrix()
                    $0.number(Int64(width) << 16)
                    $0.number(Int64(height) << 16)
                case .audio:
                    $0.number(1, bytes: 2)
                    $0.number(0x100, bytes: 2)
                    $0.zeros(2)
                    $0.matrix()
                    $0.zeros(8)
                }
            }
            $0.box("edts") {
                $0.table("elst", track.edits) {
                    $0.number($1.duration)
                    $0.number($1.mediaTime)
                    $0.number(0x10000)
                }
            }
            $0.box("mdia") {
                let wide = track.duration > Int64(Int32.max)
                $0.fullBox("mdhd", version: wide ? 1 : 0) {
                    $0.zeros(wide ? 16 : 8)
                    $0.number(Int64(track.format.timescale))
                    $0.number(track.duration, bytes: wide ? 8 : 4)
                    $0.number(0x55c4, bytes: 2)
                    $0.zeros(2)
                }
                $0.fullBox("hdlr") {
                    $0.zeros(4)
                    $0.text(track.format.isVideo ? "vide" : "soun")
                    $0.zeros(12)
                    $0.text(track.format.isVideo ? "VideoHandler\0" : "SoundHandler\0")
                }
                $0.box("minf") {
                    if track.format.isVideo {
                        $0.fullBox("vmhd", flags: 1) { $0.zeros(8) }
                    } else {
                        $0.fullBox("smhd") { $0.zeros(4) }
                    }
                    $0.box("dinf") {
                        $0.table("dref", [()]) { boxes, _ in
                            boxes.fullBox("url ", flags: 1) { _ in }
                        }
                    }
                    $0.sampleTables(track, id: id)
                }
            }
        }
    }

    private mutating func sampleTables(_ track: VideoExportTrack, id: Int64) {
        let samples = track.samples
        let chunks = track.chunks
        box("stbl") {
            $0.table("stsd", [()]) { boxes, _ in boxes.sampleDescription(track, id: id) }
            $0.runs("stts", samples.indices.lazy.map(track.duration(at:)))
            if track.format.isVideo, samples.contains(where: { !$0.isKeyframe }), samples.contains(where: \.isKeyframe) {
                $0.table("stss", samples.indices.lazy.filter { samples[$0].isKeyframe }) { $0.number(Int64($1 + 1)) }
            }
            if samples.contains(where: { $0.displayDelay != 0 }) {
                $0.runs("ctts", samples.lazy.map { Int64($0.displayDelay) })
            }
            let changes = chunks.indices.filter { $0 == 0 || chunks[$0].sampleCount != chunks[$0 - 1].sampleCount }
            $0.table("stsc", changes) {
                $0.number(Int64($1 + 1))
                $0.number(Int64(chunks[$1].sampleCount))
                $0.number(1)
            }
            $0.fullBox("stsz") {
                let size = samples[0].size
                let isUniform = samples.allSatisfy { $0.size == size }
                $0.number(isUniform ? Int64(size) : 0)
                $0.number(Int64(samples.count))
                if !isUniform {
                    for sample in samples { $0.number(Int64(sample.size)) }
                }
            }
            let isFar = chunks.last.map { $0.position > Int64(UInt32.max) } ?? false
            $0.table(isFar ? "co64" : "stco", chunks) { $0.number($1.position, bytes: isFar ? 8 : 4) }
            if !track.format.isVideo {
                $0.fullBox("sgpd", version: 1) {
                    $0.text("roll")
                    $0.number(2)
                    $0.number(1)
                    $0.number(-1, bytes: 2)
                }
                $0.fullBox("sbgp") {
                    $0.text("roll")
                    $0.number(1)
                    $0.number(Int64(samples.count))
                    $0.number(1)
                }
            }
        }
    }

    private mutating func sampleDescription(_ track: VideoExportTrack, id: Int64) {
        let configuration = track.format.configuration
        let averageRate = track.bitRate
        switch track.format.media {
        case let .video(width, height):
            box("avc1") {
                $0.zeros(6)
                $0.number(1, bytes: 2)
                $0.zeros(16)
                $0.number(Int64(width), bytes: 2)
                $0.number(Int64(height), bytes: 2)
                $0.number(0x480000)
                $0.number(0x480000)
                $0.zeros(4)
                $0.number(1, bytes: 2)
                $0.zeros(32)
                $0.number(24, bytes: 2)
                $0.number(-1, bytes: 2)
                $0.box("avcC") { $0.bytes += configuration }
                $0.bitRate(average: averageRate, maximum: averageRate)
            }
        case let .audio(channels, bitRate):
            let maximumRate = max(averageRate, Int64(bitRate))
            box("mp4a") {
                $0.zeros(6)
                $0.number(1, bytes: 2)
                $0.zeros(8)
                $0.number(Int64(channels), bytes: 2)
                $0.number(16, bytes: 2)
                $0.zeros(4)
                $0.number(Int64(track.format.timescale) << 16)
                $0.fullBox("esds") {
                    $0.descriptor(3) {
                        $0.number(id, bytes: 2)
                        $0.zeros(1)
                        $0.descriptor(4) {
                            $0.number(0x4015, bytes: 2)
                            $0.zeros(3)
                            $0.number(maximumRate)
                            $0.number(averageRate)
                            $0.descriptor(5) { $0.bytes += configuration }
                        }
                        $0.descriptor(6) { $0.number(2, bytes: 1) }
                    }
                }
                $0.bitRate(average: averageRate, maximum: maximumRate)
            }
        }
    }

    private mutating func bitRate(average: Int64, maximum: Int64) {
        guard maximum > 0 else { return }
        box("btrt") {
            $0.zeros(4)
            $0.number(maximum)
            $0.number(average)
        }
    }

    private mutating func runs(_ type: String, _ values: some Sequence<Int64>) {
        fullBox(type) {
            let start = $0.bytes.count
            var (runs, count, last) = (0, 0, Int64?.none)
            $0.zeros(4)
            for value in values {
                if value != last {
                    $0.zeros(4)
                    $0.number(value)
                    (runs, count, last) = (runs + 1, 0, value)
                }
                count += 1
                $0.fill(from: $0.bytes.count - 8, with: count)
            }
            $0.fill(from: start, with: runs)
        }
    }

    private mutating func table<Entries: Collection>(_ type: String, _ entries: Entries, _ write: (inout VideoExportBoxes, Entries.Element) -> Void) {
        fullBox(type) {
            $0.number(Int64(entries.count))
            for entry in entries { write(&$0, entry) }
        }
    }

    private mutating func fullBox(_ type: String, version: Int64 = 0, flags: Int64 = 0, _ content: (inout VideoExportBoxes) -> Void) {
        box(type) {
            $0.number(version << 24 | flags)
            content(&$0)
        }
    }

    private mutating func box(_ type: String, _ content: (inout VideoExportBoxes) -> Void) {
        let start = bytes.count
        zeros(4)
        text(type)
        content(&self)
        fill(from: start, with: bytes.count - start)
    }

    private mutating func descriptor(_ tag: Int64, _ content: (inout VideoExportBoxes) -> Void) {
        number(tag, bytes: 1)
        let start = bytes.count
        zeros(4)
        content(&self)
        fill(from: start, with: bytes.count - start - 4) { UInt8(truncatingIfNeeded: $0 >> ($1 / 8 * 7)) & 0x7f | ($1 > 0 ? 0x80 : 0) }
    }

    private mutating func fill(from start: Int, with size: Int, _ byte: (Int, Int) -> UInt8 = { UInt8(truncatingIfNeeded: $0 >> $1) }) {
        for index in 0 ..< 4 { bytes[start + index] = byte(size, 24 - index * 8) }
    }

    private mutating func number(_ value: Int64, bytes count: Int = 4) {
        for index in (0 ..< count).reversed() { bytes.append(UInt8(truncatingIfNeeded: value >> (index * 8))) }
    }

    private mutating func text(_ text: String) {
        bytes += Array(text.utf8)
    }

    private mutating func zeros(_ count: Int) {
        bytes += [UInt8](repeating: 0, count: count)
    }

    private mutating func matrix() {
        for value: Int64 in [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000] { number(value) }
    }
}
