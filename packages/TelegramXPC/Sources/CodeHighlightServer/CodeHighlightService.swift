import Foundation
import IOSurface
import Security
import Darwin
import CodeHighlightXPC
import CodeHighlightBootstrap
import CodeHighlightTokenizerCore

public final class CodeHighlightService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        CodeHighlightCrashMarker.install()
        let service = CodeHighlightService()
        service.exitsWhenUnused = true
        service.dropsBootstrap = true
        CodeHighlightService.warmUp()
        service.storage.prepare()
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        exit(EXIT_FAILURE)
    }

    private let requiresSandbox: Bool
    private let storage: CodeHighlightTokenizerStorage
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var exitWorkItem: DispatchWorkItem?
    private var exitGeneration: UInt64 = 0
    var exitsWhenUnused = false
    var dropsBootstrap = false
    var unusedGrace: TimeInterval = 2
    var terminate: () -> Void = { _exit(EXIT_SUCCESS) }

    public init(grammarData: Data? = nil, requiresSandbox: Bool = true) {
        self.requiresSandbox = requiresSandbox
        self.storage = CodeHighlightTokenizerStorage(grammarData: grammarData)
        super.init()
        CodeHighlightWatchdog.shared.start()
    }

    init(grammarLoader: @escaping () -> Data?, requiresSandbox: Bool = true) {
        self.requiresSandbox = requiresSandbox
        self.storage = CodeHighlightTokenizerStorage(grammarLoader: grammarLoader)
        super.init()
        CodeHighlightWatchdog.shared.start()
    }

    static func warmUp() {
        _ = CodeHighlightSandbox.isSandboxed
        _ = Bundle.main.preferredLocalizations
        _ = Bundle.main.url(forResource: "grammars", withExtension: "dat")
        if let surface = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x42475241]), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            surface.unlock(options: [], seed: nil)
        }
        code_highlight_bootstrap_prepare("CodeHighlightService")
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if dropsBootstrap {
            _ = code_highlight_bootstrap_drop()
        }
        let key = ObjectIdentifier(connection)
        lock.lock()
        guard connections.count < 16 else { lock.unlock(); return false }
        exitGeneration &+= 1
        exitWorkItem?.cancel()
        exitWorkItem = nil
        connections[key] = connection
        lock.unlock()
        let session = CodeHighlightSession(sandboxed: !requiresSandbox || CodeHighlightSandbox.isSandboxed, storage: storage)
        connection.exportedInterface = CodeHighlightLimits.interface()
        connection.exportedObject = session
        connection.invalidationHandler = { [weak self, weak session] in
            session?.invalidate()
            guard let self else { return }
            self.lock.lock()
            self.connections.removeValue(forKey: key)
            if self.connections.isEmpty { self.scheduleExitIfUnusedLocked() }
            self.lock.unlock()
        }
        connection.interruptionHandler = { [weak session] in session?.invalidate() }
        connection.resume()
        return true
    }

    private func scheduleExitIfUnusedLocked() {
        guard exitsWhenUnused else { return }
        exitGeneration &+= 1
        let generation = exitGeneration
        exitWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldTerminate = self.exitGeneration == generation && self.connections.isEmpty
            if shouldTerminate {
                self.exitWorkItem = nil
                self.terminate()
            }
            self.lock.unlock()
        }
        exitWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + unusedGrace, execute: item)
    }
}

private final class CodeHighlightTokenizerStorage {
    static let queue = DispatchQueue(label: "org.telegram.CodeHighlight.tokenize", qos: .userInitiated)
    static let admission = DispatchSemaphore(value: 16)
    private let grammarData: Data?
    private let grammarLoader: (() -> Data?)?
    private var tokenizer: CodeHighlightTokenizer?
    private var initialized = false

    init(grammarData: Data?) {
        self.grammarData = grammarData
        self.grammarLoader = nil
    }

    init(grammarLoader: @escaping () -> Data?) {
        self.grammarData = nil
        self.grammarLoader = grammarLoader
    }

    func prepare() {
        guard !initialized else { return }
        initialized = true
        let data = grammarData ?? grammarLoader?() ?? Bundle.main.url(forResource: "grammars", withExtension: "dat").flatMap { try? Data(contentsOf: $0) }
        tokenizer = data.flatMap { CodeHighlightTokenizer(grammarData: $0) }
    }

    func highlight(_ code: String, language: String) -> Data? {
        prepare()
        return tokenizer?.tokenize(language: language, code: code)
    }
}

private final class CodeHighlightSession: NSObject, CodeHighlightServiceXPC {
    private let sandboxed: Bool
    private let storage: CodeHighlightTokenizerStorage
    private let lock = NSLock()
    private var board: IOSurface?
    private var busy = false
    private var invalidated = false

    init(sandboxed: Bool, storage: CodeHighlightTokenizerStorage) {
        self.sandboxed = sandboxed
        self.storage = storage
    }

    func invalidate() {
        lock.lock()
        invalidated = true
        board = nil
        lock.unlock()
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }

    #if DEBUG
    func bootstrapStatus(reply: @escaping (Data) -> Void) {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = code_highlight_bootstrap_report(&buffer, buffer.count)
        reply(Data(buffer.prefix(length).map { UInt8(bitPattern: $0) }))
    }
    #endif

    func attachBoard(_ board: IOSurface) {
        guard CodeHighlightLimits.marker(board, slot: 0) != nil else { return }
        lock.lock()
        if !busy && !invalidated { self.board = board }
        lock.unlock()
    }

    func highlight(_ code: String, language: String, slot: Int32, reply: @escaping (Int32) -> Void) {
        guard sandboxed, CodeHighlightLimits.validInput(code: code, language: language) else { reply(-1); return }
        lock.lock()
        guard !busy, !invalidated, let board = board, let marker = CodeHighlightLimits.marker(board, slot: slot) else { lock.unlock(); reply(-1); return }
        guard CodeHighlightTokenizerStorage.admission.wait(timeout: .now()) == .success else { lock.unlock(); reply(-1); return }
        busy = true
        lock.unlock()
        CodeHighlightTokenizerStorage.queue.async { [self, board] in
            defer { CodeHighlightTokenizerStorage.admission.signal() }
            lock.lock()
            let cancelled = invalidated
            lock.unlock()
            if !cancelled {
                storage.prepare()
            }
            let result: Data? = cancelled ? nil : CodeHighlightWatchdog.shared.guarded(marker: marker) {
                storage.highlight(code, language: language)
            }
            lock.lock()
            busy = false
            lock.unlock()
            reply(CodeHighlightLimits.writeReply(result, board: board))
        }
    }
}

enum CodeHighlightSandbox {
    static let isSandboxed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil), (value as? Bool) == true,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil,
              let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return false }
        if let directory = opendir(home) { closedir(directory); return false }
        return true
    }()
}
