import Foundation
import LiveCaptionsContract
import PlatformServices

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
            case let .paths(recognizer, voiceDetector):
                let files = Platform.current.regularFiles
                guard let first = files.openReadOnly(recognizer.path, maximumBytes: .max, followLinks: true),
                      let second = files.openReadOnly(voiceDetector.path, maximumBytes: .max, followLinks: true) else { throw CocoaError(.fileReadNoSuchFile) }
                return (first, second)
            case let .handles(recognizer, voiceDetector): return (recognizer, voiceDetector)
            }
        }
    }

    let files: Files
    let threads: Int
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
            let files = Platform.current.regularFiles
            guard let recognizerSize = files.readOnlySize(recognizer, maximumBytes: .max), let voiceDetectorSize = files.readOnlySize(voiceDetector, maximumBytes: .max) else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
            let parts: [(CaptionRequest.ModelPart, FileHandle, Int)] = [(.recognizer, recognizer, Int(clamping: recognizerSize)), (.voiceDetector, voiceDetector, Int(clamping: voiceDetectorSize))]
            let threads = Int32(min(max(1, model.threads), Int(LiveCaptionsXPCInterface.maximumThreads)))
            let begin = CaptionRequest.beginLoad(recognizerBytes: parts[0].2, voiceDetectorBytes: parts[1].2, threads: threads)
            guard begin.isValid else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
            lock.withLock { isHeld = true }
            try exchange(begin)
            var buffer = [UInt8](repeating: 0, count: min(CaptionRequest.maximumPartBytes, max(parts[0].2, parts[1].2)))
            for (part, file, size) in parts {
                var offset = 0
                while offset < size {
                    guard let count = files.readChunk(file, at: Int64(offset), count: min(buffer.count, size - offset), into: &buffer), count > 0 else { throw LiveCaptionsClientError.loadFailed("the model file can't be read") }
                    try exchange(.modelPart(part, offset: offset, bytes: Data(buffer.prefix(count))))
                    offset += count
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
