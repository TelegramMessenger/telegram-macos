import Foundation

public enum HLSFragmentTiming {
    public struct Track: Equatable {
        public var start: Double
        public var duration: Double

        public init(start: Double, duration: Double) {
            self.start = start
            self.duration = duration
        }
    }

    public struct Info: Equatable {
        public var audio: Track?
        public var video: Track?
        public var videoCodecName: String?

        public init(audio: Track?, video: Track?, videoCodecName: String?) {
            self.audio = audio
            self.video = video
            self.videoCodecName = videoCodecName
        }
    }

    private enum Tag {
        static let moov: UInt32 = 0x6d6f6f76
        static let moof: UInt32 = 0x6d6f6f66
        static let trak: UInt32 = 0x7472616b
        static let mvex: UInt32 = 0x6d766578
        static let trex: UInt32 = 0x74726578
        static let traf: UInt32 = 0x74726166
        static let tkhd: UInt32 = 0x746b6864
        static let mdia: UInt32 = 0x6d646961
        static let mdhd: UInt32 = 0x6d646864
        static let hdlr: UInt32 = 0x68646c72
        static let minf: UInt32 = 0x6d696e66
        static let stbl: UInt32 = 0x7374626c
        static let stsd: UInt32 = 0x73747364
        static let edts: UInt32 = 0x65647473
        static let elst: UInt32 = 0x656c7374
        static let esds: UInt32 = 0x65736473
        static let tfhd: UInt32 = 0x74666864
        static let tfdt: UInt32 = 0x74666474
        static let trun: UInt32 = 0x7472756e
        static let vide: UInt32 = 0x76696465
        static let soun: UInt32 = 0x736f756e
        static let mp4a: UInt32 = 0x6d703461
        static let avc1: UInt32 = 0x61766331
        static let avc3: UInt32 = 0x61766333
        static let hvc1: UInt32 = 0x68766331
        static let hev1: UInt32 = 0x68657631
        static let av01: UInt32 = 0x61763031
        static let vp09: UInt32 = 0x76703039
        static let vp08: UInt32 = 0x76703038
    }

    private struct TrackHeader {
        var trackId: UInt32 = 0
        var timescale: UInt32 = 0
        var handler: UInt32 = 0
        var sampleEntry: UInt32?
        var editMediaTime: Int64 = 0
        var plainAACSampleRate: Int?
    }

    private struct Fragment {
        var trackId: UInt32
        var firstPresentationTime: Int64?
        var decodeEnd: Int64
        var sampleCount = 0
    }

    private struct DefaultDurations {
        private var count = 0
        private var id0: UInt32 = 0, dur0: UInt32 = 0
        private var id1: UInt32 = 0, dur1: UInt32 = 0
        private var extra: [UInt32: UInt32]?

        mutating func set(_ duration: UInt32, for trackId: UInt32) {
            if count > 0 && id0 == trackId { dur0 = duration; return }
            if count > 1 && id1 == trackId { dur1 = duration; return }
            if count == 0 {
                id0 = trackId; dur0 = duration; count = 1
            } else if count == 1 {
                id1 = trackId; dur1 = duration; count = 2
            } else {
                if extra == nil { extra = [:] }
                extra![trackId] = duration
            }
        }

        func duration(for trackId: UInt32) -> UInt32? {
            if count > 0 && id0 == trackId { return dur0 }
            if count > 1 && id1 == trackId { return dur1 }
            return extra?[trackId]
        }
    }

    private struct FragmentMap {
        private var count = 0
        private var f0: Fragment?
        private var f1: Fragment?
        private var extra: [UInt32: Fragment]?

        mutating func insert(_ fragment: Fragment) -> Bool {
            let id = fragment.trackId
            if count > 0 && f0!.trackId == id { return false }
            if count > 1 && f1!.trackId == id { return false }
            if count == 0 {
                f0 = fragment; count = 1; return true
            }
            if count == 1 {
                f1 = fragment; count = 2; return true
            }
            if extra == nil { extra = [:] }
            guard extra![id] == nil else { return false }
            extra![id] = fragment
            return true
        }

        func fragment(for trackId: UInt32) -> Fragment? {
            if count > 0 && f0!.trackId == trackId { return f0 }
            if count > 1 && f1!.trackId == trackId { return f1 }
            return extra?[trackId]
        }
    }

