import Foundation

public struct TinyAsrInfo: Equatable, Sendable {
    public var commit: String
    public var models: [String]
    public var languages: [String]

    public init(commit: String, models: [String], languages: [String]) {
        self.commit = commit
        self.models = models
        self.languages = languages
    }

    public static func parse(_ line: String) -> TinyAsrInfo? {
        guard let object = TinyAsrWire.object(line), object["ok"] as? Bool == true else {
            return nil
        }
        return TinyAsrInfo(commit: object["commit"] as? String ?? "", models: object["models"] as? [String] ?? [], languages: object["langs"] as? [String] ?? [])
    }

    public func supports(_ language: String) -> Bool {
        languages.contains(language)
    }
}

public enum TinyAsrEvent: Equatable, Sendable {
    case update(committed: String, volatile: String)
    case final(String, truncated: Bool)
    case failure(String)

    public static func parse(_ line: String) -> TinyAsrEvent? {
        guard let object = TinyAsrWire.object(line) else {
            return nil
        }
        if let message = object["error"] as? String {
            return .failure(message)
        }
        if let text = object["final"] as? String {
            return .final(text, truncated: object["truncated"] as? Bool == true)
        }
        if let committed = object["committed"] as? String {
            return .update(committed: committed, volatile: object["volatile"] as? String ?? "")
        }
        return nil
    }
}

public enum TinyAsrWire {
    public static let endMark: UInt32 = 0x7FC0_DEAD
    public static let infoRequest = Data("{\"op\":\"info\"}\n".utf8)
    public static let lineLimit = 1 << 20

    public static var end: Data {
        withUnsafeBytes(of: endMark.littleEndian) { Data($0) }
    }

    public static func request(language: String) -> Data? {
        guard !language.isEmpty, language.count <= 8, language.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return nil
        }
        return Data("{\"op\":\"transcribe\",\"lang\":\"\(language.lowercased())\"}\n".utf8)
    }

    public static func audio(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 4)
        for sample in samples {
            let value: Float = sample.isFinite ? min(max(sample, -1), 1) : 0
            withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    static func object(_ line: String) -> [String: Any]? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any]
    }

    static func line(from fd: Int32, carry: inout Data) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            if let index = carry.firstIndex(of: 10) {
                let line = String(decoding: carry[carry.startIndex ..< index], as: UTF8.self)
                carry.removeSubrange(carry.startIndex ... index)
                return line
            }
            guard carry.count < lineLimit else {
                return nil
            }
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR {
                continue
            }
            guard count > 0 else {
                return nil
            }
            carry.append(contentsOf: buffer[0 ..< count])
        }
    }
}

public enum TinyAsrText {
    public static let messageLimit = 200

    public static func limit(seconds: Double) -> Int {
        return 200 + Int(max(0, min(seconds, 3600)) * 40)
    }

    public static func safe(_ text: String, limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        var gap = false
        for scalar in text.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category == .control || category == .lineSeparator || category == .paragraphSeparator || category == .spaceSeparator {
                gap = !scalars.isEmpty
                continue
            }
            if category == .privateUse || category == .surrogate || category == .unassigned || (category == .format && scalar.value != 0x200C && scalar.value != 0x200D) {
                continue
            }
            if gap {
                scalars.append(" ")
                gap = false
            }
            scalars.append(scalar)
        }
        return String(String(scalars).prefix(max(0, limit)))
    }

    public static func failure(_ message: String) -> String {
        return "tinyasr: \(safe(message, limit: messageLimit))"//TODOLANG
    }
}

public enum TinyAsrClient {
    public static let notRunning = "tinyasr isn't running in the VM yet."//TODOLANG

    public static func info(timeout seconds: TimeInterval = 3, connect: () throws -> Int32) -> Result<TinyAsrInfo, HarnessFailure> {
        let fd: Int32
        do {
            fd = try connect()
        } catch {
            return .failure(HarnessFailure(notRunning))
        }
        defer { close(fd) }
        var timeout = timeval(tv_sec: max(Int(seconds.rounded(.up)), 1), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let writer = SocketWriter(fd: fd)
        writer.write(TinyAsrWire.infoRequest)
        var carry = Data()
        guard !writer.failed, let line = TinyAsrWire.line(from: fd, carry: &carry) else {
            return .failure(HarnessFailure(notRunning))
        }
        guard let info = TinyAsrInfo.parse(line) else {
            if case .failure(let message)? = TinyAsrEvent.parse(line) {
                return .failure(HarnessFailure(TinyAsrText.failure(message)))
            }
            return .failure(HarnessFailure("tinyasr gave an answer Dictator doesn't understand."))//TODOLANG
        }
        return .success(info)
    }
}

extension Harness {
    public func connectTinyAsr() throws -> Int32 {
        guard plugins.isInstalled(HarnessPlugins.tinyasrId) else {
            throw HarnessFailure(DictationEnginePlan.tinyUnavailable)
        }
        stateLock.lock()
        let machine = currentMachine
        stateLock.unlock()
        guard let machine else {
            throw HarnessFailure("The agent isn't running. Start it in Dictator.")//TODOLANG
        }
        return try machine.connectToGuest(port: HarnessPlugins.tinyasrPort)
    }

