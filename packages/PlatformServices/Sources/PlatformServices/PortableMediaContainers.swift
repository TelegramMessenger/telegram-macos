import Foundation

enum MediaBytes {
    static func u16BE(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) << 8 | UInt16(b[o + 1])
    }

    static func u16LE(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | UInt16(b[o + 1]) << 8
    }

    static func u24BE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 16 | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2])
    }

    static func u32BE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }

    static func u32LE(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    static func u64BE(_ b: [UInt8], _ o: Int) -> UInt64 {
        UInt64(u32BE(b, o)) << 32 | UInt64(u32BE(b, o + 4))
    }

    static func u64LE(_ b: [UInt8], _ o: Int) -> UInt64 {
        UInt64(u32LE(b, o)) | UInt64(u32LE(b, o + 4)) << 32
    }

    static func fourCC(_ b: [UInt8], _ o: Int) -> UInt32 {
        u32BE(b, o)
    }

    static func synchsafe32(_ b: [UInt8], _ o: Int) -> Int? {
        guard o + 4 <= b.count else { return nil }
        let b0 = b[o], b1 = b[o + 1], b2 = b[o + 2], b3 = b[o + 3]
        guard (b0 | b1 | b2 | b3) & 0x80 == 0 else { return nil }
        return Int(b0) << 21 | Int(b1) << 14 | Int(b2) << 7 | Int(b3)
    }

    static func decodeLatin1(_ slice: ArraySlice<UInt8>) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(slice.count)
        for byte in slice {
            scalars.append(Unicode.Scalar(byte))
        }
        return String(scalars)
    }

    static func decodeUTF16(_ slice: ArraySlice<UInt8>, bigEndian: Bool) -> String {
        let start = slice.startIndex
        let pairs = slice.count / 2
        var units: [UInt16] = []
        units.reserveCapacity(pairs)
        for i in 0 ..< pairs {
            let p = start + i * 2
            let unit = bigEndian
                ? (UInt16(slice[p]) << 8 | UInt16(slice[p + 1]))
                : (UInt16(slice[p]) | UInt16(slice[p + 1]) << 8)
            if unit == 0 { break }
            units.append(unit)
        }
        return String(decoding: units, as: UTF16.self)
    }

    static func trimTrailingNuls(_ slice: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var end = slice.endIndex
        while end > slice.startIndex && slice[end - 1] == 0 {
            end -= 1
        }
        return slice[slice.startIndex ..< end]
    }

    static func parseVorbisComments(_ bytes: [UInt8], offset: Int, wantArtwork: Bool) -> (title: String, performer: String, artwork: Data?) {
        guard offset + 8 <= bytes.count else { return ("", "", nil) }
        let vendorLen = Int(u32LE(bytes, offset))
        guard vendorLen >= 0, offset + 4 + vendorLen + 4 <= bytes.count else { return ("", "", nil) }
        var pos = offset + 4 + vendorLen
        let count = min(Int(u32LE(bytes, pos)), 4096)
        pos += 4
        var title = ""
        var performer = ""
        var fallback = ""
        var artwork: Data?
        var artworkIsFront = false
        for _ in 0 ..< count {
            guard pos + 4 <= bytes.count else { break }
            let len = Int(u32LE(bytes, pos))
            pos += 4
            guard len >= 0, pos + len <= bytes.count else { break }
            let slice = bytes[pos ..< pos + len]
            pos += len
            guard let eq = slice.firstIndex(of: 0x3D) else { continue }
            let key = String(decoding: slice[slice.startIndex ..< eq], as: UTF8.self).uppercased()
            let valStart = slice.index(after: eq)
            switch key {
            case "TITLE":
                if title.isEmpty {
                    title = String(decoding: trimTrailingNuls(slice[valStart...]), as: UTF8.self)
                }
            case "ARTIST":
                if performer.isEmpty {
                    performer = String(decoding: trimTrailingNuls(slice[valStart...]), as: UTF8.self)
                }
            case "ALBUMARTIST", "COMPOSER":
                if fallback.isEmpty {
                    fallback = String(decoding: trimTrailingNuls(slice[valStart...]), as: UTF8.self)
                }
            case "METADATA_BLOCK_PICTURE":
                guard wantArtwork, !artworkIsFront, slice.endIndex - valStart <= (12 << 20) else { continue }
                let b64 = String(decoding: slice[valStart...], as: UTF8.self)
                if let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                   let pic = FLACMediaReader.parsePictureBlock([UInt8](decoded)) {
                    if pic.isFront || artwork == nil {
                        artwork = pic.data
                        artworkIsFront = pic.isFront
                    }
                }
            default:
                continue
            }
        }
        return (title, performer.isEmpty ? fallback : performer, artwork)
    }
}

enum ISOBoxMediaReader {
    private static let maximumTopBoxes = 512
    private static let maximumMoovBytes = 8 << 20
    private static let maximumNestedBoxes = 2048

    private static let tagMoov: UInt32 = 0x6D6F_6F76
    private static let tagMvhd: UInt32 = 0x6D76_6864
    private static let tagTrak: UInt32 = 0x7472_616B
    private static let tagTkhd: UInt32 = 0x746B_6864
    private static let tagMdia: UInt32 = 0x6D64_6961
    private static let tagMdhd: UInt32 = 0x6D64_6864
    private static let tagHdlr: UInt32 = 0x6864_6C72
    private static let tagUdta: UInt32 = 0x7564_7461
    private static let tagMeta: UInt32 = 0x6D65_7461
    private static let tagIlst: UInt32 = 0x696C_7374
    private static let tagData: UInt32 = 0x6461_7461
    private static let tagVide: UInt32 = 0x7669_6465
    private static let tagSoun: UInt32 = 0x736F_756E
    private static let tagName: UInt32 = 0xA96E_616D
    private static let tagArtist: UInt32 = 0xA941_5254
    private static let tagAlbumArtist: UInt32 = 0x6141_5254
    private static let tagWriter: UInt32 = 0xA977_7274
    private static let tagCover: UInt32 = 0x636F_7672

    private struct ParsedMoov {
        var duration: Double = 0
        var maxTrackDuration: Double = 0
        var videoSize: CGSize?
        var hasAudio = false
        var title = ""
        var performer = ""
        var fallbackPerformer = ""
        var artwork: Data?
    }

    static func inspectAudio(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        guard let moov = readMoov(source, wantArtwork: wantArtwork) else { return nil }
        let duration = moov.duration > 0 ? moov.duration : moov.maxTrackDuration
        let performer = moov.performer.isEmpty ? moov.fallbackPerformer : moov.performer
        return MediaAudioMetadata(duration: duration, title: moov.title, performer: performer, artwork: moov.artwork)
    }

    static func inspectVideo(_ source: MediaByteSource) -> PlatformVideoFile? {
        guard let moov = readMoov(source, wantArtwork: false), let size = moov.videoSize else { return nil }
        let duration = moov.duration > 0 ? moov.duration : moov.maxTrackDuration
        return PlatformVideoFile(duration: duration.isFinite && duration > 0 ? duration : 0, size: size, hasAudio: moov.hasAudio)
    }

