import BoundedMemory
import AppKit
import IOSurface
import Security
import TLottie
import LottieRenderXPC
import LottieRenderBootstrap

public final class LottieRenderService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        LottieRenderCrashMarker.install()
        LottieRenderWatchdog.shared.start()
        let service = LottieRenderService()
        service.dropsBootstrap = true
        LottieRenderService.warmUp()
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) {
            listener.resume()
        }
        exit(EXIT_FAILURE)
    }

    public var requiresSandbox = true
    var dropsBootstrap = false
    private let connectionsLock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]

    public override init() {
        super.init()
    }

    static func warmUp() {
        _ = LottieRenderSandbox.isSandboxed
        if let surface = LottieRenderXPCInterface.makeSurface(byteCount: 64, rowBytes: 64), surface.lock(options: [], seed: nil) == kIOReturnSuccess {
            surface.unlock(options: [], seed: nil)
        }
        _ = NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1).usingColorSpace(.deviceRGB)?.redComponent
        lottie_render_bootstrap_prepare("LottieRenderService")
    }

    func invalidateAll() {
        connectionsLock.lock()
        let all = Array(connections.values)
        connectionsLock.unlock()
        all.forEach { $0.invalidate() }
    }

    var instanceCount: Int {
        connectionsLock.lock()
        let all = Array(connections.values)
        connectionsLock.unlock()
        return all.compactMap { $0.exportedObject as? LottieRenderSession }.reduce(0) { $0 + $1.instanceCount }
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        if dropsBootstrap {
            _ = lottie_render_bootstrap_drop()
        }
        connection.exportedInterface = LottieRenderXPCInterface.service()
        let session = LottieRenderSession(sandboxed: !requiresSandbox || LottieRenderSandbox.isSandboxed)
        connection.exportedObject = session
        let key = ObjectIdentifier(connection)
        connectionsLock.lock()
        connections[key] = connection
        connectionsLock.unlock()
        connection.invalidationHandler = { [weak session, weak self] in
            session?.closeAll()
            self?.connectionsLock.lock()
            self?.connections.removeValue(forKey: key)
            self?.connectionsLock.unlock()
        }
        connection.interruptionHandler = { [weak session] in
            session?.closeAll()
        }
        connection.resume()
        return true
    }
}

struct LottieRenderMarker {
    let word: BoardWord

    init?(board: IOSurface?, slot: Int32) {
        guard let board, let word = LottieRenderXPCInterface.boardWord(board, slot: slot) else { return nil }
        self.word = word
    }

    func store(_ value: UInt32) {
        word.value = value
    }

    func release() {
        if word.value == LottieRenderXPCInterface.boardSlotBusy {
            store(LottieRenderXPCInterface.boardSlotIdle)
        }
    }

    func withCrashMarker<T>(_ body: () -> T) -> T {
        return word.withCrashMarker(body)
    }
}

final class LottieRenderSession: NSObject, LottieRenderServiceXPC {
    private final class Entry {
        var bridge: TLottieBridge?
        let marker: LottieRenderMarker?
        let queue: DispatchQueue
        var surface: IOSurface?

        init(bridge: TLottieBridge, marker: LottieRenderMarker?) {
            self.bridge = bridge
            self.marker = marker
            self.queue = DispatchQueue(label: "org.telegram.LottieRender.instance", qos: .userInitiated, target: LottieRenderSession.workQueue)
        }
    }

    static let workQueue = DispatchQueue(label: "org.telegram.LottieRender.work", qos: .userInitiated, attributes: .concurrent)

    private let sandboxed: Bool
    private let watchdog: LottieRenderWatchdog
    private let lock = NSLock()
    private var entries: [Int64: Entry] = [:]
    private var opening = 0
    private var sessionGeneration: UInt64 = 0
    private var board: IOSurface?

    init(sandboxed: Bool, watchdog: LottieRenderWatchdog = .shared) {
        self.sandboxed = sandboxed
        self.watchdog = watchdog
    }