    public func tinyAsrInfo(timeout: TimeInterval = 3) -> Result<TinyAsrInfo, HarnessFailure> {
        TinyAsrClient.info(timeout: timeout) { try connectTinyAsr() }
    }
}

public final class TinyAsrStream: @unchecked Sendable {
    public static let backlogLimit = 16_000 * 4 * 20
    public static let cancelled = "cancelled"
    public static let cutShort = "tinyasr stopped listening before the dictation ended."//TODOLANG

    private let fd: Int32
    private let writer: SocketWriter
    private let sending = DispatchQueue(label: "harness.tinyasr.send")
    private let lock = NSCondition()
    private let onUpdate: @Sendable (String, String) -> Void
    private var backlog = 0
    private var closed = false
    private var stalled = false
    private var cancelled = false
    private var outcome: Result<String, HarnessFailure>?
    private var cut: String?

    public init(fd: Int32, onUpdate: @escaping @Sendable (String, String) -> Void) {
        self.fd = fd
        self.writer = SocketWriter(fd: fd)
        self.onUpdate = onUpdate
        Thread.detachNewThread { [self] in
            listen()
        }
    }

    public func start(language: String) {
        guard let request = TinyAsrWire.request(language: language) else {
            settle(.failure(HarnessFailure("tinyasr has no model for this language.")))//TODOLANG
            hangUp()
            return
        }
        enqueue(request)
    }

    public func append(_ samples: [Float]) {
        guard !samples.isEmpty else {
            return
        }
        enqueue(TinyAsrWire.audio(samples))
    }

    public var cutText: String? {
        lock.lock()
        defer { lock.unlock() }
        return cut
    }

    public func finish(timeout: TimeInterval) -> Result<String, HarnessFailure> {
        enqueue(TinyAsrWire.end)
        let deadline = Date().addingTimeInterval(timeout)
        lock.lock()
        while outcome == nil, !cancelled {
            if !lock.wait(until: deadline) {
                break
            }
        }
        let result = outcome
        let wasCancelled = cancelled
        lock.unlock()
        hangUp()
        if wasCancelled {
            return .failure(HarnessFailure(TinyAsrStream.cancelled))
        }
        return result ?? .failure(HarnessFailure("tinyasr took too long."))//TODOLANG
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.broadcast()
        lock.unlock()
        hangUp()
    }

    private func enqueue(_ data: Data) {
        lock.lock()
        guard !closed, !stalled, outcome == nil || data == TinyAsrWire.end else {
            lock.unlock()
            return
        }
        guard backlog + data.count <= TinyAsrStream.backlogLimit else {
            stalled = true
            lock.unlock()
            settle(.failure(HarnessFailure("tinyasr stopped taking audio.")))//TODOLANG
            hangUp()
            return
        }
        backlog += data.count
        lock.unlock()
        sending.async { [self] in
            if !isClosed {
                writer.write(data)
            }
            lock.lock()
            backlog -= data.count
            lock.unlock()
            if writer.failed {
                settle(.failure(HarnessFailure(TinyAsrClient.notRunning)))
            }
        }
    }

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    private func settle(_ result: Result<String, HarnessFailure>) {
        lock.lock()
        if outcome == nil {
            outcome = result
        }
        lock.broadcast()
        lock.unlock()
    }

    private func hangUp() {
        lock.lock()
        if !closed {
            shutdown(fd, SHUT_RDWR)
        }
        lock.unlock()
    }

    private func listen() {
        var carry = Data()
        while let line = TinyAsrWire.line(from: fd, carry: &carry) {
            guard let event = TinyAsrEvent.parse(line) else {
                continue
            }
            switch event {
            case .update(let committed, let volatile):
                onUpdate(committed, volatile)
            case .final(let text, let truncated):
                if truncated {
                    lock.withLock {
                        if outcome == nil {
                            cut = text
                        }
                    }
                }
                settle(truncated ? .failure(HarnessFailure(TinyAsrStream.cutShort)) : .success(text))
            case .failure(let message):
                settle(.failure(HarnessFailure(TinyAsrText.failure(message))))
            }
        }
        settle(.failure(HarnessFailure(TinyAsrClient.notRunning)))
        hangUp()
        sending.async { [self] in
            lock.lock()
            if !closed {
                closed = true
                close(fd)
            }
            lock.unlock()
        }
    }
}

public final class TinyAsrRecognizer: DictationRecognizer, @unchecked Sendable {
    public typealias Connect = @Sendable () throws -> Int32

