import Foundation

public struct PortableMediaFiles: PlatformMediaFiles {
    public typealias RangeReader = (_ path: String, _ range: (UInt64) -> Range<UInt64>) -> (bytes: [UInt8], length: UInt64)?

    private let readRange: RangeReader
    private let videoMedia: () -> PlatformVideoMedia?

    public init(
        readRange: @escaping RangeReader = { Platform.current.regularFiles.readFile($0, range: $1) },
        videoMedia: @escaping () -> PlatformVideoMedia? = { Platform.current.videoMedia }
    ) {
        self.readRange = readRange
        self.videoMedia = videoMedia
    }

    public func audio(path: String) -> PlatformAudioFile {
        guard let source = MediaByteSource(path: path, readRange: readRange) else { return PlatformAudioFile() }
        guard let parsed = MediaContainerInspector.inspectAudio(source, wantArtwork: false) else { return PlatformAudioFile() }
        let duration = parsed.duration.isFinite && parsed.duration > 0 ? parsed.duration : 0
        return PlatformAudioFile(duration: duration, title: parsed.title, performer: parsed.performer)
    }

    public func artwork(path: String) -> Data? {
        guard let source = MediaByteSource(path: path, readRange: readRange) else { return nil }
        guard let art = MediaContainerInspector.inspectAudio(source, wantArtwork: true)?.artwork, !art.isEmpty else { return nil }
        return art
    }

    public func video(path: String) -> PlatformVideoFile? {
        guard let source = MediaByteSource(path: path, readRange: readRange) else { return nil }
        switch MediaContainerInspector.detect(source.head) {
        case .isoBMFF:
            return ISOBoxMediaReader.inspectVideo(source)
        case .matroska:
            return MatroskaMediaReader.inspectVideo(source)
        case .mp3, .flac, .wav:
            return nil
        case .ogg, nil:
            break
        }
        guard let fallback = videoMedia()?.sizeAndDuration(path: path),
              fallback.size.width.isFinite, fallback.size.height.isFinite,
              fallback.size.width > 0, fallback.size.height > 0 else {
            return nil
        }
        let duration = fallback.duration.isFinite && fallback.duration > 0 ? fallback.duration : 0
        return PlatformVideoFile(
            duration: duration,
            size: CGSize(width: floor(abs(fallback.size.width)), height: floor(abs(fallback.size.height))),
            hasAudio: false
        )
    }

    public func firstFrame(path: String, maximumSize: CGSize) -> PlatformImage? {
        guard !path.isEmpty, !path.utf8.contains(0),
              maximumSize.width.isFinite, maximumSize.height.isFinite,
              maximumSize.width > 0, maximumSize.height > 0,
              let media = videoMedia() else {
            return nil
        }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return media.previewImage(path: path, pathExtension: ext, maximumSize: maximumSize)
    }
}

final class MediaByteSource {
    static let headProbeBytes = 64 << 10
    static let maximumTotalRead = 16 << 20
    static let maximumReadCalls = 256

    let path: String
    let length: UInt64
    let head: [UInt8]
    private let readRange: PortableMediaFiles.RangeReader
    private var totalBytesRead: Int
    private var readCalls: Int

    init?(path: String, readRange: @escaping PortableMediaFiles.RangeReader) {
        guard !path.isEmpty, !path.utf8.contains(0) else { return nil }
        guard let initial = readRange(path, { fileLength in
            let end = min(fileLength, UInt64(Self.headProbeBytes))
            return 0 ..< end
        }), initial.length > 0, !initial.bytes.isEmpty else {
            return nil
        }
        self.path = path
        self.length = initial.length
        self.head = initial.bytes
        self.readRange = readRange
        self.totalBytesRead = initial.bytes.count
        self.readCalls = 1
    }