    static let maximumSampleCount = 1 << 16

    public static func parse(_ data: Data) -> Info? {
        return BoxReader(bytes: data).parsePart()
    }

    private struct BoxReader {
        let bytes: Data
        let base: Int
        let count: Int

        init(bytes: Data) {
            self.bytes = bytes
            self.base = bytes.startIndex
            self.count = bytes.count
        }

        @inline(__always)
        func u8(_ offset: Int, in range: Range<Int>) -> UInt8? {
            guard offset >= range.lowerBound, offset < range.upperBound else {
                return nil
            }
            return bytes[base &+ offset]
        }

        @inline(__always)
        func u32(_ offset: Int, in range: Range<Int>) -> UInt32? {
            guard offset >= range.lowerBound, range.upperBound &- offset >= 4 else {
                return nil
            }
            let index = base &+ offset
            return (UInt32(bytes[index]) &<< 24)
                | (UInt32(bytes[index &+ 1]) &<< 16)
                | (UInt32(bytes[index &+ 2]) &<< 8)
                | UInt32(bytes[index &+ 3])
        }

        @inline(__always)
        func u64(_ offset: Int, in range: Range<Int>) -> UInt64? {
            guard offset >= range.lowerBound, range.upperBound &- offset >= 8 else {
                return nil
            }
            let index = base &+ offset
            let high = (UInt32(bytes[index]) &<< 24)
                | (UInt32(bytes[index &+ 1]) &<< 16)
                | (UInt32(bytes[index &+ 2]) &<< 8)
                | UInt32(bytes[index &+ 3])
            let low = (UInt32(bytes[index &+ 4]) &<< 24)
                | (UInt32(bytes[index &+ 5]) &<< 16)
                | (UInt32(bytes[index &+ 6]) &<< 8)
                | UInt32(bytes[index &+ 7])
            return (UInt64(high) &<< 32) | UInt64(low)
        }

        @inline(__always)
        private func readBox(at position: Int, limit: Int) -> (type: UInt32, body: Range<Int>, next: Int)? {
            let index = base &+ position
            let rawSize = (UInt32(bytes[index]) &<< 24)
                | (UInt32(bytes[index &+ 1]) &<< 16)
                | (UInt32(bytes[index &+ 2]) &<< 8)
                | UInt32(bytes[index &+ 3])
            let type = (UInt32(bytes[index &+ 4]) &<< 24)
                | (UInt32(bytes[index &+ 5]) &<< 16)
                | (UInt32(bytes[index &+ 6]) &<< 8)
                | UInt32(bytes[index &+ 7])
            let size: Int
            let header: Int
            if rawSize == 1 {
                guard limit &- position >= 16 else { return nil }
                let hi = (UInt32(bytes[index &+ 8]) &<< 24)
                    | (UInt32(bytes[index &+ 9]) &<< 16)
                    | (UInt32(bytes[index &+ 10]) &<< 8)
                    | UInt32(bytes[index &+ 11])
                let lo = (UInt32(bytes[index &+ 12]) &<< 24)
                    | (UInt32(bytes[index &+ 13]) &<< 16)
                    | (UInt32(bytes[index &+ 14]) &<< 8)
                    | UInt32(bytes[index &+ 15])
                let large = (UInt64(hi) &<< 32) | UInt64(lo)
                guard large <= UInt64(Int.max) else { return nil }
                size = Int(large)
                header = 16
            } else if rawSize == 0 {
                size = limit &- position
                header = 8
            } else {
                size = Int(rawSize)
                header = 8
            }
            guard size >= header, size <= limit &- position else {
                return nil
            }
            return (type, (position &+ header) ..< (position &+ size), position &+ size)
        }

        func validateBoxes(in range: Range<Int>) -> Bool {
            var position = range.lowerBound
            let limit = range.upperBound
            while position &+ 8 <= limit {
                guard let box = readBox(at: position, limit: limit) else { return false }
                position = box.next
            }
            return true
        }

        func child(_ target: UInt32, in range: Range<Int>) -> Range<Int>? {
            var position = range.lowerBound
            let limit = range.upperBound
            var found: Range<Int>?
            while position &+ 8 <= limit {
                guard let box = readBox(at: position, limit: limit) else { return nil }
                if found == nil && box.type == target {
                    found = box.body
                }
                position = box.next
            }
            return found
        }

