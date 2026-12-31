import TelegramMediaImages
import ContentDigest
import Foundation
import PlatformServices

enum VideoRenderUploadChunk {
    case data(offset: Int64, data: Data, complete: Bool)
    case header(Data)
}

enum VideoRenderUploadError: Error {
    case failed
    case invalidRange
    case truncated
}

struct VideoRenderUploadState {
    private(set) var offset: Int64 = 0
    private(set) var headerSize: Int64 = 32 * 1024
    private(set) var isComplete = false
    private var sourcePath: String?
    private var sentBody = SHA256Digest()
    let minimumSize: Int64
    static let chunkSize: Int64 = 512 * 1024

    init(minimumSize: Int64 = PendingVideoRenderEvent.minimumStreamingSize) {
        self.minimumSize = minimumSize
    }

    mutating func update(_ event: PendingVideoRenderEvent, finalPath: String, accepts: (String, Bool) -> Bool = { _, _ in true }, emit: (VideoRenderUploadChunk) -> Void) throws {
        guard !isComplete else { return }
        let files = Platform.current.regularFiles
        switch event {
        case let .progress(path, size, headerSize):
            guard size >= headerSize, headerSize > 0, headerSize <= Int64(Int32.max) else { throw VideoRenderUploadError.invalidRange }
            guard size >= offset else { throw VideoRenderUploadError.truncated }
            if offset > 0, headerSize > self.headerSize || sourcePath != path { throw VideoRenderUploadError.invalidRange }
            sourcePath = path
            self.headerSize = max(self.headerSize, headerSize)
            guard size > max(minimumSize, headerSize), size - offset >= Self.chunkSize else { return }
            guard let file = files.openReadOnlyWithIdentity(path, maximumBytes: .max) else {
                if FileManager.default.fileExists(atPath: path) { throw VideoRenderUploadError.invalidRange }
                return
            }
            defer { file.handle.closeFile() }
            guard accepts(file.identity, false), file.size >= size else { throw VideoRenderUploadError.invalidRange }
            try append(handle: file.handle, size: size, streaming: true, accepts: { accepts(file.identity, false) }, emit: emit)
        case let .completed(success):
            guard success, let file = files.openReadOnlyWithIdentity(finalPath, maximumBytes: .max) else { throw VideoRenderUploadError.failed }
            defer { file.handle.closeFile() }
            func current() -> Bool { accepts(file.identity, true) && files.version(of: file.handle)?.identity == file.identity }
            guard current() else { throw VideoRenderUploadError.failed }
            let size = file.size, streaming = offset != 0
            guard size >= offset else { throw VideoRenderUploadError.truncated }
            if !streaming, size <= Self.chunkSize {
                let data = try read(handle: file.handle, offset: 0, length: size, accepts: current)
                isComplete = true
                emit(.data(offset: 0, data: data, complete: true))
                return
            }
            if streaming {
                var body = SHA256Digest()
                for start in stride(from: headerSize, to: offset, by: Int(Self.chunkSize)) {
                    body.update(try read(handle: file.handle, offset: start, length: min(Self.chunkSize, offset - start), accepts: current))
                }
                guard body.finalize() == sentBody.finalize() else { throw VideoRenderUploadError.failed }
            }
            try append(handle: file.handle, size: size, streaming: false, accepts: current, emit: emit)
            if streaming { emit(.header(try read(handle: file.handle, offset: 0, length: min(size, headerSize), accepts: current))) }
            guard current() else { throw VideoRenderUploadError.failed }
            isComplete = true
            emit(.data(offset: size, data: Data(), complete: true))
        }
    }

    private mutating func append(handle: FileHandle, size: Int64, streaming: Bool, accepts: () -> Bool, emit: (VideoRenderUploadChunk) -> Void) throws {
        while offset < size {
            let limit = offset == 0 ? max(Self.chunkSize, minimumSize + 1) : Self.chunkSize
            let count = min(limit, size - offset)
            let data = try read(handle: handle, offset: offset, length: count, accepts: accepts)
            if streaming { sentBody.update(data.dropFirst(Int(max(0, headerSize - offset)))) }
            emit(.data(offset: offset, data: data, complete: false))
            offset += count
        }
    }

    private func read(handle: FileHandle, offset: Int64, length: Int64, accepts: () -> Bool) throws -> Data {
        guard accepts() else { throw VideoRenderUploadError.failed }
        var bytes = [UInt8](repeating: 0, count: Int(length))
        guard Platform.current.regularFiles.readChunk(handle, at: offset, count: bytes.count, into: &bytes) == bytes.count else { throw VideoRenderUploadError.truncated }
        guard accepts() else { throw VideoRenderUploadError.failed }
        return Data(bytes)
    }
}
