import Foundation
import PlatformServices
import XCTest

final class PortableMediaFilesTests: XCTestCase {
    private let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("portable-media-files-\(UUID().uuidString)")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func writeFixture(_ name: String, bytes: [UInt8]) throws -> String {
        let url = tempRoot.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url.path
    }

    private func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    private func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    private func be24(_ v: UInt32) -> [UInt8] { [UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)] }
    private func be64(_ v: UInt64) -> [UInt8] { be32(UInt32(v >> 32)) + be32(UInt32(v & 0xFFFF_FFFF)) }
    private func le64(_ v: UInt64) -> [UInt8] { le32(UInt32(v & 0xFFFF_FFFF)) + le32(UInt32(v >> 32)) }

    private func synchsafe(_ v: Int) -> [UInt8] {
        [UInt8((v >> 21) & 0x7F), UInt8((v >> 14) & 0x7F), UInt8((v >> 7) & 0x7F), UInt8(v & 0x7F)]
    }

    private func box(_ type: [UInt8], _ payload: [UInt8]) -> [UInt8] {
        be32(UInt32(8 + payload.count)) + type + payload
    }

    private func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        box(Array(type.utf8), payload)
    }

    private func ilstItem(_ tag: [UInt8], type: UInt32, value: [UInt8]) -> [UInt8] {
        let dataBox = box("data", be32(type) + be32(0) + value)
        return box(tag, dataBox)
    }

    private func makeMvhd(version: UInt8 = 0, timescale: UInt32, duration: UInt64) -> [UInt8] {
        if version == 1 {
            var payload = [UInt8](repeating: 0, count: 32)
            payload[0] = 1
            payload.replaceSubrange(20 ..< 24, with: be32(timescale))
            payload.replaceSubrange(24 ..< 32, with: be64(duration))
            return box("mvhd", payload)
        }
        var payload = [UInt8](repeating: 0, count: 20)
        payload.replaceSubrange(12 ..< 16, with: be32(timescale))
        payload.replaceSubrange(16 ..< 20, with: be32(UInt32(duration)))
        return box("mvhd", payload)
    }

    private func makeTkhd(width: UInt32, height: UInt32, matrix: (Int32, Int32, Int32, Int32) = (0x0001_0000, 0, 0, 0x0001_0000)) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 84)
        payload.replaceSubrange(40 ..< 44, with: be32(UInt32(bitPattern: matrix.0)))
        payload.replaceSubrange(44 ..< 48, with: be32(UInt32(bitPattern: matrix.1)))
        payload.replaceSubrange(52 ..< 56, with: be32(UInt32(bitPattern: matrix.2)))
        payload.replaceSubrange(56 ..< 60, with: be32(UInt32(bitPattern: matrix.3)))
        payload.replaceSubrange(76 ..< 80, with: be32(width << 16))
        payload.replaceSubrange(80 ..< 84, with: be32(height << 16))
        return box("tkhd", payload)
    }

    private func makeHdlr(_ handler: String) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 24)
        payload.replaceSubrange(8 ..< 12, with: Array(handler.utf8))
        return box("hdlr", payload)
    }

    private func makeMdhd(timescale: UInt32, duration: UInt32) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 20)
        payload.replaceSubrange(12 ..< 16, with: be32(timescale))
        payload.replaceSubrange(16 ..< 20, with: be32(duration))
        return box("mdhd", payload)
    }

    private func makeMP4(
        duration: UInt64 = 12_500,
        timescale: UInt32 = 1000,
        mvhdVersion: UInt8 = 0,
        videoSize: (UInt32, UInt32)? = (1920, 1080),
        matrix: (Int32, Int32, Int32, Int32) = (0x0001_0000, 0, 0, 0x0001_0000),
        hasAudio: Bool = true,
        title: String? = nil,
        artist: String? = nil,
        albumArtist: String? = nil,
        artwork: [UInt8]? = nil,
        rawQuickTimeMeta: Bool = false
    ) -> [UInt8] {
        let ftyp = box("ftyp", Array("isom".utf8) + be32(0) + Array("isommp42".utf8))
        var moovChildren = makeMvhd(version: mvhdVersion, timescale: timescale, duration: duration)
        if let videoSize {
            let tkhd = makeTkhd(width: videoSize.0, height: videoSize.1, matrix: matrix)
            let mdia = box("mdia", makeMdhd(timescale: timescale, duration: UInt32(min(duration, UInt64(UInt32.max - 1)))) + makeHdlr("vide"))
            moovChildren += box("trak", tkhd + mdia)
        }
        if hasAudio {
            let tkhd = makeTkhd(width: 0, height: 0)
            let mdia = box("mdia", makeMdhd(timescale: 44100, duration: 44100 * 5) + makeHdlr("soun"))
            moovChildren += box("trak", tkhd + mdia)
        }
        var ilstPayload: [UInt8] = []
        if let title {
            ilstPayload += ilstItem([0xA9, 0x6E, 0x61, 0x6D], type: 1, value: Array(title.utf8))
        }
        if let artist {
            ilstPayload += ilstItem([0xA9, 0x41, 0x52, 0x54], type: 1, value: Array(artist.utf8))
        }
        if let albumArtist {
            ilstPayload += ilstItem(Array("aART".utf8), type: 1, value: Array(albumArtist.utf8))
        }
        if let artwork {
            ilstPayload += ilstItem(Array("covr".utf8), type: 13, value: artwork)
        }
        if !ilstPayload.isEmpty {
            let metaInner = makeHdlr("mdir") + box("ilst", ilstPayload)
            let meta = box("meta", (rawQuickTimeMeta ? [] : [0, 0, 0, 0]) + metaInner)
            moovChildren += box("udta", meta)
        }
        let mdat = box("mdat", [UInt8](repeating: 0xAA, count: 64))
        return ftyp + mdat + box("moov", moovChildren)
    }

    private func makeID3v2Frame(_ id: String, body: [UInt8], version: UInt8 = 3, flags: UInt16 = 0) -> [UInt8] {
        let sizeBytes = version == 4 ? synchsafe(body.count) : be32(UInt32(body.count))
        return Array(id.utf8) + sizeBytes + be16(flags) + body
    }

    private func makeMPEG1Layer3Frame(bitrateIndex: UInt8 = 9, sampleRateIndex: UInt8 = 0, xingFrames: UInt32? = nil) -> [UInt8] {
        var frame = [UInt8](repeating: 0, count: 417)
        frame[0] = 0xFF
        frame[1] = 0xFB
        frame[2] = (bitrateIndex << 4) | (sampleRateIndex << 2)
        frame[3] = 0x00
        if let xingFrames {
            let off = 36
            frame.replaceSubrange(off ..< off + 4, with: Array("Xing".utf8))
            frame.replaceSubrange(off + 4 ..< off + 8, with: be32(1))
            frame.replaceSubrange(off + 8 ..< off + 12, with: be32(xingFrames))
        }
        return frame
    }

    private func makeFLAC(sampleRate: Int, totalSamples: UInt64, comments: [(String, String)], pictures: [(UInt32, [UInt8])]) -> [UInt8] {
        var out = Array("fLaC".utf8)
        var streamInfo = [UInt8](repeating: 0, count: 34)
        streamInfo[10] = UInt8((sampleRate >> 12) & 0xFF)
        streamInfo[11] = UInt8((sampleRate >> 4) & 0xFF)
        streamInfo[12] = UInt8((sampleRate & 0x0F) << 4)
        streamInfo[13] = UInt8((totalSamples >> 32) & 0x0F)
        streamInfo[14] = UInt8((totalSamples >> 24) & 0xFF)
        streamInfo[15] = UInt8((totalSamples >> 16) & 0xFF)
        streamInfo[16] = UInt8((totalSamples >> 8) & 0xFF)
        streamInfo[17] = UInt8(totalSamples & 0xFF)

        var blocks: [(UInt8, [UInt8])] = [(0, streamInfo)]
        if !comments.isEmpty {
            let vendor = Array("test".utf8)
            var vc = le32(UInt32(vendor.count)) + vendor + le32(UInt32(comments.count))
            for (k, v) in comments {
                let entry = Array("\(k)=\(v)".utf8)
                vc += le32(UInt32(entry.count)) + entry
            }
            blocks.append((4, vc))
        }
        for (picType, data) in pictures {
            let mime = Array("image/png".utf8)
            var pb = be32(picType) + be32(UInt32(mime.count)) + mime + be32(0)
            pb += be32(1) + be32(1) + be32(32) + be32(0) + be32(UInt32(data.count)) + data
            blocks.append((6, pb))
        }
        for (idx, block) in blocks.enumerated() {
            let flag: UInt8 = idx == blocks.count - 1 ? 0x80 : 0x00
            out.append(flag | block.0)
            out += be24(UInt32(block.1.count))
            out += block.1
        }
        return out
    }

    private func makeOggPage(serial: UInt32, sequence: UInt32, granule: UInt64, packets: [[UInt8]]) -> [UInt8] {
        var lace: [UInt8] = []
        var body: [UInt8] = []
        for pkt in packets {
            var remaining = pkt.count
            while remaining >= 255 {
                lace.append(255)
                remaining -= 255
            }
            lace.append(UInt8(remaining))
            body += pkt
        }
        var hdr = Array("OggS".utf8)
        hdr.append(0)
        hdr.append(0)
        hdr += le64(granule)
        hdr += le32(serial)
        hdr += le32(sequence)
        hdr += le32(0)
        hdr.append(UInt8(lace.count))
        return hdr + lace + body
    }

    private func makeWAV(sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16, durationSeconds: Double, title: String?, artist: String?, id3: [UInt8]? = nil) -> [UInt8] {
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = sampleRate * UInt32(blockAlign)
        let dataBytes = Int(Double(byteRate) * durationSeconds)
        var body = Array("WAVE".utf8)
        let fmt = le16(1) + le16(channels) + le32(sampleRate) + le32(byteRate) + le16(blockAlign) + le16(bitsPerSample)
        body += Array("fmt ".utf8) + le32(UInt32(fmt.count)) + fmt
        body += Array("data".utf8) + le32(UInt32(dataBytes)) + [UInt8](repeating: 0, count: dataBytes)
        if title != nil || artist != nil {
            var info = Array("INFO".utf8)
            if let title {
                let raw = Array(title.utf8) + [0]
                info += Array("INAM".utf8) + le32(UInt32(raw.count)) + raw
                if raw.count % 2 == 1 { info.append(0) }
            }
            if let artist {
                let raw = Array(artist.utf8) + [0]
                info += Array("IART".utf8) + le32(UInt32(raw.count)) + raw
                if raw.count % 2 == 1 { info.append(0) }
            }
            body += Array("LIST".utf8) + le32(UInt32(info.count)) + info
            if info.count % 2 == 1 { body.append(0) }
        }
        if let id3 {
            body += Array("id3 ".utf8) + le32(UInt32(id3.count)) + id3
            if id3.count % 2 == 1 { body.append(0) }
        }
        return Array("RIFF".utf8) + le32(UInt32(body.count)) + body
    }

    private func ebmlVint(_ value: Int) -> [UInt8] {
        if value < 0x7F { return [UInt8(0x80 | value)] }
        if value < 0x3FFF { return [UInt8(0x40 | (value >> 8)), UInt8(value & 0xFF)] }
        return [UInt8(0x20 | (value >> 16)), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private func ebmlElem(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] {
        id + ebmlVint(payload.count) + payload
    }

    private func makeWebM(width: UInt16, height: UInt16, durationMs: Double, hasAudio: Bool, title: String? = nil, artist: String? = nil) -> [UInt8] {
        let ebml = ebmlElem([0x1A, 0x45, 0xDF, 0xA3], ebmlElem([0x42, 0x82], Array("webm".utf8)))
        let durBits = durationMs.bitPattern
        let info = ebmlElem([0x15, 0x49, 0xA9, 0x66],
                            ebmlElem([0x2A, 0xD7, 0xB1], be32(1_000_000)) + ebmlElem([0x44, 0x89], be64(durBits)))
        var trackEntries: [UInt8] = []
        if width > 0 && height > 0 {
            let videoElem = ebmlElem([0xE0], ebmlElem([0xB0], be16(width)) + ebmlElem([0xBA], be16(height)))
            trackEntries += ebmlElem([0xAE], ebmlElem([0x83], [1]) + videoElem)
        }
        if hasAudio {
            trackEntries += ebmlElem([0xAE], ebmlElem([0x83], [2]))
        }
        let tracks = ebmlElem([0x16, 0x54, 0xAE, 0x6B], trackEntries)
        var segBody = info + tracks
        if title != nil || artist != nil {
            var simpleTags: [UInt8] = []
            if let title {
                simpleTags += ebmlElem([0x67, 0xC8], ebmlElem([0x45, 0xA3], Array("TITLE".utf8)) + ebmlElem([0x44, 0x87], Array(title.utf8)))
            }
            if let artist {
                simpleTags += ebmlElem([0x67, 0xC8], ebmlElem([0x45, 0xA3], Array("ARTIST".utf8)) + ebmlElem([0x44, 0x87], Array(artist.utf8)))
            }
            segBody += ebmlElem([0x12, 0x54, 0xC3, 0x67], ebmlElem([0x73, 0x73], simpleTags))
        }
        return ebml + ebmlElem([0x18, 0x53, 0x80, 0x67], segBody)
    }

    private final class FakeVideoMedia: PlatformVideoMedia {
        var previewCalls: [(path: String, ext: String, maxSize: CGSize)] = []
        var sizeCalls: [String] = []
        var previewResult: PlatformImage?
        var sizeResult: (size: CGSize, duration: Double)?

        func sizeAndDuration(path: String) -> (size: CGSize, duration: Double)? {
            sizeCalls.append(path)
            return sizeResult
        }

        func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
            previewCalls.append((path, pathExtension, maximumSize))
            return previewResult
        }

        func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? { nil }
        func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter? { nil }
        func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? { nil }
    }

    func testMP4AndM4AMetadataRotationAndArtwork() throws {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9]
        let mp4Path = try writeFixture("clip.mp4", bytes: makeMP4(
            duration: 90_000 * 12,
            timescale: 90_000,
            mvhdVersion: 1,
            videoSize: (1920, 1080),
            matrix: (0, 0x0001_0000, -0x0001_0000, 0),
            hasAudio: true,
            title: "Sunset",
            artist: "Alice",
            artwork: jpeg
        ))
        let media = PortableMediaFiles()
        let video = try XCTUnwrap(media.video(path: mp4Path))
        XCTAssertEqual(video.duration, 12.0, accuracy: 0.001)
        XCTAssertEqual(video.size, CGSize(width: 1080, height: 1920))
        XCTAssertTrue(video.hasAudio)

        let audio = media.audio(path: mp4Path)
        XCTAssertEqual(audio.duration, 12.0, accuracy: 0.001)
        XCTAssertEqual(audio.title, "Sunset")
        XCTAssertEqual(audio.performer, "Alice")
        XCTAssertEqual(media.artwork(path: mp4Path), Data(jpeg))

        let m4aPath = try writeFixture("song.m4a", bytes: makeMP4(
            duration: 44100 * 3,
            timescale: 44100,
            videoSize: nil,
            hasAudio: true,
            title: "Ballad",
            artist: nil,
            albumArtist: "Orchestra",
            artwork: jpeg,
            rawQuickTimeMeta: true
        ))
        XCTAssertNil(media.video(path: m4aPath))
        XCTAssertEqual(media.audio(path: m4aPath), PlatformAudioFile(duration: 3.0, title: "Ballad", performer: "Orchestra"))
        XCTAssertEqual(media.artwork(path: m4aPath), Data(jpeg))
    }

    func testMP4SkipsGiantMdatWithoutReadingIt() throws {
        let virtualMdatSize: UInt64 = 4_000_000_000
        let ftyp = box("ftyp", Array("isom".utf8) + be32(0) + Array("isom".utf8))
        let mdatHeader = be32(1) + Array("mdat".utf8) + be64(virtualMdatSize)
        let moov = box("moov", makeMvhd(timescale: 1000, duration: 42_000) + box("trak", makeTkhd(width: 1280, height: 720) + box("mdia", makeHdlr("vide"))))
        let totalLength = UInt64(ftyp.count) + virtualMdatSize + UInt64(moov.count)
        let moovStart = UInt64(ftyp.count) + virtualMdatSize

        var bytesRead = 0
        let media = PortableMediaFiles(readRange: { _, rangeFn in
            let range = rangeFn(totalLength)
            bytesRead += range.count
            var out = [UInt8](repeating: 0, count: range.count)
            for idx in 0 ..< range.count {
                let pos = range.lowerBound + UInt64(idx)
                if pos < UInt64(ftyp.count) {
                    out[idx] = ftyp[Int(pos)]
                } else if pos < UInt64(ftyp.count + mdatHeader.count) {
                    out[idx] = mdatHeader[Int(pos) - ftyp.count]
                } else if pos >= moovStart && pos < totalLength {
                    out[idx] = moov[Int(pos - moovStart)]
                }
            }
            return (out, totalLength)
        })

        let video = try XCTUnwrap(media.video(path: "/virtual/huge.mp4"))
        XCTAssertEqual(video.duration, 42.0, accuracy: 0.001)
        XCTAssertEqual(video.size, CGSize(width: 1280, height: 720))
        XCTAssertFalse(video.hasAudio)
        XCTAssertLessThan(bytesRead, 128 << 10)
    }

    func testMP3ID3v2v1ArtworkAndXingAndCBRDuration() throws {
        let coverFront: [UInt8] = [0xFF, 0xD8, 0xFF, 0xD9]
        let coverOther: [UInt8] = [0x89, 0x50, 0x4E, 0x47]
        let titleUTF16LE: [UInt8] = [1, 0xFF, 0xFE, 0x48, 0x00, 0x69, 0x00, 0x00, 0x00]
        let artistUTF8: [UInt8] = [3] + Array("Bänd".utf8)
        let apicOther: [UInt8] = [0] + Array("image/png".utf8) + [0, 0x04, 0] + coverOther
        let apicFront: [UInt8] = [0] + Array("image/jpeg".utf8) + [0, 0x03] + Array("cover".utf8) + [0] + coverFront
        let frames = makeID3v2Frame("TIT2", body: titleUTF16LE)
            + makeID3v2Frame("TPE1", body: artistUTF8)
            + makeID3v2Frame("APIC", body: apicOther)
            + makeID3v2Frame("APIC", body: apicFront)
        let id3 = Array("ID3".utf8) + [3, 0, 0] + synchsafe(frames.count) + frames
        let xingFrame = makeMPEG1Layer3Frame(xingFrames: 100)
        let pathVBR = try writeFixture("vbr.mp3", bytes: id3 + xingFrame)

        let media = PortableMediaFiles()
        let vbrAudio = media.audio(path: pathVBR)
        XCTAssertEqual(vbrAudio.title, "Hi")
        XCTAssertEqual(vbrAudio.performer, "Bänd")
        XCTAssertEqual(vbrAudio.duration, 100.0 * 1152.0 / 44100.0, accuracy: 0.001)
        XCTAssertEqual(media.artwork(path: pathVBR), Data(coverFront))

        let cbrFrame = makeMPEG1Layer3Frame(xingFrames: nil)
        var cbrBytes: [UInt8] = []
        for _ in 0 ..< 20 { cbrBytes += cbrFrame }
        var id3v1 = [UInt8](repeating: 0, count: 128)
        id3v1.replaceSubrange(0 ..< 3, with: Array("TAG".utf8))
        id3v1.replaceSubrange(3 ..< 11, with: Array("Old Song".utf8))
        id3v1.replaceSubrange(33 ..< 41, with: Array("Old Band".utf8))
        let pathCBR = try writeFixture("cbr.mp3", bytes: cbrBytes + id3v1)
        let cbrAudio = media.audio(path: pathCBR)
        XCTAssertEqual(cbrAudio.title, "Old Song")
        XCTAssertEqual(cbrAudio.performer, "Old Band")
        XCTAssertEqual(cbrAudio.duration, Double(cbrBytes.count) * 8.0 / 128_000.0, accuracy: 0.01)
    }

    func testFLACAndLeadingID3AndOggOpusAndVorbisAndWAV() throws {
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let flacPath = try writeFixture("track.flac", bytes: makeFLAC(
            sampleRate: 48_000,
            totalSamples: 48_000 * 7,
            comments: [("title", "Crystal"), ("artist", "Echo")],
            pictures: [(3, png)]
        ))
        let media = PortableMediaFiles()
        XCTAssertEqual(media.audio(path: flacPath), PlatformAudioFile(duration: 7.0, title: "Crystal", performer: "Echo"))
        XCTAssertEqual(media.artwork(path: flacPath), Data(png))

        var picBlock = be32(3) + be32(9) + Array("image/png".utf8) + be32(0) + be32(1) + be32(1) + be32(32) + be32(0) + be32(UInt32(png.count)) + png
        let picBase64 = Data(picBlock).base64EncodedString()
        picBlock.removeAll()
        var opusHead = Array("OpusHead".utf8) + [1, 2] + le16(312) + le32(48000) + le16(0) + [0]
        let vendor = Array("libopus".utf8)
        let c1 = Array("TITLE=Voice Note".utf8)
        let c2 = Array("ALBUMARTIST=Speaker".utf8)
        let c3 = Array("METADATA_BLOCK_PICTURE=\(picBase64)".utf8)
        let opusTags = Array("OpusTags".utf8) + le32(UInt32(vendor.count)) + vendor + le32(3)
            + le32(UInt32(c1.count)) + c1 + le32(UInt32(c2.count)) + c2 + le32(UInt32(c3.count)) + c3
        let oggBytes = makeOggPage(serial: 77, sequence: 0, granule: 0, packets: [opusHead])
            + makeOggPage(serial: 77, sequence: 1, granule: 0, packets: [opusTags])
            + makeOggPage(serial: 77, sequence: 2, granule: 48000 * 4 + 312, packets: [[1, 2, 3, 4]])
        opusHead.removeAll()
        let opusPath = try writeFixture("note.ogg", bytes: oggBytes)
        XCTAssertEqual(media.audio(path: opusPath), PlatformAudioFile(duration: 4.0, title: "Voice Note", performer: "Speaker"))
        XCTAssertEqual(media.artwork(path: opusPath), Data(png))

        let id3CoverFrame = makeID3v2Frame("APIC", body: [0] + Array("image/png".utf8) + [0, 3, 0] + png)
        let embeddedID3 = Array("ID3".utf8) + [3, 0, 0] + synchsafe(id3CoverFrame.count) + id3CoverFrame
        let wavPath = try writeFixture("tone.wav", bytes: makeWAV(
            sampleRate: 44100,
            channels: 2,
            bitsPerSample: 16,
            durationSeconds: 0.25,
            title: "Chime",
            artist: "Synth",
            id3: embeddedID3
        ))
        let wavAudio = media.audio(path: wavPath)
        XCTAssertEqual(wavAudio.duration, 0.25, accuracy: 0.005)
        XCTAssertEqual(wavAudio.title, "Chime")
        XCTAssertEqual(wavAudio.performer, "Synth")
        XCTAssertEqual(media.artwork(path: wavPath), Data(png))
    }

    func testWebMVideoAndAudioMetadata() throws {
        let webmPath = try writeFixture("movie.webm", bytes: makeWebM(
            width: 854,
            height: 480,
            durationMs: 15_500.0,
            hasAudio: true,
            title: "Demo",
            artist: "Maker"
        ))
        let media = PortableMediaFiles()
        let video = try XCTUnwrap(media.video(path: webmPath))
        XCTAssertEqual(video.duration, 15.5, accuracy: 0.001)
        XCTAssertEqual(video.size, CGSize(width: 854, height: 480))
        XCTAssertTrue(video.hasAudio)
        XCTAssertEqual(media.audio(path: webmPath), PlatformAudioFile(duration: 15.5, title: "Demo", performer: "Maker"))
    }

    func testFirstFrameAndUnknownVideoDelegateToVideoMedia() throws {
        let fake = FakeVideoMedia()
        let pixelImage = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16))))
        fake.previewResult = pixelImage
        fake.sizeResult = (CGSize(width: 640.9, height: 360.2), 8.5)

        let media = PortableMediaFiles(videoMedia: { fake })
        let unknownPath = try writeFixture("clip.avi", bytes: Array("RIFF\u{04}\u{00}\u{00}\u{00}AVI ".utf8))

        let frame = media.firstFrame(path: unknownPath, maximumSize: CGSize(width: 320, height: 320))
        XCTAssertNotNil(frame)
        XCTAssertEqual(fake.previewCalls.count, 1)
        XCTAssertEqual(fake.previewCalls[0].ext, "avi")
        XCTAssertEqual(fake.previewCalls[0].maxSize, CGSize(width: 320, height: 320))
        XCTAssertNil(media.firstFrame(path: unknownPath, maximumSize: CGSize(width: 0, height: 320)))

        let video = try XCTUnwrap(media.video(path: unknownPath))
        XCTAssertEqual(video.size, CGSize(width: 640, height: 360))
        XCTAssertEqual(video.duration, 8.5, accuracy: 0.001)
        XCTAssertEqual(fake.sizeCalls, [unknownPath])

        let audioOnlyPath = try writeFixture("audio-only.mp3", bytes: makeMPEG1Layer3Frame(xingFrames: 10))
        XCTAssertNil(media.video(path: audioOnlyPath))
        XCTAssertEqual(fake.sizeCalls, [unknownPath])
    }

    func testID3v22ID3v24UnsyncVBRIAndOggVorbisAndFLACWithID3() throws {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0xFF, 0xD9]
        let tt2Body: [UInt8] = [0] + Array("Retro".utf8)
        let tp1Body: [UInt8] = [0] + Array("Synth".utf8)
        let picBody: [UInt8] = [0] + Array("JPG".utf8) + [3, 0] + jpeg
        let v22Frames = Array("TT2".utf8) + be24(UInt32(tt2Body.count)) + tt2Body
            + Array("TP1".utf8) + be24(UInt32(tp1Body.count)) + tp1Body
            + Array("PIC".utf8) + be24(UInt32(picBody.count)) + picBody
        let v22Tag = Array("ID3".utf8) + [2, 0, 0] + synchsafe(v22Frames.count) + v22Frames
        var vbriFrame = makeMPEG1Layer3Frame(xingFrames: nil)
        vbriFrame.replaceSubrange(36 ..< 40, with: Array("VBRI".utf8))
        vbriFrame.replaceSubrange(50 ..< 54, with: be32(50))
        let v22Path = try writeFixture("v22.mp3", bytes: v22Tag + vbriFrame)

        let media = PortableMediaFiles()
        let v22Audio = media.audio(path: v22Path)
        XCTAssertEqual(v22Audio.title, "Retro")
        XCTAssertEqual(v22Audio.performer, "Synth")
        XCTAssertEqual(v22Audio.duration, 50.0 * 1152.0 / 44100.0, accuracy: 0.001)
        XCTAssertEqual(media.artwork(path: v22Path), Data(jpeg))

        let unsyncedArt: [UInt8] = [0xFF, 0x00, 0xD8, 0xFF, 0x00, 0xD9]
        let apicPayload: [UInt8] = [0] + Array("image/jpeg".utf8) + [0, 3, 0] + unsyncedArt
        let v24Body = synchsafe(apicPayload.count) + apicPayload
        let v24Frame = makeID3v2Frame("APIC", body: v24Body, version: 4, flags: 0x0003)
            + makeID3v2Frame("TIT2", body: [2, 0x00, 0x4F, 0x00, 0x4B], version: 4)
        let v24Tag = Array("ID3".utf8) + [4, 0, 0] + synchsafe(v24Frame.count) + v24Frame
        let flacWithID3Path = try writeFixture("tagged.flac", bytes: v24Tag + makeFLAC(
            sampleRate: 44100,
            totalSamples: 44100 * 2,
            comments: [("COMPOSER", "Bach")],
            pictures: []
        ))
        XCTAssertEqual(media.audio(path: flacWithID3Path), PlatformAudioFile(duration: 2.0, title: "OK", performer: "Bach"))
        XCTAssertEqual(media.artwork(path: flacWithID3Path), Data([0xFF, 0xD8, 0xFF, 0xD9]))

        var vorbisIdent = [UInt8](repeating: 0, count: 30)
        vorbisIdent.replaceSubrange(0 ..< 7, with: [0x01] + Array("vorbis".utf8))
        vorbisIdent.replaceSubrange(12 ..< 16, with: le32(44100))
        let vendor = Array("vorbis".utf8)
        let vt = Array("TITLE=Forest".utf8)
        let va = Array("ARTIST=Wind".utf8)
        let vorbisComment = [0x03] + Array("vorbis".utf8) + le32(UInt32(vendor.count)) + vendor + le32(2)
            + le32(UInt32(vt.count)) + vt + le32(UInt32(va.count)) + va
        let vorbisBytes = makeOggPage(serial: 9, sequence: 0, granule: 0, packets: [vorbisIdent])
            + makeOggPage(serial: 9, sequence: 1, granule: 0, packets: [vorbisComment])
            + makeOggPage(serial: 9, sequence: 2, granule: 44100 * 6, packets: [[9, 9]])
        let vorbisPath = try writeFixture("forest.ogg", bytes: vorbisBytes)
        XCTAssertEqual(Platform.headless().mediaFiles.audio(path: vorbisPath), PlatformAudioFile(duration: 6.0, title: "Forest", performer: "Wind"))
    }

    func testMissingEmptyDirectoryAndMalformedFilesFailSafely() throws {
        let media = PortableMediaFiles()
        XCTAssertEqual(media.audio(path: tempRoot.appendingPathComponent("missing.mp3").path), PlatformAudioFile())
        XCTAssertNil(media.artwork(path: tempRoot.appendingPathComponent("missing.mp3").path))
        XCTAssertNil(media.video(path: tempRoot.appendingPathComponent("missing.mp4").path))
        XCTAssertEqual(media.audio(path: tempRoot.path), PlatformAudioFile())
        XCTAssertNil(media.video(path: tempRoot.path))
        XCTAssertEqual(media.audio(path: "bad\0path.mp3"), PlatformAudioFile())

        let emptyPath = try writeFixture("empty.mp3", bytes: [])
        XCTAssertEqual(media.audio(path: emptyPath), PlatformAudioFile())
        XCTAssertNil(media.video(path: emptyPath))

        let seeds: [[UInt8]] = [
            makeMP4(title: "T", artist: "A", artwork: [0xFF, 0xD8, 0xFF, 0xD9]),
            Array("ID3".utf8) + [4, 0, 0x80] + synchsafe(20) + makeID3v2Frame("TIT2", body: [3, 0x41, 0x42], version: 4) + makeMPEG1Layer3Frame(xingFrames: 10),
            makeFLAC(sampleRate: 44100, totalSamples: 44100, comments: [("TITLE", "X")], pictures: [(3, [1, 2, 3, 4])]),
            makeOggPage(serial: 1, sequence: 0, granule: 0, packets: [Array("OpusHead".utf8) + [1, 2, 0, 0, 0x80, 0xBB, 0, 0, 0, 0, 0]]),
            makeWAV(sampleRate: 8000, channels: 1, bitsPerSample: 8, durationSeconds: 0.1, title: "W", artist: "A"),
            makeWebM(width: 320, height: 240, durationMs: 1000, hasAudio: true, title: "V", artist: "B"),
        ]
        var state: UInt64 = 0x517C_C1B7_2722_0A95
        func next(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(truncatingIfNeeded: state >> 33) % bound
        }
        for _ in 0 ..< 10_000 {
            var sample = seeds[next(seeds.count)]
            let mutations = 1 + next(4)
            for _ in 0 ..< mutations where !sample.isEmpty {
                let pos = next(sample.count)
                switch next(3) {
                case 0: sample[pos] = UInt8(next(256))
                case 1: sample[pos] = 0xFF
                default: sample = Array(sample.prefix(max(1, pos)))
                }
            }
            let reader = PortableMediaFiles(readRange: { _, rangeFn in
                let total = UInt64(sample.count)
                let range = rangeFn(total)
                let lower = Int(min(range.lowerBound, total))
                let upper = Int(min(range.upperBound, total))
                return (lower < upper ? Array(sample[lower ..< upper]) : [], total)
            }, videoMedia: { nil })
            let audio = reader.audio(path: "/fuzz/item")
            XCTAssertTrue(audio.duration.isFinite && audio.duration >= 0)
            _ = reader.artwork(path: "/fuzz/item")
            if let video = reader.video(path: "/fuzz/item") {
                XCTAssertTrue(video.duration.isFinite && video.duration >= 0)
                XCTAssertTrue(video.size.width > 0 && video.size.height > 0)
            }
        }
    }
}