        func firstChild(in range: Range<Int>) -> Range<Int>? {
            var position = range.lowerBound
            let limit = range.upperBound
            var found: Range<Int>?
            while position &+ 8 <= limit {
                guard let box = readBox(at: position, limit: limit) else { return nil }
                if found == nil {
                    found = box.body
                }
                position = box.next
            }
            return found
        }

        func parsePart() -> Info? {
            var position = 0
            var moov: Range<Int>?
            var moof: Range<Int>?
            var moofCount = 0
            while position &+ 8 <= count {
                guard let box = readBox(at: position, limit: count) else { return nil }
                if box.type == Tag.moov && moov == nil {
                    moov = box.body
                } else if box.type == Tag.moof {
                    moofCount &+= 1
                    if moofCount == 1 { moof = box.body }
                }
                position = box.next
            }
            guard let moov, let moof, moofCount == 1 else {
                return nil
            }
            guard validateBoxes(in: moov), validateBoxes(in: moof) else {
                return nil
            }

            var videoTrack: TrackHeader?
            var audioTrack: TrackHeader?
            var defaultDurations = DefaultDurations()
            position = moov.lowerBound
            while position &+ 8 <= moov.upperBound {
                guard let box = readBox(at: position, limit: moov.upperBound) else { return nil }
                if box.type == Tag.trak {
                    guard let track = parseTrack(box.body) else { return nil }
                    if track.handler == Tag.vide && videoTrack == nil {
                        videoTrack = track
                    } else if track.handler == Tag.soun && audioTrack == nil {
                        audioTrack = track
                    }
                } else if box.type == Tag.mvex, validateBoxes(in: box.body) {
                    var mvexPos = box.body.lowerBound
                    while mvexPos &+ 8 <= box.body.upperBound {
                        guard let child = readBox(at: mvexPos, limit: box.body.upperBound) else { return nil }
                        if child.type == Tag.trex {
                            guard let trackId = u32(child.body.lowerBound &+ 4, in: child.body),
                                  let duration = u32(child.body.lowerBound &+ 12, in: child.body) else {
                                return nil
                            }
                            defaultDurations.set(duration, for: trackId)
                        }
                        mvexPos = child.next
                    }
                }
                position = box.next
            }

            var fragments = FragmentMap()
            position = moof.lowerBound
            while position &+ 8 <= moof.upperBound {
                guard let box = readBox(at: position, limit: moof.upperBound) else { return nil }
                if box.type == Tag.traf {
                    guard let fragment = parseTrackFragment(box.body, defaultDurations: defaultDurations),
                          fragments.insert(fragment) else {
                        return nil
                    }
                }
                position = box.next
            }

            var info = Info(audio: nil, video: nil, videoCodecName: nil)
            if let track = videoTrack {
                guard let codecName = track.sampleEntry.flatMap(HLSFragmentTiming.codecName) else {
                    return nil
                }
                info.videoCodecName = codecName
                if let fragment = fragments.fragment(for: track.trackId), fragment.firstPresentationTime != nil {
                    guard let timing = HLSFragmentTiming.timing(track: track, fragment: fragment) else {
                        return nil
                    }
                    info.video = timing
                }
            }
            if let track = audioTrack {
                var timedTrack = track
                if track.editMediaTime != 0 {
                    guard let sampleRate = track.plainAACSampleRate, sampleRate == Int(track.timescale) else {
                        return nil
                    }
                    timedTrack.editMediaTime = 0
                }
                if let fragment = fragments.fragment(for: track.trackId), fragment.firstPresentationTime != nil {
                    guard let timing = HLSFragmentTiming.timing(track: timedTrack, fragment: fragment) else {
                        return nil
                    }
                    info.audio = timing
                }
            }
            if info.audio == nil && info.video == nil {
                return nil
            }
            if (info.audio?.start ?? 0.0) < 0.0 || (info.video?.start ?? 0.0) < 0.0 {
                return nil
            }
            return info
        }