    private static func readMoov(_ source: MediaByteSource, wantArtwork: Bool) -> ParsedMoov? {
        var offset: UInt64 = 0
        for _ in 0 ..< maximumTopBoxes {
            guard offset + 8 <= source.length else { break }
            guard let header = source.read(offset: offset, count: 16), header.count >= 8 else { break }
            let rawSize = UInt64(MediaBytes.u32BE(header, 0))
            let type = MediaBytes.fourCC(header, 4)
            let headerSize: UInt64
            let boxSize: UInt64
            if rawSize == 0 {
                headerSize = 8
                boxSize = source.length - offset
            } else if rawSize == 1 {
                guard header.count >= 16 else { break }
                let large = MediaBytes.u64BE(header, 8)
                guard large >= 16, large <= source.length - offset else { break }
                headerSize = 16
                boxSize = large
            } else {
                guard rawSize >= 8, rawSize <= source.length - offset else { break }
                headerSize = 8
                boxSize = rawSize
            }
            if type == tagMoov {
                let payloadSize = boxSize - headerSize
                guard payloadSize > 0, payloadSize <= UInt64(maximumMoovBytes) else { return nil }
                guard let payload = source.read(offset: offset + headerSize, count: Int(payloadSize)) else { return nil }
                var parsed = ParsedMoov()
                var budget = maximumNestedBoxes
                parseMoovChildren(payload, range: 0 ..< payload.count, wantArtwork: wantArtwork, budget: &budget, into: &parsed)
                return parsed
            }
            offset += boxSize
        }
        return nil
    }

    private static func nextBox(_ b: [UInt8], at pos: Int, end: Int) -> (type: UInt32, payload: Range<Int>, next: Int)? {
        guard pos + 8 <= end else { return nil }
        let rawSize = UInt64(MediaBytes.u32BE(b, pos))
        let type = MediaBytes.fourCC(b, pos + 4)
        let headerSize: Int
        let totalSize: Int
        if rawSize == 0 {
            headerSize = 8
            totalSize = end - pos
        } else if rawSize == 1 {
            guard pos + 16 <= end else { return nil }
            let large = MediaBytes.u64BE(b, pos + 8)
            guard large >= 16, large <= UInt64(end - pos) else { return nil }
            headerSize = 16
            totalSize = Int(large)
        } else {
            guard rawSize >= 8, rawSize <= UInt64(end - pos) else { return nil }
            headerSize = 8
            totalSize = Int(rawSize)
        }
        let payloadStart = pos + headerSize
        let nextPos = pos + totalSize
        guard payloadStart <= nextPos, nextPos <= end else { return nil }
        return (type, payloadStart ..< nextPos, nextPos)
    }

    private static func parseMoovChildren(_ b: [UInt8], range: Range<Int>, wantArtwork: Bool, budget: inout Int, into parsed: inout ParsedMoov) {
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let box = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = box.next
            switch box.type {
            case tagMvhd:
                if let d = parseMvhd(b, range: box.payload), d > 0 {
                    parsed.duration = d
                }
            case tagTrak:
                parseTrak(b, range: box.payload, budget: &budget, into: &parsed)
            case tagUdta:
                parseUdta(b, range: box.payload, wantArtwork: wantArtwork, budget: &budget, into: &parsed)
            case tagMeta:
                parseMeta(b, range: box.payload, wantArtwork: wantArtwork, budget: &budget, into: &parsed)
            default:
                continue
            }
        }
    }

    private static func parseMvhd(_ b: [UInt8], range: Range<Int>) -> Double? {
        guard range.count >= 20 else { return nil }
        let version = b[range.lowerBound]
        if version == 0 {
            guard range.count >= 20 else { return nil }
            let timescale = MediaBytes.u32BE(b, range.lowerBound + 12)
            let duration = MediaBytes.u32BE(b, range.lowerBound + 16)
            guard timescale > 0, duration != UInt32.max else { return nil }
            return Double(duration) / Double(timescale)
        } else if version == 1 {
            guard range.count >= 32 else { return nil }
            let timescale = MediaBytes.u32BE(b, range.lowerBound + 20)
            let duration = MediaBytes.u64BE(b, range.lowerBound + 24)
            guard timescale > 0, duration != UInt64.max else { return nil }
            return Double(duration) / Double(timescale)
        }
        return nil
    }

    private static func parseTrak(_ b: [UInt8], range: Range<Int>, budget: inout Int, into parsed: inout ParsedMoov) {
        var trackSize: CGSize?
        var handler: UInt32 = 0
        var trackDuration: Double = 0
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let box = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = box.next
            if box.type == tagTkhd {
                trackSize = parseTkhdSize(b, range: box.payload)
            } else if box.type == tagMdia {
                var mPos = box.payload.lowerBound
                while mPos < box.payload.upperBound && budget > 0 {
                    budget -= 1
                    guard let mBox = nextBox(b, at: mPos, end: box.payload.upperBound) else { break }
                    mPos = mBox.next
                    if mBox.type == tagHdlr, mBox.payload.count >= 12 {
                        handler = MediaBytes.fourCC(b, mBox.payload.lowerBound + 8)
                    } else if mBox.type == tagMdhd, let d = parseMdhd(b, range: mBox.payload) {
                        trackDuration = d
                    }
                }
            }
        }
        if trackDuration > parsed.maxTrackDuration {
            parsed.maxTrackDuration = trackDuration
        }
        if handler == tagVide {
            if parsed.videoSize == nil, let size = trackSize, size.width > 0, size.height > 0 {
                parsed.videoSize = size
            }
        } else if handler == tagSoun {
            parsed.hasAudio = true
        }
    }

    private static func parseTkhdSize(_ b: [UInt8], range: Range<Int>) -> CGSize? {
        guard range.count >= 84 else { return nil }
        let version = b[range.lowerBound]
        let matrixOffset: Int
        let sizeOffset: Int
        if version == 0 {
            guard range.count >= 84 else { return nil }
            matrixOffset = range.lowerBound + 40
            sizeOffset = range.lowerBound + 76
        } else if version == 1 {
            guard range.count >= 96 else { return nil }
            matrixOffset = range.lowerBound + 52
            sizeOffset = range.lowerBound + 88
        } else {
            return nil
        }
        let rawW = Double(MediaBytes.u32BE(b, sizeOffset)) / 65536.0
        let rawH = Double(MediaBytes.u32BE(b, sizeOffset + 4)) / 65536.0
        guard rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0 else { return nil }
        let a = Double(Int32(bitPattern: MediaBytes.u32BE(b, matrixOffset))) / 65536.0
        let mb = Double(Int32(bitPattern: MediaBytes.u32BE(b, matrixOffset + 4))) / 65536.0
        let c = Double(Int32(bitPattern: MediaBytes.u32BE(b, matrixOffset + 12))) / 65536.0
        let d = Double(Int32(bitPattern: MediaBytes.u32BE(b, matrixOffset + 16))) / 65536.0
        let w: Double
        let h: Double
        if a.isFinite && mb.isFinite && c.isFinite && d.isFinite && (a != 0 || mb != 0 || c != 0 || d != 0) {
            w = floor(abs(rawW * a + rawH * c))
            h = floor(abs(rawW * mb + rawH * d))
        } else {
            w = floor(rawW)
            h = floor(rawH)
        }
        guard w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }

    private static func parseMdhd(_ b: [UInt8], range: Range<Int>) -> Double? {
        guard range.count >= 20 else { return nil }
        let version = b[range.lowerBound]
        if version == 0 {
            let timescale = MediaBytes.u32BE(b, range.lowerBound + 12)
            let duration = MediaBytes.u32BE(b, range.lowerBound + 16)
            guard timescale > 0, duration != UInt32.max else { return nil }
            return Double(duration) / Double(timescale)
        } else if version == 1 {
            guard range.count >= 32 else { return nil }
            let timescale = MediaBytes.u32BE(b, range.lowerBound + 20)
            let duration = MediaBytes.u64BE(b, range.lowerBound + 24)
            guard timescale > 0, duration != UInt64.max else { return nil }
            return Double(duration) / Double(timescale)
        }
        return nil
    }

    private static func parseUdta(_ b: [UInt8], range: Range<Int>, wantArtwork: Bool, budget: inout Int, into parsed: inout ParsedMoov) {
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let box = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = box.next
            switch box.type {
            case tagMeta:
                parseMeta(b, range: box.payload, wantArtwork: wantArtwork, budget: &budget, into: &parsed)
            case tagName:
                if parsed.title.isEmpty, let text = decodeQuickTimeUserText(b, range: box.payload) {
                    parsed.title = text
                }
            case tagArtist:
                if parsed.performer.isEmpty, let text = decodeQuickTimeUserText(b, range: box.payload) {
                    parsed.performer = text
                }
            case tagAlbumArtist, tagWriter:
                if parsed.fallbackPerformer.isEmpty, let text = decodeQuickTimeUserText(b, range: box.payload) {
                    parsed.fallbackPerformer = text
                }
            default:
                continue
            }
        }
    }

    private static func decodeQuickTimeUserText(_ b: [UInt8], range: Range<Int>) -> String? {
        guard range.count >= 4 else { return nil }
        let textLen = Int(MediaBytes.u16BE(b, range.lowerBound))
        guard textLen > 0, range.lowerBound + 4 + textLen <= range.upperBound else { return nil }
        let slice = MediaBytes.trimTrailingNuls(b[(range.lowerBound + 4) ..< (range.lowerBound + 4 + textLen)])
        guard !slice.isEmpty else { return nil }
        return String(decoding: slice, as: UTF8.self)
    }

    private static func parseMeta(_ b: [UInt8], range: Range<Int>, wantArtwork: Bool, budget: inout Int, into parsed: inout ParsedMoov) {
        guard range.count >= 8 else { return }
        let start: Int
        if range.count >= 12, looksLikeMetaChild(b, at: range.lowerBound + 4, end: range.upperBound) {
            start = range.lowerBound + 4
        } else if looksLikeMetaChild(b, at: range.lowerBound, end: range.upperBound) {
            start = range.lowerBound
        } else {
            return
        }
        var pos = start
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let box = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = box.next
            if box.type == tagIlst {
                parseIlst(b, range: box.payload, wantArtwork: wantArtwork, budget: &budget, into: &parsed)
            }
        }
    }

    private static func looksLikeMetaChild(_ b: [UInt8], at pos: Int, end: Int) -> Bool {
        guard let box = nextBox(b, at: pos, end: end) else { return false }
        switch box.type {
        case tagHdlr, tagIlst, 0x6B65_7973, 0x6672_6565, 0x736B_6970:
            return true
        default:
            return false
        }
    }

    private static func parseIlst(_ b: [UInt8], range: Range<Int>, wantArtwork: Bool, budget: inout Int, into parsed: inout ParsedMoov) {
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let item = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = item.next
            switch item.type {
            case tagName:
                if let text = firstIlstText(b, range: item.payload, budget: &budget), !text.isEmpty {
                    parsed.title = text
                }
            case tagArtist:
                if let text = firstIlstText(b, range: item.payload, budget: &budget), !text.isEmpty {
                    parsed.performer = text
                }
            case tagAlbumArtist, tagWriter:
                if parsed.fallbackPerformer.isEmpty, let text = firstIlstText(b, range: item.payload, budget: &budget), !text.isEmpty {
                    parsed.fallbackPerformer = text
                }
            case tagCover:
                if wantArtwork, parsed.artwork == nil, let art = firstIlstArtwork(b, range: item.payload, budget: &budget) {
                    parsed.artwork = art
                }
            default:
                continue
            }
        }
    }

    private static func firstIlstText(_ b: [UInt8], range: Range<Int>, budget: inout Int) -> String? {
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let sub = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = sub.next
            guard sub.type == tagData, sub.payload.count >= 8 else { continue }
            let dataType = MediaBytes.u32BE(b, sub.payload.lowerBound)
            let textSlice = b[(sub.payload.lowerBound + 8) ..< sub.payload.upperBound]
            guard !textSlice.isEmpty else { continue }
            if dataType == 2 {
                return MediaBytes.decodeUTF16(textSlice, bigEndian: true)
            }
            if dataType == 1 || dataType == 0 {
                return String(decoding: MediaBytes.trimTrailingNuls(textSlice), as: UTF8.self)
            }
        }
        return nil
    }

    private static func firstIlstArtwork(_ b: [UInt8], range: Range<Int>, budget: inout Int) -> Data? {
        var pos = range.lowerBound
        while pos < range.upperBound && budget > 0 {
            budget -= 1
            guard let sub = nextBox(b, at: pos, end: range.upperBound) else { break }
            pos = sub.next
            guard sub.type == tagData, sub.payload.count > 8 else { continue }
            let dataType = MediaBytes.u32BE(b, sub.payload.lowerBound)
            let payload = b[(sub.payload.lowerBound + 8) ..< sub.payload.upperBound]
            guard !payload.isEmpty else { continue }
            if dataType == 13 || dataType == 14 || dataType == 27 || dataType == 0 {
                return Data(payload)
            }
        }
        return nil
    }
}

