import Foundation
import TelegramRust

#if os(Windows)
import WinSDK
#else
private let closeFile: (Int32) -> Int32 = close
#endif

public struct VideoExportTrackFormat {
    let isVideo: Bool
    let timescale: Int
    let description: [Int]

    private init?(isVideo: Bool, timescale: Int, numbers: [Int], configuration: Data) {
        (self.isVideo, self.timescale) = (isVideo, timescale)
        description = [isVideo ? 1 : 0] + numbers + configuration.map { Int($0) }
        var none: [UInt8] = []
        guard telegram_movie_is_format(0, description, description.count * 8, &none, 0) == TELEGRAM_RUST_DONE else { return nil }
    }

    public static func h264(width: Int, height: Int, timescale: Int, configuration: Data) -> VideoExportTrackFormat? {
        VideoExportTrackFormat(isVideo: true, timescale: timescale, numbers: [width, height, timescale], configuration: configuration)
    }

    public static func aac(sampleRate: Int, channels: Int, bitRate: Int, configuration: Data) -> VideoExportTrackFormat? {
        VideoExportTrackFormat(isVideo: false, timescale: sampleRate, numbers: [sampleRate, channels, bitRate], configuration: configuration)
    }
}

public struct VideoExportPacket {
    let data: Data
    public let presentationTime: Int64
    public var decodeTime: Int64
    let duration: Int64
    let isKeyframe: Bool
}

public struct PlatformMovieFile {
    public let url: URL
    public let identity: String
    let size: Int64
    private let openFile: FileHandle?

    public init?(_ url: URL, keepingOpen: Bool = false) {
        guard let file = PlatformRegularFiles().openReadOnlyWithIdentity(url.path, maximumBytes: .max, allowingEmpty: keepingOpen) else { return nil }
        (self.url, identity, size) = (url, file.identity, file.size)
        openFile = keepingOpen ? file.handle : nil
    }

    public var isCurrent: Bool { Self(url, keepingOpen: size == 0)?.identity == identity }

    public func discard() {
        if isCurrent { PlatformRegularFiles().removeFile(url.path) }
    }

    public func move(to destination: URL) -> Self? {
        let files = PlatformRegularFiles()
        guard let version = files.version(ofFile: url.path), isCurrent,
              (try? files.moveFile(url.path, toUnused: destination.path, atomically: true)) != nil,
              let current = files.version(ofFile: destination.path), current == version,
              let moved = Self(destination), files.sameFile(identity, moved.identity) else { return nil }
        return moved
    }
}

public final class VideoExportFile {
    private static let chunkDuration = 0.5
    private static let maximumWait = 10.0
    private static let bufferSize = 64 * 1024
    private static let maximumTime: UInt64 = 1 << 46
    private static let maximumByteCount: Int64 = 1 << 40

    public let headerSize: Int64
    public var onGrowth: ((Int64) -> Void)?
    private(set) var result: PlatformMovieFile?

    private let outputLock = NSLock()
    private var output: VideoExportOutput?
    private let reservedStart: Int64
    private let reservedSize: Int
    private let allowsHeaderAtEnd: Bool
    private let tracks: [VideoExportTrack]
    private var waiting: [[VideoExportPacket]]
    private var lastDecodeTimes: [Int64?]
    private var chunkEnd = VideoExportFile.chunkDuration
    private var buffer: [UInt8] = []
    private var writtenSize: Int64
    private var isOpen = true

    public init?(path: String, reservedHeaderSize: Int64, video: VideoExportTrackFormat, audio: VideoExportTrackFormat?, allowsHeaderAtEnd: Bool = false, exclusive: Bool = false) {
        let fileType = VideoExportBoxes.fileType()
        let mediaPrefix = VideoExportBoxes.mediaPrefix(byteCount: 0)
        guard (0 ... Int64(Int32.max)).contains(reservedHeaderSize), video.isVideo, audio?.isVideo != true, let output = VideoExportOutput(path: path, exclusive: exclusive) else { return nil }
        self.output = output
        self.allowsHeaderAtEnd = allowsHeaderAtEnd
        reservedStart = Int64(fileType.count)
        reservedSize = Int(reservedHeaderSize)
        headerSize = reservedStart + reservedHeaderSize + Int64(mediaPrefix.count)
        writtenSize = headerSize
        tracks = ([video] + (audio.map { [$0] } ?? [])).map(VideoExportTrack.init)
        waiting = tracks.map { _ in [] }
        lastDecodeTimes = tracks.map { _ in nil }
        guard output.write(fileType, at: 0), output.write(mediaPrefix, at: reservedStart + reservedHeaderSize) else {
            discard()
            return nil
        }
    }