        func parseTrack(_ trak: Range<Int>) -> TrackHeader? {
            var tkhd: Range<Int>?
            var mdia: Range<Int>?
            var edts: Range<Int>?
            var pos = trak.lowerBound
            while pos &+ 8 <= trak.upperBound {
                guard let box = readBox(at: pos, limit: trak.upperBound) else { return nil }
                if box.type == Tag.tkhd && tkhd == nil { tkhd = box.body }
                else if box.type == Tag.mdia && mdia == nil { mdia = box.body }
                else if box.type == Tag.edts && edts == nil { edts = box.body }
                pos = box.next
            }
            guard let tkhd, let version = u8(tkhd.lowerBound, in: tkhd),
                  let trackId = u32(tkhd.lowerBound &+ (version == 1 ? 20 : 12), in: tkhd),
                  let mdia else {
                return nil
            }
            var mdhd: Range<Int>?
            var hdlr: Range<Int>?
            var minf: Range<Int>?
            pos = mdia.lowerBound
            while pos &+ 8 <= mdia.upperBound {
                guard let box = readBox(at: pos, limit: mdia.upperBound) else { return nil }
                if box.type == Tag.mdhd && mdhd == nil { mdhd = box.body }
                else if box.type == Tag.hdlr && hdlr == nil { hdlr = box.body }
                else if box.type == Tag.minf && minf == nil { minf = box.body }
                pos = box.next
            }
            guard let mdhd, let mdhdVersion = u8(mdhd.lowerBound, in: mdhd),
                  let timescale = u32(mdhd.lowerBound &+ (mdhdVersion == 1 ? 20 : 12), in: mdhd), timescale > 0,
                  let hdlr, let handler = u32(hdlr.lowerBound &+ 8, in: hdlr) else {
                return nil
            }
            var track = TrackHeader(trackId: trackId, timescale: timescale, handler: handler)
            if let minf, let stbl = child(Tag.stbl, in: minf), let stsd = child(Tag.stsd, in: stbl),
               let entryCount = u32(stsd.lowerBound &+ 4, in: stsd), entryCount > 0 {
                track.sampleEntry = u32(stsd.lowerBound &+ 12, in: stsd)
                if handler == Tag.soun, track.sampleEntry == Tag.mp4a,
                   stsd.lowerBound &+ 8 <= stsd.upperBound,
                   let entry = firstChild(in: (stsd.lowerBound &+ 8) ..< stsd.upperBound) {
                    track.plainAACSampleRate = plainAACSampleRate(entry: entry)
                }
            }
            if let edts, let elst = child(Tag.elst, in: edts) {
                guard let elstVersion = u8(elst.lowerBound, in: elst),
                      let entryCount = u32(elst.lowerBound &+ 4, in: elst), entryCount == 1 else {
                    return nil
                }
                let entry = elst.lowerBound &+ 8
                let segmentDuration: UInt64?
                let mediaTime: Int64?
                let rateOffset: Int
                if elstVersion == 1 {
                    segmentDuration = u64(entry, in: elst)
                    mediaTime = u64(entry &+ 8, in: elst).map { Int64(bitPattern: $0) }
                    rateOffset = entry &+ 16
                } else {
                    segmentDuration = u32(entry, in: elst).map(UInt64.init)
                    mediaTime = u32(entry &+ 4, in: elst).map { Int64(Int32(bitPattern: $0)) }
                    rateOffset = entry &+ 8
                }
                guard segmentDuration == 0, let mediaTime, mediaTime >= 0, u32(rateOffset, in: elst) == 0x00010000 else {
                    return nil
                }
                track.editMediaTime = mediaTime
            }
            return track
        }

