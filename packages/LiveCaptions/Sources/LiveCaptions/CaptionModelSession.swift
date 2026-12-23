import Foundation
import LiveCaptionsContract
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public enum LiveCaptionsClientError: Error, Equatable {
    case serviceMissing
    case loadFailed(String)
}

struct CaptionModel {
    enum Files {
        case paths(URL, URL)
        case handles(FileHandle, FileHandle)

        func open() throws -> (FileHandle, FileHandle) {
            switch self {
            case let .paths(recognizer, voiceDetector): return try (FileHandle(forReadingFrom: recognizer), FileHandle(forReadingFrom: voiceDetector))
            case let .handles(recognizer, voiceDetector): return (recognizer, voiceDetector)
            }
        }
    }

    private static let reading = NSLock()

    let files: Files
    let threads: Int

    static func size(of file: FileHandle) -> Int {
        reading.withLock {
            guard #available(macOS 10.15.4, *) else { return Int(clamping: file.seekToEndOfFile()) }
            return (try? file.seekToEnd()).map { Int(clamping: $0) } ?? 0
        }
    }

    static func isRegular(_ file: FileHandle) -> Bool {
        #if os(Windows)
        return GetFileType(file._handle) == FILE_TYPE_DISK
        #else
        var info = stat()
        return fstat(file.fileDescriptor, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        #endif
    }

    static func read(_ file: FileHandle, at offset: Int, count: Int) -> Data {
        reading.withLock {
            guard #available(macOS 10.15.4, *) else {
                file.seek(toFileOffset: UInt64(offset))
                return file.readData(ofLength: count)
            }
            guard (try? file.seek(toOffset: UInt64(offset))) != nil else { return Data() }
            return (try? file.read(upToCount: count)) ?? Data()
        }
    }
}

final class CaptionModelSession {
    private let service: IsolatedService
    private let id = UInt64.random(in: 1 ... .max)
    private let lock = NSLock()
    private var lease: IsolatedLease?
    private var isLoading = false
    private var isReleased = false
    private var isHeld = false

    init(service: IsolatedService, onLoss: @escaping (CaptionModelSession) -> Void) {
        self.service = service
        lease = service.lease { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.isHeld = false }
            onLoss(self)
        }
    }

    func send(_ request: CaptionRequest, reply: @escaping (Data?) -> Void) {
        service.submit(request.operation.id, payload: payload(request), timeout: Self.timeout(request), priority: .user) { reply(try? $0.get()) }
    }

    func load(_ model: CaptionModel, completion: @escaping (Result<[String], LiveCaptionsClientError>) -> Void) {
        lock.withLock { isLoading = true }
        DispatchQueue(label: "LiveCaptionsClient.load", qos: .userInitiated).async { [self] in
            let result = upload(model)
            lock.withLock { isLoading = false }
            releaseModel()
            completion(result)
        }
    }

    func release() {
        lock.withLock { isReleased = true }
        releaseModel()
        lease = nil
    }

    private func releaseModel() {
        let canRelease = lock.withLock { () -> Bool in
            guard isReleased, isHeld, !isLoading else { return false }
            isHeld = false
            return true
        }
        if canRelease { send(.release) { _ in } }
    }

    private func upload(_ model: CaptionModel) -> Result<[String], LiveCaptionsClientError> {
        do {
            guard let (recognizer, voiceDetector) = try? model.files.open() else { throw LiveCaptionsClientError.loadFailed("the model file can't be opened") }
            guard CaptionModel.isRegular(recognizer), CaptionModel.isRegular(voiceDetector) else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
            let parts: [(CaptionRequest.ModelPart, FileHandle, Int)] = [(.recognizer, recognizer, CaptionModel.size(of: recognizer)),
                                                                        (.voiceDetector, voiceDetector, CaptionModel.size(of: voiceDetector))]
            let threads = Int32(min(max(1, model.threads), Int(LiveCaptionsXPCInterface.maximumThreads)))
            let begin = CaptionRequest.beginLoad(recognizerBytes: parts[0].2, voiceDetectorBytes: parts[1].2, threads: threads)
            guard begin.isValid else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
            lock.withLock { isHeld = true }
            try exchange(begin)
            for (part, file, size) in parts {
                var offset = 0
                while offset < size {
                    let bytes = CaptionModel.read(file, at: offset, count: min(CaptionRequest.maximumPartBytes, size - offset))
                    guard !bytes.isEmpty else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
                    try exchange(.modelPart(part, offset: offset, bytes: bytes))
                    offset += bytes.count
                }
            }
            guard case let .languages(languages) = try exchange(.finishLoad) else { throw LiveCaptionsClientError.loadFailed("the model didn't load") }
            return .success(languages)
        } catch {
            return .failure(error as? LiveCaptionsClientError ?? .loadFailed("\(error)"))
        }
    }

    @discardableResult
    private func exchange(_ request: CaptionRequest) throws -> CaptionReply {
        guard !lock.withLock({ isReleased }) else { throw LiveCaptionsClientError.loadFailed("the model or service changed") }
        let reply: Data
        do {
            reply = try service.submitAndWait(request.operation.id, payload: payload(request), timeout: Self.timeout(request), priority: .user)
        } catch IsolatedServiceError.unavailable {
            lock.withLock { isHeld = false }
            throw LiveCaptionsClientError.serviceMissing
        } catch {
            if [.connectionLost, .timeLimitExceeded, .invalidReply].contains(error as? IsolatedServiceError) { lock.withLock { isHeld = false } }
            throw LiveCaptionsClientError.loadFailed("the service connection was lost: \(error)")
        }
        switch CaptionReply(reply, answering: request) {
        case let .loadFailed(reason)?: throw LiveCaptionsClientError.loadFailed(reason)
        case let .refused(refusal)?: throw LiveCaptionsClientError.loadFailed("the service refused the model: \(refusal)")
        case let answer?: return answer
        case nil: throw LiveCaptionsClientError.loadFailed("the service answered with something else")
        }
    }

    private func payload(_ request: CaptionRequest) -> Data { CaptionCall(session: id, request: request).encode() ?? Data() }
    private static func timeout(_ request: CaptionRequest) -> TimeInterval { request.operation.timeLimit + 15 }
}