enum MP3MediaReader {
    private static let maximumID3Bytes = 12 << 20
    private static let maximumFrames = 1024
    private static let syncScanLimit = 64 << 10

    private static let mpeg1Bitrates: [[Int]] = [
        [],
        [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0],
        [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0],
        [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0],
    ]

    private static let mpeg2Bitrates: [[Int]] = [
        [],
        [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0],
        [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0],
        [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0],
    ]

    private static let sampleRates: [[Int]] = [
        [11025, 12000, 8000, 0],
        [0, 0, 0, 0],
        [22050, 24000, 16000, 0],
        [44100, 48000, 32000, 0],
    ]

    struct FrameHeader {
        let version: Int
        let layer: Int
        let bitrateKbps: Int
        let sampleRate: Int
        let padding: Int
        let isMono: Bool
        let frameLength: Int
        let samplesPerFrame: Int
    }

    static func hasLeadingMPEGSync(_ bytes: [UInt8]) -> Bool {
        let limit = min(bytes.count, 4096)
        var i = 0
        while i + 4 <= limit {
            if let header = parseFrameHeader(bytes, at: i) {
                let next = i + header.frameLength
                if next + 4 <= bytes.count, let second = parseFrameHeader(bytes, at: next),
                   second.version == header.version, second.layer == header.layer {
                    return true
                }
                if xingFrameCount(bytes, frameOffset: i, header: header) != nil || vbriFrameCount(bytes, frameOffset: i) != nil {
                    return true
                }
            }
            i += 1
        }
        return false
    }

    static func flacOffsetAfterID3v2(_ source: MediaByteSource) -> UInt64? {
        guard let id3End = id3v2EndOffset(source.head, fileLength: source.length), id3End + 4 <= source.length else { return nil }
        guard let magic = source.read(offset: id3End, count: 4), magic.count == 4 else { return nil }
        if magic[0] == 0x66, magic[1] == 0x4C, magic[2] == 0x61, magic[3] == 0x43 {
            return id3End
        }
        return nil
    }

    static func inspectID3v2Only(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        guard let id3End = id3v2EndOffset(source.head, fileLength: source.length),
              id3End <= UInt64(maximumID3Bytes),
              let tagBytes = source.read(offset: 0, count: Int(id3End)) else {
            return nil
        }
        return parseID3v2(tagBytes, wantArtwork: wantArtwork)
    }

    static func inspect(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        var meta = MediaAudioMetadata()
        var audioStart: UInt64 = 0
        if let id3End = id3v2EndOffset(source.head, fileLength: source.length) {
            audioStart = id3End
            if id3End <= UInt64(maximumID3Bytes), let tagBytes = source.read(offset: 0, count: Int(id3End)),
               let parsed = parseID3v2(tagBytes, wantArtwork: wantArtwork) {
                meta = parsed
            }
        }
        var hasID3v1 = false
        if source.length >= 128, let tail = source.read(offset: source.length - 128, count: 128), tail.count == 128,
           tail[0] == 0x54, tail[1] == 0x41, tail[2] == 0x47 {
            hasID3v1 = true
            if meta.title.isEmpty {
                meta.title = decodeID3v1Text(tail[3 ..< 33])
            }
            if meta.performer.isEmpty {
                meta.performer = decodeID3v1Text(tail[33 ..< 63])
            }
        }
        let audioEnd = hasID3v1 && source.length > 128 ? source.length - 128 : source.length
        if audioStart < audioEnd, let window = source.read(offset: audioStart, count: syncScanLimit) {
            meta.duration = estimateDuration(window, audioLength: audioEnd - audioStart)
        }
        if meta.duration == 0 && meta.title.isEmpty && meta.performer.isEmpty && meta.artwork == nil && audioStart == 0 {
            return nil
        }
        return meta
    }