    func read(offset: UInt64, count: Int) -> [UInt8]? {
        guard count > 0, offset < length else { return nil }
        let available = min(UInt64(count), length - offset)
        guard available > 0, available <= UInt64(Self.maximumTotalRead) else { return nil }
        let wanted = Int(available)
        if offset + available <= UInt64(head.count) {
            let start = Int(offset)
            return Array(head[start ..< start + wanted])
        }
        guard readCalls < Self.maximumReadCalls, totalBytesRead + wanted <= Self.maximumTotalRead else { return nil }
        readCalls += 1
        guard let result = readRange(path, { currentLength in
            guard offset < currentLength else { return 0 ..< 0 }
            let end = min(currentLength, offset + available)
            return offset ..< end
        }) else {
            return nil
        }
        totalBytesRead += result.bytes.count
        return result.bytes.isEmpty ? nil : result.bytes
    }
}

struct MediaAudioMetadata {
    var duration: Double = 0
    var title: String = ""
    var performer: String = ""
    var artwork: Data?
}

enum MediaContainerKind {
    case isoBMFF
    case flac
    case ogg
    case wav
    case matroska
    case mp3
}

enum MediaContainerInspector {
    static func detect(_ head: [UInt8]) -> MediaContainerKind? {
        guard head.count >= 4 else { return nil }
        if head[0] == 0x66, head[1] == 0x4C, head[2] == 0x61, head[3] == 0x43 {
            return .flac
        }
        if head[0] == 0x4F, head[1] == 0x67, head[2] == 0x67, head[3] == 0x53 {
            return .ogg
        }
        if head.count >= 12,
           head[0] == 0x52, head[1] == 0x49, head[2] == 0x46, head[3] == 0x46,
           head[8] == 0x57, head[9] == 0x41, head[10] == 0x56, head[11] == 0x45 {
            return .wav
        }
        if head[0] == 0x1A, head[1] == 0x45, head[2] == 0xDF, head[3] == 0xA3 {
            return .matroska
        }
        if looksLikeISOBMFF(head) {
            return .isoBMFF
        }
        if head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 {
            return .mp3
        }
        if MP3MediaReader.hasLeadingMPEGSync(head) {
            return .mp3
        }
        return nil
    }

    private static func looksLikeISOBMFF(_ head: [UInt8]) -> Bool {
        guard head.count >= 8 else { return false }
        let size = MediaBytes.u32BE(head, 0)
        guard size == 0 || size == 1 || size >= 8 else { return false }
        let box = MediaBytes.fourCC(head, 4)
        switch box {
        case 0x6674_7970, 0x6D6F_6F76, 0x6D64_6174, 0x7769_6465, 0x6672_6565, 0x736B_6970, 0x706E_6F74, 0x7575_6964, 0x7374_7970:
            return true
        default:
            return false
        }
    }

    static func inspectAudio(_ source: MediaByteSource, wantArtwork: Bool) -> MediaAudioMetadata? {
        guard let kind = detect(source.head) else { return nil }
        switch kind {
        case .isoBMFF:
            return ISOBoxMediaReader.inspectAudio(source, wantArtwork: wantArtwork)
        case .flac:
            return FLACMediaReader.inspect(source, startOffset: 0, wantArtwork: wantArtwork)
        case .ogg:
            return OggMediaReader.inspect(source, wantArtwork: wantArtwork)
        case .wav:
            return WAVMediaReader.inspect(source, wantArtwork: wantArtwork)
        case .matroska:
            return MatroskaMediaReader.inspectAudio(source)
        case .mp3:
            if let flacOffset = MP3MediaReader.flacOffsetAfterID3v2(source),
               let flac = FLACMediaReader.inspect(source, startOffset: flacOffset, wantArtwork: wantArtwork) {
                let id3 = MP3MediaReader.inspectID3v2Only(source, wantArtwork: wantArtwork)
                return MediaAudioMetadata(
                    duration: flac.duration,
                    title: flac.title.isEmpty ? (id3?.title ?? "") : flac.title,
                    performer: flac.performer.isEmpty ? (id3?.performer ?? "") : flac.performer,
                    artwork: flac.artwork ?? id3?.artwork
                )
            }
            return MP3MediaReader.inspect(source, wantArtwork: wantArtwork)
        }
    }
}