    public static let minimumTimeout: TimeInterval = 8
    public static let maximumTimeout: TimeInterval = 20
    public static let noModel = "tinyasr has no model for this language."//TODOLANG

    public let kind = DictationEngineKind.tinyasr
    private let relay = DictationUpdateRelay()
    private let lock = NSLock()
    private let work = DispatchQueue(label: "harness.tinyasr.recognizer")
    private let languages: [String]
    private let connect: Connect
    private var language: String?
    private var stream: TinyAsrStream?
    private var seconds = 0.0
    private var failure: String?
    private var generation = 0

    public init(languages: [String], connect: @escaping Connect) {
        self.languages = languages
        self.connect = connect
    }

    public var onUpdate: DictationUpdateHandler? {
        get { relay.value }
        set { relay.value = newValue }
    }

    public var detectedLanguage: String? {
        lock.withLock { language }
    }

    private var heardSeconds: Double {
        lock.withLock { seconds }
    }

    public static func language(for locale: Locale, among languages: [String]) -> String? {
        guard let code = locale.language.languageCode?.identifier.lowercased(), languages.contains(code) else {
            return nil
        }
        return code
    }

    public static func timeout(seconds: Double) -> TimeInterval {
        min(maximumTimeout, max(minimumTimeout, seconds * 0.5))
    }

    public func prepare(locale: Locale) async throws {
        guard let code = TinyAsrRecognizer.language(for: locale, among: languages) else {
            throw DictationRecognitionError.unavailable(TinyAsrRecognizer.noModel)
        }
        lock.withLock { language = code }
    }

    public func begin() {
        let (code, round) = lock.withLock { () -> (String?, Int) in
            generation += 1
            stream = nil
            failure = nil
            seconds = 0
            return (language, generation)
        }
        guard let code else {
            lock.withLock { failure = TinyAsrRecognizer.noModel }
            return
        }
        let relay = relay
        let connect = connect
        work.async { [self] in
            guard lock.withLock({ generation == round }) else {
                return
            }
            guard let fd = try? connect() else {
                lock.withLock {
                    if generation == round {
                        failure = TinyAsrClient.notRunning
                    }
                }
                return
            }
            let opened = TinyAsrStream(fd: fd) { [weak self] committed, volatile in
                let limit = TinyAsrText.limit(seconds: self?.heardSeconds ?? 0)
                relay.send(DictationTranscriptUpdate(committed: TinyAsrText.safe(committed, limit: limit), volatile: TinyAsrText.safe(volatile, limit: limit), language: code))
            }
            let current = lock.withLock { () -> Bool in
                guard generation == round else {
                    return false
                }
                stream = opened
                return true
            }
            if current {
                opened.start(language: code)
            } else {
                opened.cancel()
            }
        }
    }

    public func append(_ samples: [Float]) {
        let round = lock.withLock { () -> Int in
            seconds += Double(samples.count) / DictationAudioFormat.sampleRate
            return generation
        }
        work.async { [self] in
            let stream = lock.withLock { generation == round ? self.stream : nil }
            stream?.append(samples)
        }
    }

    public func finish() async throws -> String {
        let answer: (result: Result<String, HarnessFailure>, cut: String?)? = await withCheckedContinuation { continuation in
            work.async { [self] in
                let (stream, seconds) = lock.withLock { (self.stream, self.seconds) }
                continuation.resume(returning: stream.map { stream in
                    let result = stream.finish(timeout: TinyAsrRecognizer.timeout(seconds: seconds))
                    return (result, stream.cutText)
                })
            }
        }
        let result = answer?.result
        let failure = lock.withLock { () -> String? in
            stream = nil
            return self.failure
        }
        switch result {
        case .success(let text)?:
            return TinyAsrText.safe(text, limit: TinyAsrText.limit(seconds: heardSeconds))
        case .failure(let failure)? where failure.message == TinyAsrStream.cancelled:
            throw CancellationError()
        case .failure(let failure)? where failure.message == TinyAsrStream.cutShort:
            throw DictationRecognitionError.truncated(TinyAsrText.safe(answer?.cut ?? "", limit: TinyAsrText.limit(seconds: heardSeconds)))
        case .failure(let failure)?:
            throw DictationRecognitionError.failed(failure.message)
        case nil:
            throw DictationRecognitionError.unavailable(failure ?? TinyAsrClient.notRunning)
        }
    }

    public func cancel() async {
        let stream = lock.withLock { () -> TinyAsrStream? in
            generation += 1
            defer { self.stream = nil }
            return self.stream
        }
        stream?.cancel()
    }
}