    private static func id3v2EndOffset(_ head: [UInt8], fileLength: UInt64) -> UInt64? {
        guard head.count >= 10, head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 else { return nil }
        let major = head[3]
        guard major >= 2 && major <= 4, head[4] != 0xFF else { return nil }
        guard let bodySize = MediaBytes.synchsafe32(head, 6) else { return nil }
        let footerSize: UInt64 = (major == 4 && (head[5] & 0x10) != 0) ? 10 : 0
        let total = UInt64(10) + UInt64(bodySize) + footerSize
        guard total <= fileLength else { return nil }
        return total
    }

    static func parseID3v2(_ bytes: [UInt8], wantArtwork: Bool) -> MediaAudioMetadata? {
        guard bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
        let major = bytes[3]
        guard major >= 2 && major <= 4 else { return nil }
        let flags = bytes[5]
        guard let declaredSize = MediaBytes.synchsafe32(bytes, 6) else { return nil }
        let rawEnd = min(bytes.count, 10 + declaredSize)
        guard rawEnd > 10 else { return MediaAudioMetadata() }
        let globalUnsync = (flags & 0x80) != 0
        let body: [UInt8]
        if globalUnsync && major < 4 {
            body = removeUnsync(bytes[10 ..< rawEnd])
        } else {
            body = Array(bytes[10 ..< rawEnd])
        }
        var pos = 0
        if (flags & 0x40) != 0 {
            if major == 3, pos + 4 <= body.count {
                let extSize = Int(MediaBytes.u32BE(body, pos))
                guard extSize >= 0, pos + 4 + extSize <= body.count else { return MediaAudioMetadata() }
                pos += 4 + extSize
            } else if major == 4, let extSize = MediaBytes.synchsafe32(body, pos), extSize >= 6, pos + extSize <= body.count {
                pos += extSize
            }
        }
        var meta = MediaAudioMetadata()
        var fallbackPerformer = ""
        var artworkIsFront = false
        for _ in 0 ..< maximumFrames {
            if major == 2 {
                guard pos + 6 <= body.count else { break }
                if body[pos] == 0 { break }
                let id = String(decoding: body[pos ..< pos + 3], as: UTF8.self)
                let frameSize = Int(MediaBytes.u24BE(body, pos + 3))
                pos += 6
                guard frameSize > 0, pos + frameSize <= body.count else { break }
                let payload = body[pos ..< pos + frameSize]
                pos += frameSize
                handleID3Frame(id: id, payload: payload, isV22: true, wantArtwork: wantArtwork, into: &meta, fallbackPerformer: &fallbackPerformer, artworkIsFront: &artworkIsFront)
            } else {
                guard pos + 10 <= body.count else { break }
                if body[pos] == 0 { break }
                let id = String(decoding: body[pos ..< pos + 4], as: UTF8.self)
                let rawFrameSize: Int
                if major == 4 {
                    guard let synch = MediaBytes.synchsafe32(body, pos + 4) else { break }
                    rawFrameSize = synch
                } else {
                    rawFrameSize = Int(MediaBytes.u32BE(body, pos + 4))
                }
                let frameFlags = MediaBytes.u16BE(body, pos + 8)
                pos += 10
                guard rawFrameSize > 0, pos + rawFrameSize <= body.count else { break }
                let rawSlice = body[pos ..< pos + rawFrameSize]
                pos += rawFrameSize
                if major == 4 && (frameFlags & 0x000C) != 0 { continue }
                if major == 3 && (frameFlags & 0x00C0) != 0 { continue }
                var payloadSlice = rawSlice
                if major == 4 && (frameFlags & 0x0001) != 0 {
                    guard payloadSlice.count >= 4 else { continue }
                    payloadSlice = payloadSlice[payloadSlice.index(payloadSlice.startIndex, offsetBy: 4)...]
                }
                let frameBytes: ArraySlice<UInt8>
                if major == 4 && (globalUnsync || (frameFlags & 0x0002) != 0) {
                    frameBytes = removeUnsync(payloadSlice)[...]
                } else {
                    frameBytes = payloadSlice
                }
                handleID3Frame(id: id, payload: frameBytes, isV22: false, wantArtwork: wantArtwork, into: &meta, fallbackPerformer: &fallbackPerformer, artworkIsFront: &artworkIsFront)
            }
        }
        if meta.performer.isEmpty {
            meta.performer = fallbackPerformer
        }
        return meta
    }

    private static func handleID3Frame(
        id: String,
        payload: ArraySlice<UInt8>,
        isV22: Bool,
        wantArtwork: Bool,
        into meta: inout MediaAudioMetadata,
        fallbackPerformer: inout String,
        artworkIsFront: inout Bool
    ) {
        switch id {
        case "TIT2", "TT2":
            if meta.title.isEmpty, let text = decodeID3Text(payload), !text.isEmpty {
                meta.title = text
            }
        case "TPE1", "TP1":
            if meta.performer.isEmpty, let text = decodeID3Text(payload), !text.isEmpty {
                meta.performer = text
            }
        case "TPE2", "TP2", "TCOM", "TCM":
            if fallbackPerformer.isEmpty, let text = decodeID3Text(payload), !text.isEmpty {
                fallbackPerformer = text
            }
        case "APIC", "PIC":
            guard wantArtwork, !artworkIsFront else { return }
            if let pic = parseID3Picture(payload, isV22: isV22) {
                if pic.isFront || meta.artwork == nil {
                    meta.artwork = pic.data
                    artworkIsFront = pic.isFront
                }
            }
        default:
            break
        }
    }