    private func entry(_ id: Int64) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        return entries[id]
    }

    var instanceCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    private func free(_ entry: Entry, then completion: (() -> Void)? = nil) {
        let watchdog = self.watchdog
        entry.queue.async {
            watchdog.guarded(entry.marker) {
                entry.bridge = nil
            }
            completion?()
        }
    }

    func closeAll() {
        lock.lock()
        sessionGeneration &+= 1
        let all = Array(entries.values)
        entries.removeAll()
        lock.unlock()
        all.forEach { free($0) }
    }

    func ping(reply: @escaping (Bool) -> Void) {
        reply(sandboxed)
    }

    #if DEBUG
    func bootstrapStatus(reply: @escaping (Data) -> Void) {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = lottie_render_bootstrap_report(&buffer, buffer.count)
        reply(Data(buffer.prefix(length).map { UInt8(bitPattern: $0) }))
    }
    #endif

    func attachBoard(_ board: IOSurface) {
        guard board.allocationSize >= LottieRenderXPCInterface.boardBytes, board.allocationSize <= LottieRenderXPCInterface.boardBytes * 4 else {
            return
        }
        lock.lock()
        self.board = board
        lock.unlock()
    }

    func open(_ json: Data, options: Data = Data(), slot: Int32, reply: @escaping (Int64, Int32, Int32, Int32) -> Void) {
        guard sandboxed, !json.isEmpty, json.count <= LottieRenderXPCInterface.maximumJSONSize, options.count <= 1024,
              let settings = options.isEmpty ? LottieRenderOptions() : try? JSONDecoder().decode(LottieRenderOptions.self, from: options), settings.isValid else {
            reply(0, 0, 0, 0)
            return
        }
        lock.lock()
        let full = entries.count + opening >= LottieRenderXPCInterface.maximumInstancesPerConnection
        let generation = sessionGeneration
        if !full {
            opening += 1
        }
        let marker = LottieRenderMarker(board: board, slot: slot)
        lock.unlock()
        guard !full else {
            reply(LottieRenderXPCInterface.instanceLimitReached, 0, 0, 0)
            return
        }
        let watchdog = self.watchdog
        LottieRenderSession.workQueue.async { [weak self] in
            var opened: (bridge: TLottieBridge, start: Int32, end: Int32, fps: Int32)? = watchdog.guarded(marker) {
                guard let string = lottieRenderJSON(json, options: settings) else { return nil }
                return TLottieBridge(json: string).map { ($0, $0.startFrame(), $0.endFrame(), $0.fps()) }
            }
            guard let self = self else {
                watchdog.guarded(marker) {
                    opened = nil
                }
                reply(0, 0, 0, 0)
                return
            }
            self.lock.lock()
            self.opening -= 1
            guard self.sessionGeneration == generation else {
                self.lock.unlock()
                watchdog.guarded(marker) {
                    opened = nil
                }
                reply(0, 0, 0, 0)
                return
            }
            guard let opened = opened else {
                self.lock.unlock()
                reply(0, 0, 0, 0)
                return
            }
            var id: Int64 = 0
            while id == 0 || self.entries[id] != nil {
                id = Int64.random(in: 1 ... Int64.max)
            }
            self.entries[id] = Entry(bridge: opened.bridge, marker: marker)
            self.lock.unlock()
            reply(id, opened.start, opened.end, opened.fps)
        }
    }

    func setColor(_ id: Int64, keyPath: String, red: Double, green: Double, blue: Double) {
        guard !keyPath.isEmpty, keyPath.utf8.count <= LottieRenderXPCInterface.maximumKeyPathLength, red.isFinite, green.isFinite, blue.isFinite, let entry = entry(id) else {
            return
        }
        let color = NSColor(deviceRed: CGFloat(min(max(red, 0), 1)), green: CGFloat(min(max(green, 0), 1)), blue: CGFloat(min(max(blue, 0), 1)), alpha: 1)
        let watchdog = self.watchdog
        entry.queue.async {
            guard let bridge = entry.bridge else {
                return
            }
            watchdog.guarded(entry.marker) {
                bridge.setColor(color, forKeyPath: keyPath)
            }
        }
    }

    func attach(_ id: Int64, surface: IOSurface) {
        guard let entry = entry(id) else {
            return
        }
        let accepted = surface.allocationSize > 0 && surface.allocationSize <= LottieRenderXPCInterface.maximumSurfaceBytes
        entry.queue.async {
            entry.surface = accepted ? surface : nil
        }
    }

    func render(_ id: Int64, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32, reply: @escaping (Int32, Double) -> Void) {
        guard sandboxed, count >= 1, count <= LottieRenderXPCInterface.maximumBatchFrames, step >= 1, step <= LottieRenderXPCInterface.maximumBatchStep, LottieRenderXPCInterface.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow), let entry = entry(id) else {
            reply(0, 0)
            return
        }
        let frameBytes = LottieRenderXPCInterface.byteCount(height: height, bytesPerRow: bytesPerRow)
        let watchdog = self.watchdog
        entry.queue.async {
            guard let bridge = entry.bridge, let surface = entry.surface, surface.allocationSize >= frameBytes * Int(count) else {
                reply(0, 0)
                return
            }
            guard surface.lock(options: [], seed: nil) == kIOReturnSuccess else {
                reply(0, 0)
                return
            }
            let started = ProcessInfo.processInfo.systemUptime
            let rendered: Int32 = watchdog.guarded(entry.marker) {
                var rendered: Int32 = 0
                for index in 0 ..< Int(count) {
                    let (target, overflow) = frame.addingReportingOverflow(Int32(index) * step)
                    guard bridge.renderFrame(index: overflow ? frame : target, surface: surface as IOSurfaceRef, offset: index * frameBytes, width: width, height: height, bytesPerRow: bytesPerRow) else {
                        break
                    }
                    rendered += 1
                }
                return rendered
            }
            let duration = ProcessInfo.processInfo.systemUptime - started
            surface.unlock(options: [], seed: nil)
            reply(rendered, duration)
        }
    }

    func close(_ id: Int64, reply: @escaping () -> Void) {
        lock.lock()
        let entry = entries.removeValue(forKey: id)
        lock.unlock()
        guard let entry = entry else {
            reply()
            return
        }
        free(entry, then: reply)
    }
}

