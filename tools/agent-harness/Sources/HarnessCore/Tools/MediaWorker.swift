import Foundation

public final class MediaWorker: @unchecked Sendable {
    public static let serveArgument = "media-worker"
    public static let shared = MediaWorker()
    public static let idleTimeout: TimeInterval = 60

    private let lock = NSLock()
    private let calls = DispatchQueue(label: "org.telegram.agent-harness.media-worker")
    private var executableValue: URL?
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var nextId = 1
    private var idleTimer: DispatchWorkItem?
    private let idleTimeout: TimeInterval
    private let directory: URL

    public init(executable: URL? = nil, idleTimeout: TimeInterval = MediaWorker.idleTimeout, directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("harness-media-worker", isDirectory: true)) {
        self.executableValue = executable
        self.idleTimeout = idleTimeout
        self.directory = directory
    }

    public var executable: URL? {
        get { lock.withLock { executableValue } }
        set { lock.withLock { executableValue = newValue } }
    }

    public var processIdentifier: Int32? {
        lock.withLock { process?.isRunning == true ? process?.processIdentifier : nil }
    }

    public var isAvailable: Bool { executable != nil }

    func image(_ data: Data, options: MediaAnalyzer.Options) -> [String: Any]?? {
        guard isAvailable else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UUID().uuidString)
        guard (try? data.write(to: file)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let reply = call(["op": "image", "path": file.path, "options": options.json], timeout: 90) else {
            return .some(nil)
        }
        return .some(reply["result"] as? [String: Any])
    }

    func video(url: URL, frames: Int, options: MediaAnalyzer.Options, timeout: TimeInterval, transcribe: Bool, language: String?) -> Result<[String: Any], HarnessFailure>? {
        guard isAvailable else { return nil }
        var request: [String: Any] = ["op": "video", "path": url.path, "frames": frames, "options": options.json, "timeout": timeout, "transcribe": transcribe]
        if let language {
            request["language"] = language
        }
        guard let reply = call(request, timeout: timeout + 30) else {
            return .failure(HarnessFailure(CoreL10n.message("worker.stopped"))) //TODOLANG
        }
        if let result = reply["result"] as? [String: Any] {
            return .success(result)
        }
        if let error = reply["error"] as? String {
            return .failure(HarnessFailure(error))
        }
        return .failure(HarnessFailure(CoreL10n.message("worker.noResult"))) //TODOLANG
    }

    enum Exchange {
        case reply([String: Any])
        case died
        case timedOut
    }

    func call(_ request: [String: Any], timeout: TimeInterval) -> [String: Any]? {
        calls.sync {
            var outcome = exchange(request, timeout: timeout)
            if case .died = outcome {
                stopProcess()
                outcome = exchange(request, timeout: timeout)
            }
            guard case let .reply(reply) = outcome else {
                stopProcess()
                return nil
            }
            scheduleIdleExit()
            return reply
        }
    }

