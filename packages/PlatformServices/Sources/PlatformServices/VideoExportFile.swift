import Foundation
import TelegramRust

#if os(Windows)
import PlatformWindowsPathsNative
import WinSDK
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
    let presentationTime: Int64
    let decodeTime: Int64
    let duration: Int64
    let isKeyframe: Bool

    public init(data: Data, presentationTime: Int64, decodeTime: Int64, duration: Int64, isKeyframe: Bool) {
        self.data = data
        self.presentationTime = presentationTime
        self.decodeTime = decodeTime
        self.duration = duration
        self.isKeyframe = isKeyframe
    }
}

public final class VideoExportFile {
    public enum Stream { case video, audio }

    private static let chunkDuration = 0.5
    private static let maximumWait = 10.0
    private static let bufferSize = 64 * 1024
    private static let maximumTime: UInt64 = 1 << 46
    private static let maximumByteCount: Int64 = 1 << 40

    public let headerSize: Int64
    public var onGrowth: ((Int64) -> Void)?

    private let output: VideoExportOutput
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

    public init?(path: String, reservedHeaderSize: Int64, video: VideoExportTrackFormat, audio: VideoExportTrackFormat?, allowsHeaderAtEnd: Bool = false) {
        let fileType = VideoExportBoxes.fileType()
        let mediaPrefix = VideoExportBoxes.mediaPrefix(byteCount: 0)
        guard (0 ... Int64(Int32.max)).contains(reservedHeaderSize), video.isVideo, audio?.isVideo != true, let output = VideoExportOutput(path: path) else { return nil }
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
            output.discard()
            return nil
        }
    }

    public func write(_ packet: VideoExportPacket, to stream: Stream) -> Bool {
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
        return output.write(VideoExportBoxes.mediaPrefix(byteCount: writtenSize - headerSize), at: reservedStart + Int64(reservedSize))
            && output.write(VideoExportBoxes.freeSpace(size: reservedSize - (fits ? movie.count : 0)), at: reservedStart + Int64(fits ? movie.count : 0))
            && output.write(movie, at: fits ? reservedStart : writtenSize)
            && output.save()
    }

    func move(to destination: URL) -> Bool { output.move(to: destination.path) }

    func discard() { output.discard() }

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
        guard output.write(buffer, at: writtenSize) else { return false }
        writtenSize += Int64(buffer.count)
        buffer.removeAll(keepingCapacity: true)
        onGrowth?(writtenSize)
        return true
    }
}

private final class VideoExportOutput {
    #if os(Windows)
    private let handle: FileHandle

    init?(path: String) {
        guard let file = CreateFileW(nativePath(path), DWORD(GENERIC_WRITE) | DWORD(DELETE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                                     DWORD(CREATE_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil), file != INVALID_HANDLE_VALUE else { return nil }
        let descriptor = _open_osfhandle(Int(bitPattern: file), _O_WRONLY | _O_BINARY)
        guard descriptor >= 0 else {
            CloseHandle(file)
            return nil
        }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func write(_ bytes: [UInt8], at offset: Int64) -> Bool {
        !bytes.isEmpty && (try? handle.seek(toOffset: UInt64(offset))) != nil && (try? handle.write(contentsOf: Data(bytes))) != nil
    }

    func save() -> Bool { (try? handle.synchronize()) != nil }

    func move(to destination: String) -> Bool { platform_windows_rename(handle._handle, nativePath(destination)) }

    func discard() { platform_windows_remove(handle._handle) }
    #else
    private var path: String
    private let descriptor: Int32

    init?(path: String) {
        self.path = path
        descriptor = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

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

    func save() -> Bool { fsync(descriptor) == 0 }

    func move(to destination: String) -> Bool {
        guard isInPlace, rename(path, destination) == 0 else { return false }
        path = destination
        return true
    }

    func discard() { if isInPlace { unlink(path) } }

    private var isInPlace: Bool {
        var file = stat(), named = stat()
        return fstat(descriptor, &file) == 0 && lstat(path, &named) == 0 && file.st_dev == named.st_dev && file.st_ino == named.st_ino
    }
    #endif
}