final class LottieRenderWatchdog {
    static let shared = LottieRenderWatchdog(limit: LottieRenderXPCInterface.renderWatchdog, terminate: {
        _exit(EXIT_FAILURE)
    })

    static func uptime() -> UInt64 {
        return DispatchTime.now().uptimeNanoseconds
    }

    private let limit: UInt64
    private let clock: () -> UInt64
    private let terminate: () -> Void
    private let lock = NSLock()
    private var busy: [UInt64: (started: UInt64, marker: LottieRenderMarker?)] = [:]
    private var nextToken: UInt64 = 0
    private var timer: DispatchSourceTimer?
    private var armed = false

    var isArmed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return armed
    }

    init(limit: TimeInterval, clock: @escaping () -> UInt64 = LottieRenderWatchdog.uptime, terminate: @escaping () -> Void) {
        self.limit = UInt64(max(0, limit) * 1_000_000_000)
        self.clock = clock
        self.terminate = terminate
    }

    deinit {
        timer?.cancel()
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in
            self?.check()
        }
        lock.lock()
        self.timer = timer
        if !busy.isEmpty {
            armed = true
            timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        }
        lock.unlock()
        timer.resume()
    }

    func check() {
        lock.lock()
        let now = clock()
        let overdue = busy.values.filter { now > $0.started && now - $0.started > limit }
        for entry in overdue {
            entry.marker?.store(LottieRenderXPCInterface.boardSlotCulprit)
        }
        if busy.isEmpty, armed, let timer = timer {
            armed = false
            timer.schedule(deadline: .distantFuture)
        }
        lock.unlock()
        if !overdue.isEmpty {
            terminate()
        }
    }

    func guarded<T>(_ marker: LottieRenderMarker? = nil, _ body: () -> T) -> T {
        lock.lock()
        let token = nextToken
        nextToken += 1
        busy[token] = (clock(), marker)
        marker?.store(LottieRenderXPCInterface.boardSlotBusy)
        if !armed, let timer = timer {
            armed = true
            timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        }
        lock.unlock()
        defer {
            lock.lock()
            busy.removeValue(forKey: token)
            marker?.release()
            lock.unlock()
        }
        return LottieRenderCrashMarker.withMarker(marker, body)
    }
}

enum LottieRenderCrashMarker {
    static var installed: Bool { BoardCrashMarker.installed }

    static func install() {
        BoardCrashMarker.install(culprit: LottieRenderXPCInterface.boardSlotCulprit)
    }

    static func withMarker<T>(_ marker: LottieRenderMarker?, _ body: () -> T) -> T {
        guard let marker else { return BoardWord.withoutCrashMarker(body) }
        return marker.withCrashMarker(body)
    }
}

enum LottieRenderSandbox {
    static let isSandboxed: Bool = {
        return hasSandboxEntitlement && hasContainer && !canListUserHome
    }()

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    static var hasContainer: Bool {
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var canListUserHome: Bool {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else {
            return true
        }
        guard let directory = opendir(home) else {
            return false
        }
        closedir(directory)
        return true
    }
}