    private func exchange(_ request: [String: Any], timeout: TimeInterval) -> Exchange {
        cancelIdleExit()
        guard ensureProcess(), let input, let output else {
            return .died
        }
        let id = nextId
        nextId += 1
        var message = request
        message["id"] = id
        guard var line = try? JSONSerialization.data(withJSONObject: message) else {
            return .timedOut
        }
        line.append(0x0a)
        do {
            try input.write(contentsOf: line)
        } catch {
            return .died
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let newline = buffer.firstIndex(of: 0x0a) {
                let reply = buffer[buffer.startIndex ..< newline]
                buffer.removeSubrange(buffer.startIndex ... newline)
                if let object = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any], (object["id"] as? NSNumber)?.intValue == id {
                    return .reply(object)
                }
                continue
            }
            guard MediaWorker.waitReadable(output.fileDescriptor, until: deadline) else {
                return .timedOut
            }
            let chunk = autoreleasepool { output.availableData }
            guard !chunk.isEmpty else {
                return .died
            }
            buffer.append(chunk)
        }
        return .timedOut
    }

    static func waitReadable(_ fd: Int32, until deadline: Date) -> Bool {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return false }
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let result = poll(&descriptor, 1, Int32(min(remaining, 3600) * 1000))
        return result > 0
    }

    private func ensureProcess() -> Bool {
        if let process, process.isRunning {
            return true
        }
        stopProcess()
        guard let executable else {
            return false
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = [MediaWorker.serveArgument]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
        } catch {
            return false
        }
        lock.withLock { self.process = process }
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        buffer = Data()
        return true
    }

    private func stopProcess() {
        let running = lock.withLock { () -> Process? in
            defer { process = nil }
            return process
        }
        try? input?.close()
        try? output?.close()
        input = nil
        output = nil
        buffer = Data()
        if let running, running.isRunning {
            running.terminate()
        }
    }

    private func cancelIdleExit() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func scheduleIdleExit() {
        cancelIdleExit()
        let timer = DispatchWorkItem { [weak self] in
            self?.stopProcess()
        }
        idleTimer = timer
        calls.asyncAfter(deadline: .now() + idleTimeout, execute: timer)
    }

    public func stop() {
        calls.sync {
            cancelIdleExit()
            stopProcess()
        }
    }

    public static func serve() -> Never {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        var pending = Data()
        while true {
            let chunk = autoreleasepool { input.availableData }
            guard !chunk.isEmpty else {
                exit(0)
            }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0a) {
                let line = pending[pending.startIndex ..< newline]
                pending.removeSubrange(pending.startIndex ... newline)
                let reply = autoreleasepool { handle(line) }
                if var data = try? JSONSerialization.data(withJSONObject: reply) {
                    data.append(0x0a)
                    try? output.write(contentsOf: data)
                }
            }
        }
    }

    static func handle(_ line: Data) -> [String: Any] {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            return ["error": "unreadable request"]
        }
        var reply: [String: Any] = ["id": request["id"] ?? 0]
        let options = MediaAnalyzer.Options(json: request["options"] as? [String: Any])
        let path = request["path"] as? String ?? ""
        switch request["op"] as? String {
        case "image":
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let result = MediaAnalyzer.analyzeHere(data: data, options: options) {
                reply["result"] = sanitized(result)
            }
        case "video":
            let frames = (request["frames"] as? NSNumber)?.intValue ?? 10
            let timeout = (request["timeout"] as? NSNumber)?.doubleValue ?? 240
            let transcribe = (request["transcribe"] as? NSNumber)?.boolValue ?? false
            switch MediaAnalyzer.videoHere(url: URL(fileURLWithPath: path), frames: frames, options: options, timeout: timeout, transcribe: transcribe, language: request["language"] as? String) {
            case let .success(result):
                reply["result"] = sanitized(result)
            case let .failure(error):
                reply["error"] = error.message
            }
        default:
            reply["error"] = "unknown operation"
        }
        return reply
    }

    static func sanitized(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]:
            return dictionary.mapValues(sanitized)
        case let array as [Any]:
            return array.map(sanitized)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number
            }
            return number.doubleValue.isFinite ? number : NSNumber(value: 0)
        case is String:
            return value
        default:
            return JSONSerialization.isValidJSONObject([value]) ? value : String(describing: value)
        }
    }
}

extension MediaAnalyzer.Options {
    var json: [String: Any] {
        ["text": text, "accurate": accurate, "labels": labels, "details": details]
    }

    init(json: [String: Any]?) {
        self.init()
        guard let json else { return }
        text = (json["text"] as? NSNumber)?.boolValue ?? text
        accurate = (json["accurate"] as? NSNumber)?.boolValue ?? accurate
        labels = (json["labels"] as? NSNumber)?.intValue ?? labels
        details = (json["details"] as? NSNumber)?.boolValue ?? details
    }
}