    private static func removeUnsync(_ slice: ArraySlice<UInt8>) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(slice.count)
        var i = slice.startIndex
        while i < slice.endIndex {
            let b = slice[i]
            out.append(b)
            let next = slice.index(after: i)
            if b == 0xFF, next < slice.endIndex, slice[next] == 0x00 {
                i = slice.index(after: next)
            } else {
                i = next
            }
        }
        return out
    }

    private static func decodeID3Text(_ payload: ArraySlice<UInt8>) -> String? {
        guard payload.count >= 2 else { return nil }
        let enc = payload[payload.startIndex]
        let rest = payload[payload.index(after: payload.startIndex)...]
        switch enc {
        case 0:
            let trimmed = MediaBytes.trimTrailingNuls(rest)
            return MediaBytes.decodeLatin1(trimmed)
        case 1:
            guard rest.count >= 2 else { return nil }
            let b0 = rest[rest.startIndex]
            let b1 = rest[rest.index(after: rest.startIndex)]
            if b0 == 0xFF && b1 == 0xFE {
                return MediaBytes.decodeUTF16(rest[rest.index(rest.startIndex, offsetBy: 2)...], bigEndian: false)
            }
            if b0 == 0xFE && b1 == 0xFF {
                return MediaBytes.decodeUTF16(rest[rest.index(rest.startIndex, offsetBy: 2)...], bigEndian: true)
            }
            return MediaBytes.decodeUTF16(rest, bigEndian: false)
        case 2:
            return MediaBytes.decodeUTF16(rest, bigEndian: true)
        case 3:
            let trimmed = MediaBytes.trimTrailingNuls(rest)
            return String(decoding: trimmed, as: UTF8.self)
        default:
            return nil
        }
    }

    private static func parseID3Picture(_ payload: ArraySlice<UInt8>, isV22: Bool) -> (data: Data, isFront: Bool)? {
        guard payload.count >= 6 else { return nil }
        let enc = payload[payload.startIndex]
        var pos = payload.index(after: payload.startIndex)
        if isV22 {
            guard pos + 4 <= payload.endIndex else { return nil }
            pos += 3
        } else {
            guard let mimeEnd = payload[pos...].firstIndex(of: 0) else { return nil }
            pos = payload.index(after: mimeEnd)
            guard pos < payload.endIndex else { return nil }
        }
        let picType = payload[pos]
        pos = payload.index(after: pos)
        if enc == 1 || enc == 2 {
            var found = false
            while pos + 2 <= payload.endIndex {
                if payload[pos] == 0 && payload[pos + 1] == 0 {
                    pos += 2
                    found = true
                    break
                }
                pos += 2
            }
            guard found else { return nil }
        } else {
            guard let descEnd = payload[pos...].firstIndex(of: 0) else { return nil }
            pos = payload.index(after: descEnd)
        }
        guard pos < payload.endIndex else { return nil }
        return (Data(payload[pos...]), picType == 3)
    }

    private static func decodeID3v1Text(_ slice: ArraySlice<UInt8>) -> String {
        var end = slice.endIndex
        while end > slice.startIndex && (slice[end - 1] == 0 || slice[end - 1] == 0x20) {
            end -= 1
        }
        guard end > slice.startIndex else { return "" }
        let trimmed = slice[slice.startIndex ..< end]
        if let firstNul = trimmed.firstIndex(of: 0) {
            return MediaBytes.decodeLatin1(trimmed[trimmed.startIndex ..< firstNul]).trimmingCharacters(in: .whitespaces)
        }
        return MediaBytes.decodeLatin1(trimmed)
    }

    static func parseFrameHeader(_ b: [UInt8], at o: Int) -> FrameHeader? {
        guard o + 4 <= b.count else { return nil }
        guard b[o] == 0xFF, (b[o + 1] & 0xE0) == 0xE0 else { return nil }
        let version = Int((b[o + 1] >> 3) & 0x03)
        let layer = Int((b[o + 1] >> 1) & 0x03)
        let bitrateIdx = Int((b[o + 2] >> 4) & 0x0F)
        let sampleRateIdx = Int((b[o + 2] >> 2) & 0x03)
        let padding = Int((b[o + 2] >> 1) & 0x01)
        let channelMode = Int((b[o + 3] >> 6) & 0x03)
        guard version != 1, layer != 0, bitrateIdx >= 1, bitrateIdx <= 14, sampleRateIdx <= 2 else { return nil }
        let bitrateKbps = version == 3 ? mpeg1Bitrates[layer][bitrateIdx] : mpeg2Bitrates[layer][bitrateIdx]
        let sampleRate = sampleRates[version][sampleRateIdx]
        guard bitrateKbps > 0, sampleRate > 0 else { return nil }
        let samplesPerFrame: Int
        let frameLength: Int
        if layer == 3 {
            samplesPerFrame = 384
            frameLength = (12 * bitrateKbps * 1000 / sampleRate + padding) * 4
        } else if layer == 2 || version == 3 {
            samplesPerFrame = 1152
            frameLength = 144 * bitrateKbps * 1000 / sampleRate + padding
        } else {
            samplesPerFrame = 576
            frameLength = 72 * bitrateKbps * 1000 / sampleRate + padding
        }
        guard frameLength >= 4 else { return nil }
        return FrameHeader(
            version: version,
            layer: layer,
            bitrateKbps: bitrateKbps,
            sampleRate: sampleRate,
            padding: padding,
            isMono: channelMode == 3,
            frameLength: frameLength,
            samplesPerFrame: samplesPerFrame
        )
    }

    private static func xingFrameCount(_ b: [UInt8], frameOffset: Int, header: FrameHeader) -> UInt32? {
        let sideInfoSize: Int
        if header.version == 3 {
            sideInfoSize = header.isMono ? 17 : 32
        } else {
            sideInfoSize = header.isMono ? 9 : 17
        }
        let xingOffset = frameOffset + 4 + sideInfoSize
        guard xingOffset + 12 <= b.count else { return nil }
        let tag = MediaBytes.fourCC(b, xingOffset)
        guard tag == 0x5869_6E67 || tag == 0x496E_666F else { return nil }
        let flags = MediaBytes.u32BE(b, xingOffset + 4)
        guard (flags & 0x01) != 0 else { return nil }
        let frames = MediaBytes.u32BE(b, xingOffset + 8)
        return frames > 0 ? frames : nil
    }

    private static func vbriFrameCount(_ b: [UInt8], frameOffset: Int) -> UInt32? {
        let vbriOffset = frameOffset + 36
        guard vbriOffset + 18 <= b.count else { return nil }
        guard MediaBytes.fourCC(b, vbriOffset) == 0x5642_5249 else { return nil }
        let frames = MediaBytes.u32BE(b, vbriOffset + 14)
        return frames > 0 ? frames : nil
    }

    private static func estimateDuration(_ window: [UInt8], audioLength: UInt64) -> Double {
        var i = 0
        while i + 4 <= window.count {
            if let header = parseFrameHeader(window, at: i) {
                if let frames = xingFrameCount(window, frameOffset: i, header: header) ?? vbriFrameCount(window, frameOffset: i) {
                    return Double(frames) * Double(header.samplesPerFrame) / Double(header.sampleRate)
                }
                let next = i + header.frameLength
                if next + 4 <= window.count, let second = parseFrameHeader(window, at: next),
                   second.version == header.version, second.layer == header.layer {
                    let effectiveBytes = audioLength > UInt64(i) ? audioLength - UInt64(i) : audioLength
                    return Double(effectiveBytes) * 8.0 / Double(header.bitrateKbps * 1000)
                }
            }
            i += 1
        }
        return 0
    }
}

enum FLACMediaReader {
    private static let maximumBlocks = 256
    private static let maximumBlockBytes = 12 << 20

    static func inspect(_ source: MediaByteSource, startOffset: UInt64, wantArtwork: Bool) -> MediaAudioMetadata? {
        guard let magic = source.read(offset: startOffset, count: 4), magic.count == 4,
              magic[0] == 0x66, magic[1] == 0x4C, magic[2] == 0x61, magic[3] == 0x43 else {
            return nil
        }
        var offset = startOffset + 4
        var meta = MediaAudioMetadata()
        var artworkIsFront = false
        for _ in 0 ..< maximumBlocks {
            guard offset + 4 <= source.length, let hdr = source.read(offset: offset, count: 4), hdr.count == 4 else { break }
            let isLast = (hdr[0] & 0x80) != 0
            let blockType = hdr[0] & 0x7F
            let blockLength = Int(MediaBytes.u24BE(hdr, 1))
            offset += 4
            guard offset + UInt64(blockLength) <= source.length else { break }
            if blockType == 0 && blockLength >= 34 {
                if let info = source.read(offset: offset, count: 34), info.count >= 34 {
                    let sampleRate = (Int(info[10]) << 12) | (Int(info[11]) << 4) | (Int(info[12]) >> 4)
                    let totalSamples = (UInt64(info[13] & 0x0F) << 32) | (UInt64(info[14]) << 24) | (UInt64(info[15]) << 16) | (UInt64(info[16]) << 8) | UInt64(info[17])
                    if sampleRate > 0 && totalSamples > 0 {
                        meta.duration = Double(totalSamples) / Double(sampleRate)
                    }
                }
            } else if blockType == 4 && blockLength > 0 && blockLength <= maximumBlockBytes {
                if let commentBytes = source.read(offset: offset, count: blockLength) {
                    let comments = MediaBytes.parseVorbisComments(commentBytes, offset: 0, wantArtwork: wantArtwork && !artworkIsFront)
                    if meta.title.isEmpty { meta.title = comments.title }
                    if meta.performer.isEmpty { meta.performer = comments.performer }
                    if wantArtwork && meta.artwork == nil, let art = comments.artwork {
                        meta.artwork = art
                    }
                }
            } else if blockType == 6 && wantArtwork && !artworkIsFront && blockLength > 0 && blockLength <= maximumBlockBytes {
                if let picBytes = source.read(offset: offset, count: blockLength), let pic = parsePictureBlock(picBytes) {
                    if pic.isFront || meta.artwork == nil {
                        meta.artwork = pic.data
                        artworkIsFront = pic.isFront
                    }
                }
            }
            offset += UInt64(blockLength)
            if isLast { break }
        }
        return meta
    }