        func plainAACSampleRate(entry: Range<Int>) -> Int? {
            guard entry.lowerBound &+ 28 <= entry.upperBound,
                  u8(entry.lowerBound &+ 8, in: entry) == 0,
                  u8(entry.lowerBound &+ 9, in: entry) == 0,
                  let esds = child(Tag.esds, in: (entry.lowerBound &+ 28) ..< entry.upperBound),
                  esds.lowerBound &+ 4 <= esds.upperBound else {
                return nil
            }
            guard let es = descriptor(tag: 0x03, in: (esds.lowerBound &+ 4) ..< esds.upperBound),
                  let esFlags = u8(es.lowerBound &+ 2, in: es) else {
                return nil
            }
            var position = es.lowerBound &+ 3
            if esFlags & 0x80 != 0 { position &+= 2 }
            if esFlags & 0x40 != 0 {
                guard let length = u8(position, in: es) else { return nil }
                position &+= 1 &+ Int(length)
            }
            if esFlags & 0x20 != 0 { position &+= 2 }
            guard position <= es.upperBound,
                  let decoderConfig = descriptor(tag: 0x04, in: position ..< es.upperBound),
                  decoderConfig.lowerBound &+ 13 <= decoderConfig.upperBound,
                  u8(decoderConfig.lowerBound, in: decoderConfig) == 0x40,
                  let config = descriptor(tag: 0x05, in: (decoderConfig.lowerBound &+ 13) ..< decoderConfig.upperBound) else {
                return nil
            }
            var bits = BitReader(bytes: bytes, range: config)
            guard bits.read(5) == 2,
                  let frequencyIndex = bits.read(4), frequencyIndex < HLSFragmentTiming.aacSampleRates.count,
                  let channels = bits.read(4), channels >= 1 && channels <= 7,
                  bits.read(1) != nil, bits.read(1) == 0, bits.read(1) == 0 else {
                return nil
            }
            if bits.remaining > 0 {
                guard bits.read(11) == 0x2b7, bits.read(5) == 5, bits.read(1) == 0, bits.isRestZero else {
                    return nil
                }
            }
            return HLSFragmentTiming.aacSampleRates[frequencyIndex]
        }

        func descriptor(tag: UInt8, in range: Range<Int>) -> Range<Int>? {
            guard range.lowerBound < range.upperBound, u8(range.lowerBound, in: range) == tag else {
                return nil
            }
            var position = range.lowerBound &+ 1
            var size = 0
            for index in 0 ..< 4 {
                guard position < range.upperBound, let byte = u8(position, in: range) else {
                    return nil
                }
                position &+= 1
                size = (size &<< 7) | Int(byte & 0x7f)
                if byte & 0x80 == 0 {
                    break
                }
                if index == 3 {
                    return nil
                }
            }
            guard size <= range.upperBound &- position else {
                return nil
            }
            return position ..< (position &+ size)
        }

        func parseTrackFragment(_ traf: Range<Int>, defaultDurations: DefaultDurations) -> Fragment? {
            var tfhd: Range<Int>?
            var tfdt: Range<Int>?
            var firstTrun: Range<Int>?
            var trunCount = 0
            var pos = traf.lowerBound
            while pos &+ 8 <= traf.upperBound {
                guard let box = readBox(at: pos, limit: traf.upperBound) else { return nil }
                if box.type == Tag.tfhd && tfhd == nil { tfhd = box.body }
                else if box.type == Tag.tfdt && tfdt == nil { tfdt = box.body }
                else if box.type == Tag.trun {
                    if trunCount == 0 { firstTrun = box.body }
                    trunCount &+= 1
                }
                pos = box.next
            }
            guard let tfhd, let tfhdHeader = u32(tfhd.lowerBound, in: tfhd),
                  let trackId = u32(tfhd.lowerBound &+ 4, in: tfhd) else {
                return nil
            }
            let tfhdFlags = tfhdHeader & 0x00ffffff
            var offset = tfhd.lowerBound &+ 8
            if tfhdFlags & 0x1 != 0 { offset &+= 8 }
            if tfhdFlags & 0x2 != 0 { offset &+= 4 }
            var defaultDuration = defaultDurations.duration(for: trackId)
            if tfhdFlags & 0x8 != 0 {
                guard let duration = u32(offset, in: tfhd) else { return nil }
                defaultDuration = duration
            }
            guard let tfdt, let tfdtVersion = u8(tfdt.lowerBound, in: tfdt) else {
                return nil
            }
            let baseDecodeTime: Int64
            if tfdtVersion == 1 {
                guard let value = u64(tfdt.lowerBound &+ 4, in: tfdt), value <= UInt64(Int64.max) else {
                    return nil
                }
                baseDecodeTime = Int64(value)
            } else {
                guard let value = u32(tfdt.lowerBound &+ 4, in: tfdt) else {
                    return nil
                }
                baseDecodeTime = Int64(value)
            }
            var fragment = Fragment(trackId: trackId, decodeEnd: baseDecodeTime)
            if trunCount == 0 {
                return fragment
            }
            if trunCount == 1 {
                guard parseTrackRun(firstTrun!, defaultDuration: defaultDuration, into: &fragment) else {
                    return nil
                }
                return fragment
            }
            pos = traf.lowerBound
            while pos &+ 8 <= traf.upperBound {
                guard let box = readBox(at: pos, limit: traf.upperBound) else { return nil }
                if box.type == Tag.trun {
                    guard parseTrackRun(box.body, defaultDuration: defaultDuration, into: &fragment) else {
                        return nil
                    }
                }
                pos = box.next
            }
            return fragment
        }