    public func write(_ packet: VideoExportPacket, to stream: PlatformMediaTrack) -> Bool {
        let index = stream == .video ? 0 : 1
        guard isOpen, tracks.indices.contains(index) else { return false }
        let last = lastDecodeTimes[index]
        guard packet.presentationTime.magnitude < Self.maximumTime, packet.decodeTime.magnitude < Self.maximumTime,
            (0 ... Int64(Int32.max)).contains(packet.presentationTime - packet.decodeTime),
            last.map({ (1 ... Int64(Int32.max)).contains(packet.decodeTime - $0) }) ?? true,
            packet.duration <= Int64(Int32.max), packet.data.count <= Int(Int32.max) else { return fail() }
        lastDecodeTimes[index] = packet.decodeTime
        waiting[index].append(packet)
        return writeChunks(isLast: false)
    }

    public func finish() -> Bool {
        guard isOpen, writeChunks(isLast: true), flush() else { return fail() }
        let movie = VideoExportBoxes.movie(tracks: tracks)
        let fits = movie.count + 8 <= reservedSize
        guard !movie.isEmpty, fits || allowsHeaderAtEnd && reservedSize >= 8 else { return fail() }
        isOpen = false
        guard let file = outputLock.withLock({ output }) else { return false }
        guard file.write(VideoExportBoxes.mediaPrefix(byteCount: writtenSize - headerSize), at: reservedStart + Int64(reservedSize)),
              file.write(VideoExportBoxes.freeSpace(size: reservedSize - (fits ? movie.count : 0)), at: reservedStart + Int64(fits ? movie.count : 0)),
              file.write(movie, at: fits ? reservedStart : writtenSize),
              let saved = file.finish() else { return false }
        result = saved
        return true
    }

    func discard() {
        outputLock.withLock {
            if let output, output.isCurrent { PlatformRegularFiles().removeFile(output.path) }
            output = nil
        }
    }

    private func fail() -> Bool {
        isOpen = false
        return false
    }

    private func time(_ packet: VideoExportPacket, _ index: Int) -> Double {
        Double(packet.decodeTime) * (1 / Double(tracks[index].format.timescale))
    }

    private func writeChunks(isLast: Bool) -> Bool {
        while true {
            let firstTimes = tracks.indices.compactMap { index in waiting[index].first.map { time($0, index) } }
            let lastTimes = tracks.indices.compactMap { index in waiting[index].last.map { time($0, index) } }
            guard let oldest = firstTimes.min(), let newest = lastTimes.max() else { return true }
            let isComplete = lastTimes.count == tracks.count && lastTimes.allSatisfy { $0 >= chunkEnd }
            guard isComplete || isLast || newest - oldest >= Self.maximumWait else { return true }
            if oldest >= chunkEnd {
                chunkEnd += ((oldest - chunkEnd) / Self.chunkDuration).rounded(.up) * Self.chunkDuration
                if oldest >= chunkEnd { chunkEnd += Self.chunkDuration }
            }
            for index in tracks.indices {
                let count = waiting[index].firstIndex { time($0, index) >= chunkEnd } ?? waiting[index].count
                for packet in waiting[index].prefix(count) {
                    guard append(packet, to: index) else { return fail() }
                }
                waiting[index].removeFirst(count)
            }
            chunkEnd += Self.chunkDuration
        }
    }