    static func parsePictureBlock(_ b: [UInt8]) -> (data: Data, isFront: Bool)? {
        guard b.count >= 32 else { return nil }
        let picType = MediaBytes.u32BE(b, 0)
        let mimeLen = Int(MediaBytes.u32BE(b, 4))
        var pos = 8
        guard mimeLen >= 0, pos + mimeLen + 4 <= b.count else { return nil }
        pos += mimeLen
        let descLen = Int(MediaBytes.u32BE(b, pos))
        pos += 4
        guard descLen >= 0, pos + descLen + 20 <= b.count else { return nil }
        pos += descLen + 16
        let dataLen = Int(MediaBytes.u32BE(b, pos))
        pos += 4
        guard dataLen > 0, pos + dataLen <= b.count else { return nil }
        return (Data(b[pos ..< pos + dataLen]), picType == 3)
    }
}

enum OggMediaReader {
    private static let maximumHeaderPages = 64
    private static let maximumPacketBytes = 8 << 20
    private static let tailScanBytes = 64 << 10

    static func inspect(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        var offset: UInt64 = 0
        var packets: [[UInt8]] = []
        var currentPacket: [UInt8] = []
        var streamSerial: UInt32?
        for _ in 0 ..< maximumHeaderPages {
            guard offset + 27 <= source.length, let pageHdr = source.read(offset: offset, count: 27), pageHdr.count == 27 else { break }
            guard pageHdr[0] == 0x4F, pageHdr[1] == 0x67, pageHdr[2] == 0x67, pageHdr[3] == 0x53 else { break }
            let serial = MediaBytes.u32LE(pageHdr, 14)
            let segmentCount = Int(pageHdr[26])
            guard offset + 27 + UInt64(segmentCount) <= source.length,
                  let lace = source.read(offset: offset + 27, count: segmentCount), lace.count == segmentCount else {
                break
            }
            let bodySize = lace.reduce(0) { $0 + Int($1) }
            let bodyOffset = offset + 27 + UInt64(segmentCount)
            guard bodyOffset + UInt64(bodySize) <= source.length else { break }
            if streamSerial == nil { streamSerial = serial }
            if serial == streamSerial {
                guard let body = bodySize > 0 ? source.read(offset: bodyOffset, count: bodySize) : [] else { break }
                guard body.count == bodySize else { break }
                var bodyPos = 0
                for seg in lace {
                    let segLen = Int(seg)
                    guard currentPacket.count + segLen <= maximumPacketBytes else { return nil }
                    currentPacket.append(contentsOf: body[bodyPos ..< bodyPos + segLen])
                    bodyPos += segLen
                    if seg < 255 {
                        packets.append(currentPacket)
                        currentPacket = []
                        if packets.count >= 2 { break }
                    }
                }
            }
            offset = bodyOffset + UInt64(bodySize)
            if packets.count >= 2 { break }
        }
        guard let ident = packets.first else { return nil }
        var isOpus = false
        var sampleRate = 0
        var preSkip: UInt64 = 0
        if ident.count >= 19,
           ident[0] == 0x4F, ident[1] == 0x70, ident[2] == 0x75, ident[3] == 0x73,
           ident[4] == 0x48, ident[5] == 0x65, ident[6] == 0x61, ident[7] == 0x64 {
            isOpus = true
            sampleRate = 48000
            preSkip = UInt64(MediaBytes.u16LE(ident, 10))
        } else if ident.count >= 30,
                  ident[0] == 0x01, ident[1] == 0x76, ident[2] == 0x6F, ident[3] == 0x72,
                  ident[4] == 0x62, ident[5] == 0x69, ident[6] == 0x73 {
            sampleRate = Int(MediaBytes.u32LE(ident, 12))
        } else {
            return nil
        }
        var meta = MediaAudioMetadata()
        if packets.count >= 2 {
            let commentPacket = packets[1]
            if isOpus, commentPacket.count >= 16,
               commentPacket[0] == 0x4F, commentPacket[1] == 0x70, commentPacket[2] == 0x75, commentPacket[3] == 0x73,
               commentPacket[4] == 0x54, commentPacket[5] == 0x61, commentPacket[6] == 0x67, commentPacket[7] == 0x73 {
                let parsed = MediaBytes.parseVorbisComments(commentPacket, offset: 8, wantArtwork: wantArtwork)
                meta.title = parsed.title
                meta.performer = parsed.performer
                meta.artwork = parsed.artwork
            } else if !isOpus, commentPacket.count >= 15,
                      commentPacket[0] == 0x03, commentPacket[1] == 0x76, commentPacket[2] == 0x6F, commentPacket[3] == 0x72,
                      commentPacket[4] == 0x62, commentPacket[5] == 0x69, commentPacket[6] == 0x73 {
                let parsed = MediaBytes.parseVorbisComments(commentPacket, offset: 7, wantArtwork: wantArtwork)
                meta.title = parsed.title
                meta.performer = parsed.performer
                meta.artwork = parsed.artwork
            }
        }
        if sampleRate > 0, let serial = streamSerial, let lastGranule = findLastGranule(source, serial: serial) {
            if isOpus {
                if lastGranule > preSkip {
                    meta.duration = Double(lastGranule - preSkip) / 48000.0
                }
            } else {
                meta.duration = Double(lastGranule) / Double(sampleRate)
            }
        }
        return meta
    }

    private static func findLastGranule(_ source: MediaByteSource, serial: UInt32) -> UInt64? {
        let scanLen = min(source.length, UInt64(tailScanBytes))
        let start = source.length - scanLen
        guard let tail = source.read(offset: start, count: Int(scanLen)), tail.count >= 27 else { return nil }
        var i = tail.count - 27
        while i >= 0 {
            if tail[i] == 0x4F, tail[i + 1] == 0x67, tail[i + 2] == 0x67, tail[i + 3] == 0x53, tail[i + 4] == 0 {
                let pageSerial = MediaBytes.u32LE(tail, i + 14)
                let granule = MediaBytes.u64LE(tail, i + 6)
                if pageSerial == serial, granule != UInt64.max, Int64(bitPattern: granule) > 0 {
                    return granule
                }
            }
            if i == 0 { break }
            i -= 1
        }
        return nil
    }
}

enum WAVMediaReader {
    private static let maximumChunks = 256
    private static let maximumMetaChunkBytes = 8 << 20