        private func parseTrackRun(_ trun: Range<Int>, defaultDuration: UInt32?, into fragment: inout Fragment) -> Bool {
            guard let header = u32(trun.lowerBound, in: trun),
                  let rawSampleCount = u32(trun.lowerBound &+ 4, in: trun) else {
                return false
            }
            let sampleCount = Int(rawSampleCount)
            guard sampleCount <= HLSFragmentTiming.maximumSampleCount &- fragment.sampleCount else {
                return false
            }
            let flags = header & 0x00ffffff
            var position = trun.lowerBound &+ 8
            if flags & 0x1 != 0 { position &+= 4 }
            if flags & 0x4 != 0 { position &+= 4 }
            let hasDuration = (flags & 0x100) != 0
            let hasSize = (flags & 0x200) != 0
            let hasFlags = (flags & 0x400) != 0
            let hasOffset = (flags & 0x800) != 0
            let bytesPerSample = (hasDuration ? 4 : 0) &+ (hasSize ? 4 : 0) &+ (hasFlags ? 4 : 0) &+ (hasOffset ? 4 : 0)
            guard position <= trun.upperBound else { return false }
            let available = trun.upperBound &- position
            let sampleBytes = sampleCount &* bytesPerSample
            guard bytesPerSample == 0 || sampleCount <= available / bytesPerSample else {
                return false
            }
            fragment.sampleCount &+= sampleCount
            if sampleCount == 0 {
                return true
            }
            if !hasDuration && !hasOffset {
                guard let duration = defaultDuration else { return false }
                if fragment.firstPresentationTime == nil {
                    fragment.firstPresentationTime = fragment.decodeEnd
                }
                let (decodeEnd, overflow) = fragment.decodeEnd.addingReportingOverflow(Int64(sampleCount) &* Int64(duration))
                guard !overflow else { return false }
                fragment.decodeEnd = decodeEnd
                return true
            }
            let offsetDelta = (hasDuration ? 4 : 0) &+ (hasSize ? 4 : 0) &+ (hasFlags ? 4 : 0)
            if !hasDuration {
                guard let duration = defaultDuration else { return false }
                let firstIdx = base &+ position &+ offsetDelta
                let firstRaw = (UInt32(bytes[firstIdx]) &<< 24)
                    | (UInt32(bytes[firstIdx &+ 1]) &<< 16)
                    | (UInt32(bytes[firstIdx &+ 2]) &<< 8)
                    | UInt32(bytes[firstIdx &+ 3])
                guard Int32(bitPattern: firstRaw) >= 0 else { return false }
                if fragment.firstPresentationTime == nil {
                    let (presentationTime, overflow) = fragment.decodeEnd.addingReportingOverflow(Int64(firstRaw))
                    guard !overflow else { return false }
                    fragment.firstPresentationTime = presentationTime
                }
                if sampleCount > 1 {
                    let raw = [UInt8](bytes[(base &+ position) ..< (base &+ position &+ sampleBytes)])
                    var signOr: UInt8 = 0
                    var cursor = offsetDelta &+ bytesPerSample
                    let limit = sampleBytes
                    while cursor < limit {
                        signOr |= raw[cursor]
                        cursor &+= bytesPerSample
                    }
                    guard (signOr & 0x80) == 0 else { return false }
                }
                let (decodeEnd, overflow) = fragment.decodeEnd.addingReportingOverflow(Int64(sampleCount) &* Int64(duration))
                guard !overflow else { return false }
                fragment.decodeEnd = decodeEnd
                return true
            }
            let raw = [UInt8](bytes[(base &+ position) ..< (base &+ position &+ sampleBytes)])
            if hasOffset {
                let firstRaw = (UInt32(raw[offsetDelta]) &<< 24)
                    | (UInt32(raw[offsetDelta &+ 1]) &<< 16)
                    | (UInt32(raw[offsetDelta &+ 2]) &<< 8)
                    | UInt32(raw[offsetDelta &+ 3])
                guard Int32(bitPattern: firstRaw) >= 0 else { return false }
                if fragment.firstPresentationTime == nil {
                    let (presentationTime, overflow) = fragment.decodeEnd.addingReportingOverflow(Int64(firstRaw))
                    guard !overflow else { return false }
                    fragment.firstPresentationTime = presentationTime
                }
                var totalDuration: Int64 = 0
                var signOr: UInt8 = 0
                var cursor = 0
                while cursor < sampleBytes {
                    let d = (UInt32(raw[cursor]) &<< 24)
                        | (UInt32(raw[cursor &+ 1]) &<< 16)
                        | (UInt32(raw[cursor &+ 2]) &<< 8)
                        | UInt32(raw[cursor &+ 3])
                    totalDuration &+= Int64(d)
                    signOr |= raw[cursor &+ offsetDelta]
                    cursor &+= bytesPerSample
                }
                guard (signOr & 0x80) == 0 else { return false }
                let (decodeEnd, overflow) = fragment.decodeEnd.addingReportingOverflow(totalDuration)
                guard !overflow else { return false }
                fragment.decodeEnd = decodeEnd
                return true
            }
            if fragment.firstPresentationTime == nil {
                fragment.firstPresentationTime = fragment.decodeEnd
            }
            var totalDuration: Int64 = 0
            var cursor = 0
            while cursor < sampleBytes {
                let d = (UInt32(raw[cursor]) &<< 24)
                    | (UInt32(raw[cursor &+ 1]) &<< 16)
                    | (UInt32(raw[cursor &+ 2]) &<< 8)
                    | UInt32(raw[cursor &+ 3])
                totalDuration &+= Int64(d)
                cursor &+= bytesPerSample
            }
            let (decodeEnd, overflow) = fragment.decodeEnd.addingReportingOverflow(totalDuration)
            guard !overflow else { return false }
            fragment.decodeEnd = decodeEnd
            return true
        }
    }