    private func append(_ packet: VideoExportPacket, to index: Int) -> Bool {
        guard !packet.data.isEmpty else { return true }
        let position = writtenSize + Int64(buffer.count)
        guard position < Self.maximumByteCount else { return false }
        tracks[index].add(VideoExportTrack.Sample(
            decodeTime: packet.decodeTime, displayDelay: Int32(packet.presentationTime - packet.decodeTime),
            size: Int32(packet.data.count), position: position, isKeyframe: packet.isKeyframe
        ), duration: max(packet.duration, 0))
        buffer.append(contentsOf: packet.data)
        return buffer.count < Self.bufferSize || flush()
    }

    private func flush() -> Bool {
        guard !buffer.isEmpty else { return true }
        guard let file = outputLock.withLock({ output }), file.write(buffer, at: writtenSize) else { return false }
        writtenSize += Int64(buffer.count)
        buffer.removeAll(keepingCapacity: true)
        onGrowth?(writtenSize)
        return true
    }
}

private final class VideoExportOutput {
    let path: String
    private var closing: FileHandle?

    func finish() -> PlatformMovieFile? {
        closing = PlatformRegularFiles().openReadOnlyWithIdentity(path, maximumBytes: .max)?.handle
        guard closing != nil, isCurrent, close(), let saved = PlatformMovieFile(URL(fileURLWithPath: path)), isCurrent else { return nil }
        return saved
    }

    #if os(Windows)
    private let handle: FileHandle
    private let identity: BY_HANDLE_FILE_INFORMATION

    init?(path: String, exclusive: Bool) {
        guard !path.utf8.contains(0), let file = CreateFileW(nativePath(path), DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_DELETE), nil,
            DWORD(exclusive ? CREATE_NEW : CREATE_ALWAYS), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil), file != INVALID_HANDLE_VALUE else { return nil }
        var info = BY_HANDLE_FILE_INFORMATION()
        let descriptor = GetFileInformationByHandle(file, &info) ? _open_osfhandle(Int(bitPattern: file), _O_WRONLY | _O_BINARY) : -1
        guard descriptor >= 0 else {
            CloseHandle(file)
            return nil
        }
        self.path = path
        identity = info
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    var isCurrent: Bool {
        guard let file = PlatformRegularFiles.openForReading(nativePath(path)) else { return false }
        defer { CloseHandle(file.handle) }
        guard let info = file.info else { return false }
        return identity.dwVolumeSerialNumber == info.dwVolumeSerialNumber && identity.nFileIndexHigh == info.nFileIndexHigh && identity.nFileIndexLow == info.nFileIndexLow
    }

    func write(_ bytes: [UInt8], at offset: Int64) -> Bool {
        !bytes.isEmpty && (try? handle.seek(toOffset: UInt64(offset))) != nil && (try? handle.write(contentsOf: Data(bytes))) != nil
    }

    func close() -> Bool {
        let isSaved = (try? handle.synchronize()) != nil
        return (try? handle.close()) != nil && isSaved
    }
    #else
    private var descriptor: Int32
    private let identity: stat

    init?(path: String, exclusive: Bool) {
        guard !path.utf8.contains(0) else { return nil }
        descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | (exclusive ? O_EXCL : O_TRUNC), 0o644)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            _ = closeFile(descriptor)
            return nil
        }
        self.path = path
        identity = info
    }

    var isCurrent: Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_dev == identity.st_dev && info.st_ino == identity.st_ino
    }

    deinit {
        if descriptor >= 0 { _ = closeFile(descriptor) }
    }

    func write(_ bytes: [UInt8], at offset: Int64) -> Bool {
        guard !bytes.isEmpty else { return false }
        var written = 0
        while written < bytes.count {
            let rest = written == 0 ? bytes : Array(bytes[written...])
            let count = pwrite(descriptor, rest, rest.count, off_t(offset) + off_t(written))
            guard count > 0 || count < 0 && errno == EINTR else { return false }
            written += max(count, 0)
        }
        return true
    }

    func close() -> Bool {
        guard fsync(descriptor) == 0 else { return false }
        let open = descriptor
        descriptor = -1
        return closeFile(open) == 0
    }
    #endif
}