    static func inspect(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        guard source.length >= 12,
              source.head.count >= 12,
              source.head[0] == 0x52, source.head[1] == 0x49, source.head[2] == 0x46, source.head[3] == 0x46,
              source.head[8] == 0x57, source.head[9] == 0x41, source.head[10] == 0x56, source.head[11] == 0x45 else {
            return nil
        }
        var offset: UInt64 = 12
        var byteRate: UInt32 = 0
        var dataSize: UInt64 = 0
        var meta = MediaAudioMetadata()
        for _ in 0 ..< maximumChunks {
            guard offset + 8 <= source.length, let hdr = source.read(offset: offset, count: 8), hdr.count == 8 else { break }
            let id = MediaBytes.fourCC(hdr, 0)
            let size = UInt64(MediaBytes.u32LE(hdr, 4))
            offset += 8
            let clampedSize = min(size, source.length - offset)
            if id == 0x666D_7420 && clampedSize >= 16 {
                if let fmt = source.read(offset: offset, count: 16), fmt.count >= 16 {
                    let rate = MediaBytes.u32LE(fmt, 8)
                    let sampleRate = MediaBytes.u32LE(fmt, 4)
                    let blockAlign = UInt32(MediaBytes.u16LE(fmt, 12))
                    byteRate = rate > 0 ? rate : sampleRate &* blockAlign
                }
            } else if id == 0x6461_7461 {
                dataSize = clampedSize
            } else if id == 0x4C49_5354 && clampedSize >= 4 && clampedSize <= UInt64(maximumMetaChunkBytes) {
                if let list = source.read(offset: offset, count: Int(clampedSize)), list.count >= 4,
                   MediaBytes.fourCC(list, 0) == 0x494E_464F {
                    parseListInfo(list, into: &meta)
                }
            } else if (id == 0x6964_3320 || id == 0x4944_3320) && clampedSize >= 10 && clampedSize <= UInt64(maximumMetaChunkBytes) {
                if let id3Bytes = source.read(offset: offset, count: Int(clampedSize)),
                   let parsed = MP3MediaReader.parseID3v2(id3Bytes, wantArtwork: wantArtwork) {
                    if meta.title.isEmpty { meta.title = parsed.title }
                    if meta.performer.isEmpty { meta.performer = parsed.performer }
                    if meta.artwork == nil { meta.artwork = parsed.artwork }
                }
            }
            let padded = size + (size & 1)
            guard padded <= source.length - offset else { break }
            offset += padded
        }
        if byteRate > 0 && dataSize > 0 {
            meta.duration = Double(dataSize) / Double(byteRate)
        }
        return meta
    }

    private static func parseListInfo(_ list: [UInt8], into meta: inout MediaAudioMetadata) {
        var pos = 4
        var count = 0
        while pos + 8 <= list.count && count < 128 {
            count += 1
            let id = MediaBytes.fourCC(list, pos)
            let size = Int(MediaBytes.u32LE(list, pos + 4))
            pos += 8
            guard size >= 0, pos + size <= list.count else { break }
            let slice = MediaBytes.trimTrailingNuls(list[pos ..< pos + size])
            if id == 0x494E_414D, meta.title.isEmpty, !slice.isEmpty {
                meta.title = String(decoding: slice, as: UTF8.self)
            } else if id == 0x4941_5254, meta.performer.isEmpty, !slice.isEmpty {
                meta.performer = String(decoding: slice, as: UTF8.self)
            }
            pos += size + (size & 1)
        }
    }
}

enum MatroskaMediaReader {
    private static let maximumTopElements = 256
    private static let maximumNestedElements = 1024
    private static let maximumSectionBytes = 2 << 20

    private static let idEBML: UInt32 = 0x1A45_DFA3
    private static let idSegment: UInt32 = 0x1853_8067
    private static let idInfo: UInt32 = 0x1549_A966
    private static let idTracks: UInt32 = 0x1654_AE6B
    private static let idCluster: UInt32 = 0x1F43_B675
    private static let idTags: UInt32 = 0x1254_C367
    private static let idTimestampScale: UInt32 = 0x2AD7_B1
    private static let idDuration: UInt32 = 0x4489
    private static let idTrackEntry: UInt32 = 0xAE
    private static let idTrackType: UInt32 = 0x83
    private static let idVideo: UInt32 = 0xE0
    private static let idPixelWidth: UInt32 = 0xB0
    private static let idPixelHeight: UInt32 = 0xBA
    private static let idDisplayWidth: UInt32 = 0x54B0
    private static let idDisplayHeight: UInt32 = 0x54BA
    private static let idTag: UInt32 = 0x7373
    private static let idSimpleTag: UInt32 = 0x67C8
    private static let idTagName: UInt32 = 0x45A3
    private static let idTagString: UInt32 = 0x4487

    private struct ParsedSegment {
        var duration: Double = 0
        var videoSize: CGSize?
        var hasAudio = false
        var title = ""
        var performer = ""
        var fallbackPerformer = ""
    }

    static func inspectVideo(_ source: MediaByteSource) -> PlatformVideoFile? {
        guard let parsed = parseSegment(source, wantTags: false), let size = parsed.videoSize else { return nil }
        return PlatformVideoFile(
            duration: parsed.duration.isFinite && parsed.duration > 0 ? parsed.duration : 0,
            size: size,
            hasAudio: parsed.hasAudio
        )
    }

    static func inspectAudio(_ source: MediaByteSource) -> MediaAudioMetadata? {
        guard let parsed = parseSegment(source, wantTags: true) else { return nil }
        let performer = parsed.performer.isEmpty ? parsed.fallbackPerformer : parsed.performer
        return MediaAudioMetadata(duration: parsed.duration, title: parsed.title, performer: performer, artwork: nil)
    }

    private static func readElementID(_ b: [UInt8], at pos: Int, limit: Int) -> (id: UInt32, length: Int)? {
        guard pos < limit else { return nil }
        let first = b[pos]
        guard first != 0 else { return nil }
        let len: Int
        if (first & 0x80) != 0 { len = 1 }
        else if (first & 0x40) != 0 { len = 2 }
        else if (first & 0x20) != 0 { len = 3 }
        else if (first & 0x10) != 0 { len = 4 }
        else { return nil }
        guard len <= limit - pos else { return nil }
        var value: UInt32 = 0
        for i in 0 ..< len {
            value = (value << 8) | UInt32(b[pos + i])
        }
        return (value, len)
    }

    private static func readVINTSize(_ b: [UInt8], at pos: Int, limit: Int) -> (size: UInt64?, length: Int)? {
        guard pos < limit else { return nil }
        let first = b[pos]
        guard first != 0 else { return nil }
        var len = 1
        var mask: UInt8 = 0x80
        while (first & mask) == 0 && len < 8 {
            mask >>= 1
            len += 1
        }
        guard (first & mask) != 0, len <= limit - pos else { return nil }
        var value = UInt64(first & ~mask)
        var allOnes = value == UInt64(mask - 1)
        for i in 1 ..< len {
            let byte = b[pos + i]
            if byte != 0xFF { allOnes = false }
            value = (value << 8) | UInt64(byte)
        }
        return (allOnes ? nil : value, len)
    }

    private static func nextElement(_ b: [UInt8], at pos: Int, limit: Int) -> (id: UInt32, range: Range<Int>, next: Int)? {
        guard let elID = readElementID(b, at: pos, limit: limit),
              let elSize = readVINTSize(b, at: pos + elID.length, limit: limit),
              let len = elSize.size else {
            return nil
        }
        let start = pos + elID.length + elSize.length
        guard start <= limit, len <= UInt64(limit - start) else { return nil }
        let end = start + Int(len)
        return (elID.id, start ..< end, end)
    }