    private static func timing(track: TrackHeader, fragment: Fragment) -> Track? {
        guard let firstPresentationTime = fragment.firstPresentationTime else {
            return nil
        }
        let (start, startOverflow) = firstPresentationTime.subtractingReportingOverflow(track.editMediaTime)
        let (duration, durationOverflow) = fragment.decodeEnd.subtractingReportingOverflow(start)
        guard !startOverflow, !durationOverflow else {
            return nil
        }
        let timescale = Double(track.timescale)
        return Track(start: Double(start) / timescale, duration: Double(max(0, duration)) / timescale)
    }

    static let aacSampleRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    private struct BitReader {
        let bytes: Data
        let range: Range<Int>
        private var bitPosition = 0

        init(bytes: Data, range: Range<Int>) {
            self.bytes = bytes
            self.range = (bytes.startIndex &+ range.lowerBound) ..< (bytes.startIndex &+ range.upperBound)
        }

        var remaining: Int {
            return range.count &* 8 &- bitPosition
        }

        var isRestZero: Bool {
            var copy = self
            while copy.remaining > 0 {
                if copy.read(1) != 0 {
                    return false
                }
            }
            return true
        }

        mutating func read(_ count: Int) -> Int? {
            guard count <= remaining else {
                return nil
            }
            var value = 0
            for _ in 0 ..< count {
                let byte = bytes[range.lowerBound &+ (bitPosition &>> 3)]
                value = (value &<< 1) | Int((byte &>> UInt8(7 &- (bitPosition & 7))) & 1)
                bitPosition &+= 1
            }
            return value
        }
    }

    private static func codecName(sampleEntry: UInt32) -> String? {
        switch sampleEntry {
        case Tag.avc1, Tag.avc3:
            return "h264"
        case Tag.hvc1, Tag.hev1:
            return "hevc"
        case Tag.av01:
            return "av1"
        case Tag.vp09:
            return "vp9"
        case Tag.vp08:
            return "vp8"
        default:
            return nil
        }
    }
}