    private static func parseSegment(_ source: MediaByteSource, wantTags: Bool) -> ParsedSegment? {
        guard source.head.count >= 12,
              let ebml = readElementID(source.head, at: 0, limit: source.head.count), ebml.id == idEBML,
              let ebmlSize = readVINTSize(source.head, at: ebml.length, limit: source.head.count), let ebmlPayload = ebmlSize.size else {
            return nil
        }
        let ebmlHeaderLen = UInt64(ebml.length + ebmlSize.length)
        guard ebmlHeaderLen <= source.length, ebmlPayload <= source.length - ebmlHeaderLen else { return nil }
        var offset = ebmlHeaderLen + ebmlPayload
        guard offset <= source.length, source.length - offset >= 12,
              let segHdr = source.read(offset: offset, count: 16),
              let segID = readElementID(segHdr, at: 0, limit: segHdr.count), segID.id == idSegment,
              let segSize = readVINTSize(segHdr, at: segID.length, limit: segHdr.count) else {
            return nil
        }
        let segHdrLen = UInt64(segID.length + segSize.length)
        guard segHdrLen <= source.length - offset else { return nil }
        offset += segHdrLen
        let segmentEnd: UInt64
        if let known = segSize.size, known <= source.length - offset {
            segmentEnd = offset + known
        } else {
            segmentEnd = source.length
        }
        var parsed = ParsedSegment()
        var sawInfo = false
        var sawTracks = false
        var sawTags = false
        for _ in 0 ..< maximumTopElements {
            guard offset <= segmentEnd, segmentEnd - offset >= 2, let hdr = source.read(offset: offset, count: 16) else { break }
            guard let elID = readElementID(hdr, at: 0, limit: hdr.count),
                  let elSize = readVINTSize(hdr, at: elID.length, limit: hdr.count) else { break }
            let hdrLen = UInt64(elID.length + elSize.length)
            guard hdrLen <= segmentEnd - offset else { break }
            let payloadOffset = offset + hdrLen
            guard let payloadLen = elSize.size, payloadLen <= segmentEnd - payloadOffset else { break }
            let nextOffset = payloadOffset + payloadLen
            if elID.id == idInfo && !sawInfo && payloadLen <= UInt64(maximumSectionBytes) {
                sawInfo = true
                if let section = source.read(offset: payloadOffset, count: Int(payloadLen)) {
                    parsed.duration = parseInfo(section)
                }
            } else if elID.id == idTracks && !sawTracks && payloadLen <= UInt64(maximumSectionBytes) {
                sawTracks = true
                if let section = source.read(offset: payloadOffset, count: Int(payloadLen)) {
                    parseTracks(section, into: &parsed)
                }
            } else if elID.id == idTags && wantTags && !sawTags && payloadLen <= UInt64(maximumSectionBytes) {
                sawTags = true
                if let section = source.read(offset: payloadOffset, count: Int(payloadLen)) {
                    parseTags(section, into: &parsed)
                }
            } else if elID.id == idCluster && sawInfo && sawTracks && !wantTags {
                break
            }
            offset = nextOffset
            if sawInfo && sawTracks && (!wantTags || sawTags) { break }
        }
        guard sawInfo || sawTracks || sawTags else { return nil }
        return parsed
    }

    private static func readUnsigned(_ b: [UInt8], range: Range<Int>) -> UInt64? {
        guard range.count >= 1, range.count <= 8 else { return nil }
        var v: UInt64 = 0
        for i in range {
            v = (v << 8) | UInt64(b[i])
        }
        return v
    }

    private static func parseInfo(_ b: [UInt8]) -> Double {
        var scale: UInt64 = 1_000_000
        var rawDuration: Double = 0
        var pos = 0
        var steps = 0
        while pos < b.count && steps < maximumNestedElements {
            steps += 1
            guard let el = nextElement(b, at: pos, limit: b.count) else { break }
            pos = el.next
            if el.id == idTimestampScale, let s = readUnsigned(b, range: el.range), s > 0 {
                scale = s
            } else if el.id == idDuration {
                if el.range.count == 4 {
                    rawDuration = Double(Float(bitPattern: MediaBytes.u32BE(b, el.range.lowerBound)))
                } else if el.range.count == 8 {
                    rawDuration = Double(bitPattern: MediaBytes.u64BE(b, el.range.lowerBound))
                }
            }
        }
        guard rawDuration.isFinite, rawDuration > 0 else { return 0 }
        return rawDuration * Double(scale) / 1_000_000_000.0
    }

    private static func parseTracks(_ b: [UInt8], into parsed: inout ParsedSegment) {
        var pos = 0
        var steps = 0
        while pos < b.count && steps < maximumNestedElements {
            steps += 1
            guard let el = nextElement(b, at: pos, limit: b.count) else { break }
            pos = el.next
            if el.id == idTrackEntry {
                parseTrackEntry(b, range: el.range, steps: &steps, into: &parsed)
            }
        }
    }

    private static func parseTrackEntry(_ b: [UInt8], range: Range<Int>, steps: inout Int, into parsed: inout ParsedSegment) {
        var trackType: UInt64 = 0
        var pixelWidth: UInt64 = 0
        var pixelHeight: UInt64 = 0
        var displayWidth: UInt64 = 0
        var displayHeight: UInt64 = 0
        var pos = range.lowerBound
        while pos < range.upperBound && steps < maximumNestedElements {
            steps += 1
            guard let el = nextElement(b, at: pos, limit: range.upperBound) else { break }
            pos = el.next
            if el.id == idTrackType, let t = readUnsigned(b, range: el.range) {
                trackType = t
            } else if el.id == idVideo {
                var vPos = el.range.lowerBound
                while vPos < el.range.upperBound && steps < maximumNestedElements {
                    steps += 1
                    guard let vEl = nextElement(b, at: vPos, limit: el.range.upperBound) else { break }
                    vPos = vEl.next
                    switch vEl.id {
                    case idPixelWidth: pixelWidth = readUnsigned(b, range: vEl.range) ?? 0
                    case idPixelHeight: pixelHeight = readUnsigned(b, range: vEl.range) ?? 0
                    case idDisplayWidth: displayWidth = readUnsigned(b, range: vEl.range) ?? 0
                    case idDisplayHeight: displayHeight = readUnsigned(b, range: vEl.range) ?? 0
                    default: continue
                    }
                }
            }
        }
        if trackType == 1, parsed.videoSize == nil {
            let w = pixelWidth > 0 ? pixelWidth : displayWidth
            let h = pixelHeight > 0 ? pixelHeight : displayHeight
            if w > 0 && h > 0 && w <= 1 << 20 && h <= 1 << 20 {
                parsed.videoSize = CGSize(width: Double(w), height: Double(h))
            }
        } else if trackType == 2 {
            parsed.hasAudio = true
        }
    }

    private static func parseTags(_ b: [UInt8], into parsed: inout ParsedSegment) {
        var pos = 0
        var steps = 0
        while pos < b.count && steps < maximumNestedElements {
            steps += 1
            guard let el = nextElement(b, at: pos, limit: b.count) else { break }
            pos = el.next
            if el.id == idTag {
                var tPos = el.range.lowerBound
                while tPos < el.range.upperBound && steps < maximumNestedElements {
                    steps += 1
                    guard let sEl = nextElement(b, at: tPos, limit: el.range.upperBound) else { break }
                    tPos = sEl.next
                    if sEl.id == idSimpleTag {
                        parseSimpleTag(b, range: sEl.range, steps: &steps, into: &parsed)
                    }
                }
            }
        }
    }

    private static func parseSimpleTag(_ b: [UInt8], range: Range<Int>, steps: inout Int, into parsed: inout ParsedSegment) {
        var name = ""
        var value = ""
        var pos = range.lowerBound
        while pos < range.upperBound && steps < maximumNestedElements {
            steps += 1
            guard let el = nextElement(b, at: pos, limit: range.upperBound) else { break }
            pos = el.next
            if el.id == idTagName {
                name = String(decoding: MediaBytes.trimTrailingNuls(b[el.range]), as: UTF8.self).uppercased()
            } else if el.id == idTagString {
                value = String(decoding: MediaBytes.trimTrailingNuls(b[el.range]), as: UTF8.self)
            }
        }
        guard !value.isEmpty else { return }
        switch name {
        case "TITLE":
            if parsed.title.isEmpty { parsed.title = value }
        case "ARTIST":
            if parsed.performer.isEmpty { parsed.performer = value }
        case "ALBUMARTIST", "COMPOSER":
            if parsed.fallbackPerformer.isEmpty { parsed.fallbackPerformer = value }
        default:
            break
        }
    }
}
